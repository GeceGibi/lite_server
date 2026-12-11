part of '../lite_server.dart';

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
