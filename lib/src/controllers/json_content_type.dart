part of '../lite_server.dart';

/// Enforces `application/json` (or `application/*+json`) `Content-Type` on
/// mutating requests, throwing [HttpError.unsupportedMediaType] (`415`) on
/// mismatch.
///
/// Defends against `text/plain` / `form-urlencoded` CSRF bypasses and avoids
/// repeating content-type boilerplate across services.
class JsonContentTypeController extends HttpController {
  JsonContentTypeController({
    Set<String> methods = defaultMethods,
    this.allowMultipart = true,
    this.allowEmptyBody = true,
    Set<String> excludePaths = const {},
  })  : _methods = {for (final m in methods) m.toUpperCase()},
        _excludePaths = {
          for (final p in excludePaths) _HttpUtils.normalizeRequestPath(p),
        };

  static const Set<String> defaultMethods = {'POST', 'PUT', 'PATCH'};

  /// Whether `multipart/*` uploads are allowed to pass through.
  final bool allowMultipart;

  /// Whether requests with an explicit `Content-Length: 0` are allowed without
  /// a `Content-Type` header (e.g. `POST /logout`).
  final bool allowEmptyBody;

  final Set<String> _methods;
  final Set<String> _excludePaths;

  @override
  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request) {
    if (!_methods.contains(request.method.toUpperCase())) {
      return const HttpControllerBehavior.next();
    }

    if (_excludePaths.isNotEmpty &&
        _excludePaths.contains(
          _HttpUtils.normalizeRequestPath(request.uri.path),
        )) {
      return const HttpControllerBehavior.next();
    }

    final ctValues = request.headers[HttpHeaders.contentTypeHeader];
    final hasNoBody = request.headers.contentLength == 0 ||
        (request.headers.contentLength == -1 &&
            !request.headers.chunkedTransferEncoding);
    if (allowEmptyBody && hasNoBody && ctValues == null) {
      return const HttpControllerBehavior.next();
    }

    if (ctValues != null && ctValues.length > 1) {
      throw const HttpError.unsupportedMediaType(
        'Duplicate Content-Type header',
      );
    }

    final contentType = request._safeContentType;
    if (contentType != null) {
      if (contentType.primaryType == 'application' &&
          (contentType.subType == 'json' ||
              contentType.subType.endsWith('+json'))) {
        return const HttpControllerBehavior.next();
      }

      if (allowMultipart && contentType.primaryType == 'multipart') {
        return const HttpControllerBehavior.next();
      }
    }

    throw const HttpError.unsupportedMediaType(
      'Content-Type must be application/json',
    );
  }
}
