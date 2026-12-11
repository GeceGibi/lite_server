part of '../lite_server.dart';

class _RateBucket {
  _RateBucket(this.resetAtMs);

  int count = 0;
  int resetAtMs;
}

/// Bounded in-memory fixed-window rate limiter.
///
/// Emits `X-RateLimit-Limit`, `X-RateLimit-Remaining`, and `X-RateLimit-Reset`
/// headers (when [sendHeaders] is `true`), and throws
/// [HttpError.tooManyRequests] (`429`) with `Retry-After` when the limit is
/// exceeded.
///
/// Note: state is kept per isolate. For multi-isolate or multi-node global
/// quotas, enforce limits at the reverse proxy / gateway or a shared store.
class RateLimitController extends HttpController {
  RateLimitController({
    required this.maxRequests,
    this.window = const Duration(minutes: 1),
    this.maxEntries = 10000,
    this.trustedProxies = const {},
    this.keyExtractor,
    Set<String> excludePaths = const {},
    this.sendHeaders = true,
  }) : _excludePaths = {
          for (final p in excludePaths) _HttpUtils.normalizeRequestPath(p),
        } {
    if (maxRequests <= 0) {
      throw RangeError.value(maxRequests, 'maxRequests', 'must be > 0');
    }
    if (window.inMilliseconds <= 0) {
      throw ArgumentError.value(window, 'window', 'must be >= 1ms');
    }
    if (maxEntries <= 0) {
      throw RangeError.value(maxEntries, 'maxEntries', 'must be > 0');
    }
  }

  final int maxRequests;
  final Duration window;
  final int maxEntries;
  final Set<String> trustedProxies;
  final String Function(HttpRequest request)? keyExtractor;
  final bool sendHeaders;

  final Set<String> _excludePaths;
  final _buckets = <String, _RateBucket>{};
  int _nextSweepMs = 0;

  @override
  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request) {
    if (_excludePaths.isNotEmpty &&
        _excludePaths.contains(
          _HttpUtils.normalizeRequestPath(request.uri.path),
        )) {
      return const HttpControllerBehavior.next();
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final windowMs = window.inMilliseconds;
    final key = keyExtractor?.call(request) ??
        _HttpUtils.clientIp(request, trustedProxies: trustedProxies);

    var bucket = _buckets[key];
    if (bucket == null) {
      if (_buckets.length >= maxEntries) {
        _evict(nowMs, windowMs);
      }
      bucket = _RateBucket(nowMs + windowMs);
      _buckets[key] = bucket;
    } else if (nowMs >= bucket.resetAtMs) {
      bucket
        ..count = 0
        ..resetAtMs = nowMs + windowMs;
      // Move refreshed bucket to the tail so oldest entries stay at the front.
      _buckets.remove(key);
      _buckets[key] = bucket;
    }

    bucket.count++;

    final remaining =
        bucket.count >= maxRequests ? 0 : maxRequests - bucket.count;
    final resetSeconds = (bucket.resetAtMs / 1000).ceil();

    if (sendHeaders) {
      request.response.headers
        ..set('X-RateLimit-Limit', '$maxRequests')
        ..set('X-RateLimit-Remaining', '$remaining')
        ..set('X-RateLimit-Reset', '$resetSeconds');
    }

    if (bucket.count > maxRequests) {
      final maxRetry = window.inSeconds < 1 ? 1 : window.inSeconds;
      final rawRetry = ((bucket.resetAtMs - nowMs) / 1000).ceil();
      final retryAfter = rawRetry.clamp(1, maxRetry);
      request.response.headers.set(
        HttpHeaders.retryAfterHeader,
        '$retryAfter',
      );
      throw const HttpError.tooManyRequests();
    }

    return const HttpControllerBehavior.next();
  }

  void _evict(int nowMs, int windowMs) {
    // Full expired sweep runs at most once per window; steady-state eviction is
    // strictly O(1) so unique-IP floods cannot stall the isolate.
    if (nowMs >= _nextSweepMs) {
      _buckets.removeWhere((_, bucket) => nowMs >= bucket.resetAtMs);
      _nextSweepMs = nowMs + windowMs;
    }
    while (_buckets.length >= maxEntries) {
      _buckets.remove(_buckets.keys.first);
    }
  }
}
