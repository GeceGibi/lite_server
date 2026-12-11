part of '../lite_server.dart';

/// Adds CORS headers and handles browser preflight requests safely.
///
/// [allowCredentials] defaults to `false` and cannot be combined with a
/// wildcard `'*'` in [allowedOrigins] (preventing arbitrary origin reflection
/// with credentials). Use [originValidator] for dynamic origin matching (e.g.
/// local development ports or Tailscale networks).
class CorsOriginController extends HttpController {
  CorsOriginController({
    Set<String>? allowedOrigins,
    this.originValidator,
    this.allowedHeaders = headers,
    this.allowedMethods = methods,
    this.maxAge = const Duration(hours: 24),
    this.allowCredentials = false,
    this.exposeHeaders = '',
  })  : allowedOrigins = allowedOrigins ??
            (originValidator == null ? const {'*'} : const {}),
        _normalizedOrigins = {
          for (final o in allowedOrigins ??
              (originValidator == null ? const {'*'} : const <String>{}))
            if (o == '*') '*' else _HttpUtils.originOf(o) ?? o.toLowerCase(),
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

  /// Optional dynamic predicate evaluated on normalized origins
  /// (`scheme://host[:port]`).
  final bool Function(String origin)? originValidator;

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
      response.headers.set(HttpHeaders.allowHeader, _allowMethodsHeader);
      throw const HttpError.methodNotAllowed();
    }

    final normalizedOrigin = origin != null && origin != 'null'
        ? _HttpUtils.originOf(origin, strict: true)
        : null;
    final isAllowedOrigin = normalizedOrigin != null &&
        (_allowsAnyOrigin ||
            _normalizedOrigins.contains(normalizedOrigin) ||
            (originValidator?.call(normalizedOrigin) ?? false));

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

    if (!isAllowedOrigin ||
        !_normalizedMethods.contains(preflightMethod.toUpperCase())) {
      throw const HttpError.forbidden('CORS preflight rejected');
    }

    return _sendPreflightOk(response);
  }

  Future<HttpControllerBehavior> _sendPreflightOk(HttpResponse response) async {
    response.headers
      ..set('Access-Control-Allow-Headers', _allowHeadersHeader)
      ..set('Access-Control-Allow-Methods', _allowMethodsHeader)
      ..set('Access-Control-Max-Age', _maxAgeHeader);

    await response.noContent();
    return const HttpControllerBehavior.revoke();
  }
}
