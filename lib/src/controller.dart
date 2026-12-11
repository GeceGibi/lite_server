part of 'lite_server.dart';

/// Common request interceptor executed before a matched route handler.
abstract class HttpController {
  const HttpController();

  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request);
  void onError(HttpRequest request, Object? error, StackTrace stackTrace) {}
}

/// Decision returned by [HttpController.onRequest].
class HttpControllerBehavior {
  /// Stop processing the request. The controller must have already answered
  /// and closed the response.
  const HttpControllerBehavior.revoke()
      : next = false,
        extra = const {};

  /// Continue to the next controller or route handler, optionally attaching
  /// [extra] values to [HttpRoutePayload.extras].
  const HttpControllerBehavior.next({
    this.extra = const {},
  }) : next = true;

  final bool next;
  final Map<String, Object?> extra;
}

typedef LogSink = void Function(String line, {required bool isError});

/// Appends sanitized log lines to ISO date-stamped files (`YYYY-MM-DD.log`).
///
/// Files are opened lazily on the first write, rolled over daily, and rotated
/// when [maxFileSize] is exceeded so log floods cannot exhaust disk space.
/// Writes go to the OS page cache without forcing per-line `fsync`, avoiding
/// event-loop stalls under high traffic.
class LiteServerLogger {
  LiteServerLogger({
    required String path,
    this.maxFileSize = defaultMaxFileSize,
  }) : directory = Directory(path);

  /// Default single-file rotation threshold, 50MB.
  static const int defaultMaxFileSize = 50 * 1024 * 1024;

  final Directory directory;

  /// Maximum size in bytes per log file before rotating. Set `null` to disable.
  final int? maxFileSize;

  RandomAccessFile? _requests;
  RandomAccessFile? _errors;
  int? _openedDay;
  int _requestBytes = 0;
  int _errorBytes = 0;

  static int _dayKey(DateTime dt) => dt.year * 10000 + dt.month * 100 + dt.day;

  /// ISO date log filename for today, e.g. `2026-12-11.log`.
  String get fileName {
    final now = DateTime.now();
    final year = now.year.toString().padLeft(4, '0');
    final month = now.month.toString().padLeft(2, '0');
    final day = now.day.toString().padLeft(2, '0');
    return '$year-$month-$day.log';
  }

  File get logFileRequests => File('${directory.path}/requests/$fileName');

  File get logFileErrors => File('${directory.path}/errors/$fileName');

  bool _openFiles() {
    final todayKey = _dayKey(DateTime.now());

    if (_openedDay == todayKey && _requests != null && _errors != null) {
      return true;
    }

    close();

    try {
      final requests = logFileRequests;
      final errors = logFileErrors;

      if (!requests.existsSync()) {
        requests.createSync(recursive: true);
      }

      if (!errors.existsSync()) {
        errors.createSync(recursive: true);
      }

      _requests = requests.openSync(mode: FileMode.append);
      _errors = errors.openSync(mode: FileMode.append);
      _requestBytes = _requests!.lengthSync();
      _errorBytes = _errors!.lengthSync();
      _openedDay = todayKey;

      return true;
    } catch (e) {
      // ignore: avoid_print
      print('Error creating log files: $e');
      return false;
    }
  }

  void _rotateIfNeeded({required bool isError}) {
    final limit = maxFileSize;
    if (limit == null) {
      return;
    }

    final currentSize = isError ? _errorBytes : _requestBytes;
    if (currentSize < limit) {
      return;
    }

    try {
      final file = isError ? logFileErrors : logFileRequests;
      final handle = isError ? _errors : _requests;
      handle?.flushSync();
      handle?.closeSync();

      final rotated = File(
        '${file.path}.${DateTime.now().millisecondsSinceEpoch}.bak',
      );
      if (file.existsSync()) {
        file.renameSync(rotated.path);
      }

      file.createSync(recursive: true);
      final fresh = file.openSync(mode: FileMode.append);

      if (isError) {
        _errors = fresh;
        _errorBytes = 0;
      } else {
        _requests = fresh;
        _requestBytes = 0;
      }
    } catch (e) {
      // ignore: avoid_print
      print('Error rotating log file: $e');
    }
  }

  /// Flushes and releases open file handles. Safe to call more than once.
  void close() {
    _closeHandle(_requests);
    _closeHandle(_errors);

    _requests = null;
    _errors = null;
    _openedDay = null;
    _requestBytes = 0;
    _errorBytes = 0;
  }

  static void _closeHandle(RandomAccessFile? handle) {
    if (handle == null) {
      return;
    }
    try {
      handle
        ..flushSync()
        ..closeSync();
    } catch (e) {
      // ignore: avoid_print
      print('Error closing log file: $e');
    }
  }

  void cleanLogs() {
    close();

    try {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    } catch (e) {
      // ignore: avoid_print
      print('Error cleaning logs: $e');
    }
  }

  void appendErrorLine(String line) =>
      _append(_HttpUtils.sanitizeLogLine(line), isError: true);

  void appendRequestLine(String line) =>
      _append(_HttpUtils.sanitizeLogLine(line), isError: false);

  void _appendSanitized(String sanitizedLine, {required bool isError}) =>
      _append(sanitizedLine, isError: isError);

  void _append(String sanitizedLine, {required bool isError}) {
    if (!_openFiles()) {
      return;
    }

    try {
      _rotateIfNeeded(isError: isError);

      final bytes = utf8.encode('$sanitizedLine\n');
      final handle = isError ? _errors : _requests;
      handle?.writeFromSync(bytes);

      if (isError) {
        _errorBytes += bytes.length;
      } else {
        _requestBytes += bytes.length;
      }
    } catch (e) {
      // ignore: avoid_print
      print('Error writing to log: $e');
    }
  }
}

/// Which log lines [LoggerController] persists to disk.
enum LogLevel {
  all,
  errors,
  requests,
  none;
}

/// Logs one sanitized line per request and per unhandled error.
///
/// Both stdout and file outputs strip control characters and ANSI escape
/// sequences to prevent log injection. Query parameters are omitted by default
/// ([includeQuery] is `false`) so tokens in URLs do not leak into logs.
class LoggerController extends HttpController {
  LoggerController({
    this.level = LogLevel.none,
    this.path = './logs',
    this.printLogs = true,
    this.onLog,
    this.trustedProxies = const {},
    this.includeQuery = false,
    this.skipPaths = const {},
    int? maxFileSize = LiteServerLogger.defaultMaxFileSize,
  }) : logger = LiteServerLogger(path: path, maxFileSize: maxFileSize);

  final LiteServerLogger logger;
  final LogLevel level;
  final String path;

  /// Mirror sanitized log lines to stdout.
  final bool printLogs;

  /// Optional custom log sink replacing default stdout output when provided.
  final LogSink? onLog;

  /// Proxy IPs whose forwarded IP headers (`CF-Connecting-IP`, `X-Real-IP`,
  /// `X-Forwarded-For`) are trusted.
  final Set<String> trustedProxies;

  /// Whether to log full URI including query strings. Defaults to `false`.
  final bool includeQuery;

  /// Paths skipped for successful (`< 400`) responses, e.g. `{'/health'}`.
  final Set<String> skipPaths;

  bool get _writesRequests =>
      level == LogLevel.requests || level == LogLevel.all;

  bool get _writesErrors => level == LogLevel.errors || level == LogLevel.all;

  String get time => DateTime.now().toUtc().toIso8601String();

  @override
  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request) {
    if (!printLogs && onLog == null && !_writesRequests) {
      return const HttpControllerBehavior.next();
    }

    final clock = Stopwatch()..start();
    final method = request.method;
    final targetPath = request.uri.path;
    final loggedTarget = includeQuery ? request.uri.toString() : targetPath;
    final ip = _HttpUtils.clientIp(request, trustedProxies: trustedProxies);
    final userAgent =
        request.headers[HttpHeaders.userAgentHeader]?.join(', ') ?? 'Unknown';

    unawaited(
      request.response.done.then((_) {
        clock.stop();

        final statusCode = request.response.statusCode;
        if (statusCode < 400 && skipPaths.contains(targetPath)) {
          return;
        }

        final line = _HttpUtils.sanitizeLogLine(
          [
            time,
            clock.elapsed.toString(),
            ip,
            method,
            statusCode,
            loggedTarget,
            userAgent,
          ].join(' | '),
        );

        _emit(line, isError: false);
      }).catchError((Object error) {
        if (printLogs || onLog != null) {
          _emit(
            _HttpUtils.sanitizeLogLine('Error in request logging: $error'),
            isError: true,
          );
        }
      }),
    );

    return const HttpControllerBehavior.next();
  }

  @override
  void onError(HttpRequest request, Object? error, StackTrace stackTrace) {
    if (!printLogs && onLog == null && !_writesErrors) {
      return;
    }

    final target = includeQuery ? request.uri.toString() : request.uri.path;
    final ip = _HttpUtils.clientIp(request, trustedProxies: trustedProxies);
    final line = _HttpUtils.sanitizeLogLine(
      [time, ip, target, error, stackTrace].join(' | '),
    );

    _emit(line, isError: true);
  }

  void _emit(String line, {required bool isError}) {
    if (onLog != null) {
      onLog!(line, isError: isError);
    } else if (printLogs) {
      // ignore: avoid_print
      print(line);
    }

    if (isError && _writesErrors) {
      logger._appendSanitized(line, isError: true);
    } else if (!isError && _writesRequests) {
      logger._appendSanitized(line, isError: false);
    }
  }
}

/// Adds CORS headers and handles browser preflight requests safely.
///
/// [allowCredentials] defaults to `false` and cannot be combined with a
/// wildcard `'*'` in [allowedOrigins] (preventing arbitrary origin reflection
/// with credentials).
class CorsOriginController extends HttpController {
  CorsOriginController({
    this.allowedOrigins = const {'*'},
    this.allowedHeaders = headers,
    this.allowedMethods = methods,
    this.maxAge = const Duration(hours: 24),
    this.allowCredentials = false,
    this.exposeHeaders = '',
  })  : _normalizedOrigins = {
          for (final o in allowedOrigins)
            if (o == '*')
              '*'
            else
              _HttpUtils.originOf(o) ?? o.toLowerCase(),
        },
        _normalizedMethods = {
          for (final m in allowedMethods) m.toUpperCase(),
        } {
    if (_normalizedOrigins.contains('*') && allowCredentials) {
      throw ArgumentError(
        'allowedOrigins cannot contain "*" when allowCredentials is true',
      );
    }
    _allowsAnyOrigin = _normalizedOrigins.contains('*');
    _allowMethodsHeader = _normalizedMethods.join(', ');
    _allowHeadersHeader = allowedHeaders.join(', ');
    _maxAgeHeader = maxAge.inSeconds.toString();
  }

  final Set<String> allowedOrigins;
  final Set<String> allowedHeaders;
  final Set<String> allowedMethods;
  final Duration maxAge;
  final bool allowCredentials;
  final String exposeHeaders;

  final Set<String> _normalizedOrigins;
  final Set<String> _normalizedMethods;
  late final bool _allowsAnyOrigin;
  late final String _allowMethodsHeader;
  late final String _allowHeadersHeader;
  late final String _maxAgeHeader;

  static const headers = {
    'accept',
    'accept-encoding',
    'authorization',
    'content-type',
    'origin',
    'x-requested-with',
  };

  static const methods = {
    'DELETE',
    'GET',
    'HEAD',
    'OPTIONS',
    'PATCH',
    'POST',
    'PUT',
  };

  @override
  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request) {
    final response = request.response;
    final origin = _HttpUtils.singleHeader(request.headers, 'origin');
    final requestMethod = request.method.toUpperCase();
    final preflightMethod = _HttpUtils.singleHeader(
      request.headers,
      'access-control-request-method',
    );
    final isPreflight =
        requestMethod == 'OPTIONS' && origin != null && preflightMethod != null;

    if (!isPreflight && !_normalizedMethods.contains(requestMethod)) {
      return _rejectMethod(response);
    }

    final normalizedOrigin =
        origin != null && origin != 'null' ? _HttpUtils.originOf(origin) : null;
    final isAllowedOrigin = normalizedOrigin != null &&
        (_allowsAnyOrigin || _normalizedOrigins.contains(normalizedOrigin));

    if (!_allowsAnyOrigin) {
      response.headers.add(HttpHeaders.varyHeader, 'Origin');
    }

    if (isAllowedOrigin) {
      if (_allowsAnyOrigin) {
        response.headers.set('Access-Control-Allow-Origin', '*');
      } else {
        response.headers.set('Access-Control-Allow-Origin', origin!.trim());
      }

      if (allowCredentials) {
        response.headers.set('Access-Control-Allow-Credentials', 'true');
      }

      if (exposeHeaders.isNotEmpty) {
        response.headers.set('Access-Control-Expose-Headers', exposeHeaders);
      }
    }

    if (!isPreflight) {
      return const HttpControllerBehavior.next();
    }

    return _handlePreflight(
      response,
      isAllowedOrigin: isAllowedOrigin,
      preflightMethod: preflightMethod,
    );
  }

  Future<HttpControllerBehavior> _rejectMethod(HttpResponse response) async {
    response.headers.set(HttpHeaders.allowHeader, _allowMethodsHeader);
    await response.methodNotAllowed();
    return const HttpControllerBehavior.revoke();
  }

  Future<HttpControllerBehavior> _handlePreflight(
    HttpResponse response, {
    required bool isAllowedOrigin,
    required String preflightMethod,
  }) async {
    if (!isAllowedOrigin ||
        !_normalizedMethods.contains(preflightMethod.toUpperCase())) {
      await response.forbidden(message: 'CORS preflight rejected');
      return const HttpControllerBehavior.revoke();
    }

    response.headers
      ..set('Access-Control-Allow-Headers', _allowHeadersHeader)
      ..set('Access-Control-Allow-Methods', _allowMethodsHeader)
      ..set('Access-Control-Max-Age', _maxAgeHeader);

    await response.noContent();
    return const HttpControllerBehavior.revoke();
  }
}

/// Stateless CSRF protection using Fetch Metadata (`Sec-Fetch-Site`) and
/// `Origin` / `Referer` verification.
///
/// Safe methods (`GET`, `HEAD`, `OPTIONS`) pass through. State-changing
/// requests from cross-site origins are rejected with `403 Forbidden` unless
/// the origin is explicitly listed in [trustedOrigins].
class CsrfController extends HttpController {
  CsrfController({
    Set<String> trustedOrigins = const {},
    Set<String> safeMethods = defaultSafeMethods,
    this.allowMissingOrigin = true,
    this.onRejected,
  })  : trustedOrigins = {
          for (final origin in trustedOrigins)
            _HttpUtils.originOf(origin) ?? origin.toLowerCase(),
        },
        _safeMethods = {for (final m in safeMethods) m.toUpperCase()};

  static const Set<String> defaultSafeMethods = {'GET', 'HEAD', 'OPTIONS'};

  /// Normalized origins allowed to send cross-origin state-changing requests,
  /// e.g. `{'https://app.example.com'}`.
  final Set<String> trustedOrigins;

  final Set<String> _safeMethods;

  /// Whether requests carrying none of `Sec-Fetch-Site`, `Origin`, or
  /// `Referer` (such as server-to-server clients or curl) are allowed.
  final bool allowMissingOrigin;

  /// Optional custom handler invoked when a request is rejected.
  final FutureOr<void> Function(HttpRequest request)? onRejected;

  @override
  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request) {
    if (_safeMethods.contains(request.method.toUpperCase())) {
      return const HttpControllerBehavior.next();
    }

    if (_isAllowed(request)) {
      return const HttpControllerBehavior.next();
    }

    return _reject(request);
  }

  Future<HttpControllerBehavior> _reject(HttpRequest request) async {
    if (onRejected != null) {
      await onRejected!(request);
    } else {
      await request.response.forbidden(message: 'Cross-site request blocked');
    }

    return const HttpControllerBehavior.revoke();
  }

  bool _isAllowed(HttpRequest request) {
    final originValues = request.headers['origin'];
    final fetchSiteValues = request.headers['sec-fetch-site'];
    final refererValues = request.headers[HttpHeaders.refererHeader];

    // Reject ambiguous duplicate security headers outright.
    if ((originValues != null && originValues.length > 1) ||
        (fetchSiteValues != null && fetchSiteValues.length > 1) ||
        (refererValues != null && refererValues.length > 1)) {
      return false;
    }

    final origin = originValues?.first.trim();
    final fetchSite = fetchSiteValues?.first.trim().toLowerCase();

    if (fetchSite != null && fetchSite.isNotEmpty) {
      if (fetchSite == 'same-origin' || fetchSite == 'none') {
        return true;
      }

      return origin != null && _isTrustedOrigin(origin);
    }

    if (origin != null && origin.isNotEmpty) {
      if (origin == 'null') {
        return false;
      }

      return _isTrustedOrigin(origin) ||
          _HttpUtils.matchesHost(origin, request);
    }

    final referer = refererValues?.first.trim();
    if (referer != null && referer.isNotEmpty) {
      final refererOrigin = _HttpUtils.originOf(referer);
      if (refererOrigin == null) {
        return false;
      }

      return _isTrustedOrigin(refererOrigin) ||
          _HttpUtils.matchesHost(refererOrigin, request);
    }

    return allowMissingOrigin;
  }

  bool _isTrustedOrigin(String origin) {
    final normalized = _HttpUtils.originOf(origin);
    return normalized != null && trustedOrigins.contains(normalized);
  }
}

/// Applies modern defensive HTTP response headers.
class SecurityHeadersController extends HttpController {
  const SecurityHeadersController({
    this.frameOptions = 'DENY',
    this.referrerPolicy = 'strict-origin-when-cross-origin',
    this.crossOriginOpenerPolicy = 'same-origin',
    this.contentSecurityPolicy,
    this.permissionsPolicy,
    this.hstsMaxAge,
    this.hstsIncludeSubDomains = true,
    this.removeServerHeader = true,
  });

  final String? frameOptions;
  final String? referrerPolicy;
  final String? crossOriginOpenerPolicy;
  final String? contentSecurityPolicy;
  final String? permissionsPolicy;

  /// When set, emits `Strict-Transport-Security`. Enable only behind HTTPS.
  final Duration? hstsMaxAge;
  final bool hstsIncludeSubDomains;
  final bool removeServerHeader;

  @override
  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request) {
    final headers = request.response.headers
      ..set('X-Content-Type-Options', 'nosniff')
      ..removeAll('x-xss-protection');

    if (removeServerHeader) {
      headers.removeAll(HttpHeaders.serverHeader);
    }

    if (frameOptions != null) {
      headers.set('X-Frame-Options', frameOptions!);
    }

    if (referrerPolicy != null) {
      headers.set('Referrer-Policy', referrerPolicy!);
    }

    if (crossOriginOpenerPolicy != null) {
      headers.set('Cross-Origin-Opener-Policy', crossOriginOpenerPolicy!);
    }

    if (contentSecurityPolicy != null) {
      headers.set('Content-Security-Policy', contentSecurityPolicy!);
    }

    if (permissionsPolicy != null) {
      headers.set('Permissions-Policy', permissionsPolicy!);
    }

    if (hstsMaxAge != null) {
      final suffix = hstsIncludeSubDomains ? '; includeSubDomains' : '';
      headers.set(
        'Strict-Transport-Security',
        'max-age=${hstsMaxAge!.inSeconds}$suffix',
      );
    }

    return const HttpControllerBehavior.next();
  }
}
