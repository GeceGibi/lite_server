part of 'lite_server.dart';

/// A route flattened to its absolute path, together with every controller it
/// inherited from its ancestors.
///
/// The path pattern and the upper cased method set are computed once here so
/// request handling never has to build a [RegExp] per request.
class _HttpRouteMapper {
  _HttpRouteMapper(this.route, this.controllers, this.path)
      : isStaticFileRoute = route is HttpStaticRoute,
        methods = {
          for (final method in route.methods) method.toUpperCase(),
        },
        canonicalPath = _HttpUtils.canonicalPath(path),
        _compiled = _HttpUtils.compile(path),
        schemaSample = route.schema?.call() {
    _validateSchemaConfig();
  }

  void _validateSchemaConfig() {
    final routeMaxSize = route.maxRequestSize;
    if (routeMaxSize != null && routeMaxSize <= 0) {
      throw RangeError.value(routeMaxSize, 'maxRequestSize', 'must be > 0');
    }

    final routeTimeout = route.requestTimeout;
    if (routeTimeout != null && routeTimeout.isNegative) {
      throw ArgumentError.value(
        routeTimeout,
        'requestTimeout',
        'must not be negative',
      );
    }

    final sample = schemaSample;
    if (sample == null) {
      return;
    }

    final maxBytes = sample.maxBodyBytes;
    if (maxBytes != null && maxBytes <= 0) {
      throw RangeError.value(maxBytes, 'maxBodyBytes', 'must be > 0');
    }

    final seen = <(FieldSource, String)>{};
    for (final field in sample.fields) {
      if (!seen.add((field.source, field.name))) {
        throw ArgumentError.value(
          field.name,
          'schema',
          'duplicate ${field.source.name} field "${field.name}" on "$path"',
        );
      }

      if (field.source == FieldSource.path) {
        if (!parameterNames.contains(field.name)) {
          throw ArgumentError.value(
            field.name,
            'schema',
            'path field "${field.name}" not found in route "$path" '
                '(parameters: ${parameterNames.join(', ')})',
          );
        }
        if (field.jsonType == 'array' || field.jsonType == 'object') {
          throw ArgumentError.value(
            field.name,
            'schema',
            'path field "${field.name}" cannot have type "${field.jsonType}"',
          );
        }
      }
    }
  }

  final HttpRoute route;
  final List<HttpController> controllers;
  final String path;
  final String canonicalPath;
  final Set<String> methods;
  final bool isStaticFileRoute;
  final HttpSchema? schemaSample;

  final (RegExp?, List<String>) _compiled;

  RegExp? get pattern => _compiled.$1;
  List<String> get parameterNames => _compiled.$2;

  /// Whether the path contains at least one `<parameter>` placeholder.
  bool get isDynamic => _compiled.$1 != null;

  HttpRouteInfo toInfo() => HttpRouteInfo(
        path: path,
        methods: Set.unmodifiable(methods),
        pathParameters: List.unmodifiable(parameterNames),
        isStatic: isStaticFileRoute,
        schema: schemaSample,
      );
}

/// Public, read-only descriptor of a registered route for introspection and
/// documentation generators (such as OpenAPI / Scalar).
class HttpRouteInfo {
  const HttpRouteInfo({
    required this.path,
    required this.methods,
    required this.pathParameters,
    required this.isStatic,
    this.schema,
  });

  final String path;
  final Set<String> methods;
  final List<String> pathParameters;
  final bool isStatic;

  /// Sample [HttpSchema] instance created once at route registration, or
  /// `null` when the route defines no schema.
  final HttpSchema? schema;
}

/// Outcome of resolving a request against the route table.
class _RouteResolution {
  const _RouteResolution({
    this.mapper,
    this.pathParameters = const {},
    this.allowedMethods = const {},
  });

  /// The route that will handle the request, or `null` when nothing matched.
  final _HttpRouteMapper? mapper;

  final Map<String, String> pathParameters;

  /// Methods registered for a path that matched while [mapper] is `null`, used
  /// to answer `405` with a correct `Allow` header.
  final Set<String> allowedMethods;
}

/// Everything the router resolved for the current request.
class HttpRoutePayload {
  const HttpRoutePayload({
    this.path = '',
    this.pathParameters = const {},
    this.extras = const {},
    HttpSchema? schema,
  }) : _schema = schema;

  /// Registered path of the matched route, e.g. `/user/<id>`.
  final String path;

  /// Decoded `<parameter>` values captured from the request path.
  final Map<String, String> pathParameters;

  /// Values contributed by the controllers that ran before the handler.
  final Map<String, Object?> extras;

  final HttpSchema? _schema;

  /// Path parameter [name], or `null` when the route does not declare it.
  String? parameter(String name) => pathParameters[name];

  /// Extra [key] when it is present and of type [T], `null` otherwise.
  T? extra<T>(String key) {
    final value = extras[key];
    return value is T ? value : null;
  }

  /// Validated [HttpSchema] instance of type [S] for this request.
  ///
  /// Throws [StateError] when the route has no schema or a different type.
  S schema<S extends HttpSchema>() {
    final value = _schema;
    if (value is S) {
      return value;
    }

    throw StateError('Expected schema of type $S, got ${value.runtimeType}');
  }

  /// Validated [HttpSchema] instance if the route declared one, or `null`.
  HttpSchema? get rawSchema => _schema;
}

/// Structured HTTP error carrying a [statusCode], [message], optional
/// machine-readable [code], [details], and [cause].
///
/// Generated automatically by [LiteServer] for framework errors (`400`, `404`,
/// `405`, `413`, `414`, `500`, `503`) and throwable from route handlers to
/// short-circuit into [LiteServer.errorHandler].
class HttpError implements Exception {
  const HttpError(
    this.statusCode,
    this.message, {
    this.code,
    this.details = const [],
    this.cause,
    this.stackTrace,
  });

  const HttpError.badRequest(
    String message, {
    String? code = 'BAD_REQUEST',
    List<String> details = const [],
  }) : this(HttpStatus.badRequest, message, code: code, details: details);

  const HttpError.unauthorized([
    String message = 'Unauthorized',
    String? code = 'UNAUTHORIZED',
  ]) : this(HttpStatus.unauthorized, message, code: code);

  const HttpError.forbidden([
    String message = 'Forbidden',
    String? code = 'FORBIDDEN',
  ]) : this(HttpStatus.forbidden, message, code: code);

  const HttpError.notFound([
    String message = 'Not found',
    String? code = 'NOT_FOUND',
  ]) : this(HttpStatus.notFound, message, code: code);

  const HttpError.methodNotAllowed([
    String message = 'Method not allowed',
    String? code = 'METHOD_NOT_ALLOWED',
  ]) : this(HttpStatus.methodNotAllowed, message, code: code);

  const HttpError.conflict(
    String message, {
    String? code = 'CONFLICT',
  }) : this(HttpStatus.conflict, message, code: code);

  const HttpError.unsupportedMediaType([
    String message = 'Unsupported media type',
    String? code = 'UNSUPPORTED_MEDIA_TYPE',
  ]) : this(HttpStatus.unsupportedMediaType, message, code: code);

  const HttpError.tooManyRequests([
    String message = 'Too many requests',
    String? code = 'TOO_MANY_REQUESTS',
  ]) : this(HttpStatus.tooManyRequests, message, code: code);

  final int statusCode;
  final String message;
  final String? code;
  final List<String> details;
  final Object? cause;
  final StackTrace? stackTrace;

  @override
  String toString() => 'HttpError($statusCode): $message';
}

/// Thrown when a request body grows past the configured ceiling.
///
/// [LiteServer] turns this into a `413 Request Entity Too Large` response.
class HttpRequestTooLargeException extends HttpError {
  const HttpRequestTooLargeException(this.limit)
      : super(
          HttpStatus.requestEntityTooLarge,
          'Request too large',
          code: 'PAYLOAD_TOO_LARGE',
        );

  /// Maximum number of bytes that were allowed.
  final int limit;

  @override
  String toString() => 'Request body exceeds the $limit byte limit';
}

/// Thrown when a client sends a malformed request body or header.
///
/// [LiteServer] turns this into a `400 Bad Request` response.
class HttpBadRequestException extends HttpError {
  const HttpBadRequestException(
    String message, {
    super.code = 'BAD_REQUEST',
    super.details = const [],
  }) : super(HttpStatus.badRequest, message);

  @override
  String toString() => 'HttpBadRequestException: $message';
}

/// Thrown when a `multipart/*` body cannot be parsed.
class HttpMultipartException extends HttpBadRequestException {
  const HttpMultipartException(super.message)
      : super(code: 'INVALID_MULTIPART');

  @override
  String toString() => 'HttpMultipartException: $message';
}
