part of '../lite_server.dart';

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
