import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mime/mime.dart';

part 'router.dart';
part 'controller.dart';
part 'utils.dart';
part 'extensions.dart';
part 'models.dart';
part 'schema.dart';

typedef HttpErrorCallback = FutureOr<void> Function(
  HttpRequest request,
  Object? error,
  StackTrace stackTrace,
);

/// Unified HTTP error responder receiving every framework-generated error
/// (`400`, `404`, `405`, `413`, `414`, `500`, `503`) and thrown [HttpError]s.
typedef HttpErrorHandler = FutureOr<void> Function(
  HttpRequest request,
  HttpError error,
);

class LiteServer {
  LiteServer({
    this.routes = const [],
    this.onRouteNotFound,
    this.errorHandler,
    this.onError,
    this.maxRequestSize = defaultMaxRequestSize,
    this.maxUriLength = defaultMaxUriLength,
    this.maxConcurrentRequests,
    this.requestTimeout = const Duration(seconds: 30),
  }) {
    if (maxRequestSize <= 0) {
      throw RangeError.value(maxRequestSize, 'maxRequestSize', 'must be > 0');
    }
    if (maxUriLength <= 0) {
      throw RangeError.value(maxUriLength, 'maxUriLength', 'must be > 0');
    }
    if (maxConcurrentRequests != null && maxConcurrentRequests! <= 0) {
      throw RangeError.value(
        maxConcurrentRequests!,
        'maxConcurrentRequests',
        'must be > 0',
      );
    }
    if (requestTimeout != null && requestTimeout!.isNegative) {
      throw ArgumentError.value(
        requestTimeout,
        'requestTimeout',
        'must not be negative',
      );
    }
    generateRouteMap();
  }

  /// Default ceiling for request bodies, 10MB.
  static const int defaultMaxRequestSize = 10 * 1024 * 1024;

  /// Default ceiling for request URI length, 8KB.
  static const int defaultMaxUriLength = 8 * 1024;

  final List<HttpRoute> routes;
  final FutureOr<void> Function(HttpRequest request)? onRouteNotFound;

  /// Unified responder formatting every framework error (`400`, `404`, `405`,
  /// `413`, `414`, `500`, `503`) and any [HttpError] thrown from handlers into
  /// a single application payload envelope.
  final HttpErrorHandler? errorHandler;

  final HttpErrorCallback? onError;

  /// Maximum number of body bytes accepted per request. Enforced both from
  /// `Content-Length` and while the body is being read, so a chunked upload
  /// without a declared length cannot slip past it.
  final int maxRequestSize;

  /// Maximum accepted length of `request.uri.toString()`. Requests exceeding
  /// this ceiling are rejected immediately with `414 Request-URI Too Long`.
  final int maxUriLength;

  /// Optional upper bound on in-flight requests per isolate. Excess requests
  /// receive `503 Service Unavailable` immediately.
  final int? maxConcurrentRequests;

  /// How long a request may take before it is answered with `408` and closed.
  /// Set to `null` to disable per-request timeouts (e.g. for SSE/streaming).
  final Duration? requestTimeout;

  /// Controllers passed to the most recent [listen] call.
  List<HttpController> controllers = [];

  /// Absolute route path to every route registered for that path.
  final routeMap = <String, List<_HttpRouteMapper>>{};

  /// Registered route paths in deterministic order.
  List<String> get registeredPaths => List.unmodifiable(routeMap.keys);

  /// Read-only descriptors of every registered route, usable by external
  /// introspection tools and OpenAPI / Scalar documentation controllers.
  List<HttpRouteInfo> get routesInfo => List.unmodifiable([
        for (final entries in routeMap.values)
          for (final mapper in entries) mapper.toInfo(),
      ]);

  /// Canonical path (`<name>` -> `<_>`) map used for duplicate detection.
  final _canonicalRoutes = <String, List<_HttpRouteMapper>>{};

  /// Paths without placeholders, matched with a map lookup.
  final _literalRoutes = <String, List<_HttpRouteMapper>>{};

  /// Paths with `<parameter>` placeholders, matched against their pattern.
  final _dynamicRoutes = <_HttpRouteMapper>[];

  /// [HttpStaticRoute] mount points, matched by path prefix.
  final _staticFileRoutes = <_HttpRouteMapper>[];

  int _activeRequests = 0;

  /// Current number of in-flight requests being handled by this server.
  int get activeRequests => _activeRequests;

  /// Starts handling requests from [server].
  ///
  /// The returned subscription lets the caller stop serving without closing
  /// [server] itself.
  StreamSubscription<HttpRequest> listen(
    HttpServer server, {
    List<HttpController> controllers = const [],
    HttpErrorCallback? onError,
    bool logStartup = true,
  }) {
    this.controllers = controllers;

    final subscription = server.listen(
      (request) => _handle(request, controllers, onError).ignore(),
      cancelOnError: false,
      onError: (Object error, StackTrace stackTrace) {
        // ignore: avoid_print
        print('LiteServer socket error: $error');
      },
    );

    if (logStartup) {
      // ignore: avoid_print
      print('LiteServer running on ${server.address.address}:${server.port}');
    }

    return subscription;
  }

  /// Rebuilds the route table from [routes].
  ///
  /// Throws an [ArgumentError] when a path is nested incorrectly or when two
  /// routes claim the same path structure and method.
  void generateRouteMap() {
    routeMap.clear();
    _canonicalRoutes.clear();
    _literalRoutes.clear();
    _dynamicRoutes.clear();
    _staticFileRoutes.clear();

    _collectRoutes(routes, const [], const []);

    // Longest mount first so `/images/thumbs` wins over `/images`.
    _staticFileRoutes.sort((a, b) => b.path.length.compareTo(a.path.length));
  }

  void _collectRoutes(
    List<HttpRoute> routes,
    List<HttpController> parentControllers,
    List<String> parentPaths,
  ) {
    for (final route in routes) {
      if (parentPaths.isNotEmpty && route.path.startsWith('/')) {
        throw ArgumentError.value(
          route.path,
          'path',
          'sub route paths must not start with "/"',
        );
      }

      if (parentPaths.isEmpty && !route.path.startsWith('/')) {
        throw ArgumentError.value(
          route.path,
          'path',
          'top level route paths must start with "/"',
        );
      }

      final paths = [...parentPaths, route.path];
      final controllers = [...parentControllers, ...?route.controllers];

      _collectRoutes(route.routes ?? const [], controllers, paths);

      /// A route without a handler only groups its children.
      if (route.handler == null) {
        continue;
      }

      _register(
        _HttpRouteMapper(route, controllers, _HttpUtils.normalizePath(paths)),
      );
    }
  }

  void _register(_HttpRouteMapper mapper) {
    final canonicalSiblings =
        _canonicalRoutes.putIfAbsent(mapper.canonicalPath, () => []);

    for (final sibling in canonicalSiblings) {
      final overlap = sibling.methods.intersection(mapper.methods);

      if (overlap.isNotEmpty) {
        throw ArgumentError.value(
          mapper.path,
          'routes',
          'duplicate route for ${overlap.join(', ')}',
        );
      }
    }

    canonicalSiblings.add(mapper);
    routeMap.putIfAbsent(mapper.path, () => []).add(mapper);

    if (mapper.isStaticFileRoute) {
      _staticFileRoutes.add(mapper);
    } else if (mapper.isDynamic) {
      _dynamicRoutes.add(mapper);
    } else {
      (_literalRoutes[mapper.path] ??= []).add(mapper);
    }
  }

  /// Resolves [request] to the route that should handle it.
  (_HttpRouteMapper?, Map<String, String>) findRoute(HttpRequest request) {
    final resolution = _resolve(request.uri.path, request.method);
    return (resolution.mapper, resolution.pathParameters);
  }

  /// Matches literal paths first, then paths with placeholders, then static
  /// file mounts, so a concrete route always wins over a broader one.
  _RouteResolution _resolve(String requestPath, String method) {
    final path = _HttpUtils.normalizeRequestPath(requestPath);
    final upperMethod = method.toUpperCase();
    Set<String>? allowedMethods;

    final literalMatches = _literalRoutes[path];
    if (literalMatches != null) {
      for (final mapper in literalMatches) {
        if (mapper.methods.contains(upperMethod)) {
          return _RouteResolution(mapper: mapper);
        }

        (allowedMethods ??= <String>{}).addAll(mapper.methods);
      }
    }

    for (final mapper in _dynamicRoutes) {
      final params = _HttpUtils.matchParams(
        mapper.pattern!,
        mapper.parameterNames,
        path,
      );

      if (params == null) {
        continue;
      }

      if (mapper.methods.contains(upperMethod)) {
        return _RouteResolution(mapper: mapper, pathParameters: params);
      }

      (allowedMethods ??= <String>{}).addAll(mapper.methods);
    }

    for (final mapper in _staticFileRoutes) {
      if (!_isUnderMount(path, mapper.path)) {
        continue;
      }

      if (mapper.methods.contains(upperMethod)) {
        return _RouteResolution(mapper: mapper);
      }

      (allowedMethods ??= <String>{}).addAll(mapper.methods);
    }

    return _RouteResolution(allowedMethods: allowedMethods ?? const {});
  }

  static bool _isUnderMount(String path, String mountPath) {
    if (mountPath == '/') {
      return true;
    }

    return path == mountPath || path.startsWith('$mountPath/');
  }

  Future<void> requestHandler(HttpRequest request) {
    return _handle(request, controllers);
  }

  /// Runs [controllers] in order. Returns `false` when one of them stops the
  /// request.
  Future<bool> _runControllers(
    List<HttpController> controllers,
    HttpRequest request,
    Map<String, Object?> extras,
    List<HttpErrorCallback> errorListeners,
  ) async {
    for (final controller in controllers) {
      errorListeners.add(controller.onError);
      final result = controller.onRequest(request);
      final behavior =
          result is Future<HttpControllerBehavior> ? await result : result;

      if (!behavior.next) {
        return false;
      }

      if (behavior.extra.isNotEmpty) {
        extras.addAll(behavior.extra);
      }
    }

    return true;
  }

  Future<void> _handle(
    HttpRequest request,
    List<HttpController> globalControllers, [
    HttpErrorCallback? listenOnError,
  ]) async {
    final concurrencyCap = maxConcurrentRequests;
    if (concurrencyCap != null && _activeRequests >= concurrencyCap) {
      await _respondError(
        request,
        const HttpError(
          HttpStatus.serviceUnavailable,
          'Server busy',
          code: 'SERVICE_UNAVAILABLE',
        ),
        closeConnection: true,
      );
      return;
    }

    _activeRequests++;

    final errorListeners = <HttpErrorCallback>[];
    var timedOut = false;

    final timeoutTimer = requestTimeout == null
        ? null
        : Timer(requestTimeout!, () {
            timedOut = true;

            try {
              request.response
                ..persistentConnection = false
                ..statusCode = HttpStatus.requestTimeout;
            } catch (_) {
              // Headers already sent; still close below to break slow reads.
            }

            request.response.close().ignore();
          });

    /// Published so the body helpers can enforce the same ceiling while they
    /// read, without every handler having to pass it around.
    _maxBodySizes[request] = maxRequestSize;

    try {
      final uri = request.uri;
      if (uri.path.length + uri.query.length > maxUriLength) {
        await _respondError(
          request,
          const HttpError(
            HttpStatus.requestUriTooLong,
            'Request URI too long',
            code: 'URI_TOO_LONG',
          ),
          closeConnection: true,
        );
        return;
      }

      if (request.headers.contentLength > maxRequestSize) {
        await _respondError(
          request,
          HttpRequestTooLargeException(maxRequestSize),
          closeConnection: true,
        );
        return;
      }

      final extras = <String, Object?>{};

      /// Global controllers run for every request, matched or not.
      if (globalControllers.isNotEmpty &&
          !await _runControllers(
            globalControllers,
            request,
            extras,
            errorListeners,
          )) {
        return;
      }

      final resolution = _resolve(uri.path, request.method);
      final mapper = resolution.mapper;

      if (mapper == null) {
        if (resolution.allowedMethods.isNotEmpty) {
          request.response.headers.set(
            HttpHeaders.allowHeader,
            resolution.allowedMethods.join(', '),
          );

          await _respondError(
            request,
            const HttpError(
              HttpStatus.methodNotAllowed,
              'Method not allowed',
              code: 'METHOD_NOT_ALLOWED',
            ),
            emptyDefaultBody: true,
          );
          return;
        }

        if (onRouteNotFound != null) {
          await onRouteNotFound!(request);
          return;
        }

        await _respondError(
          request,
          const HttpError.notFound(),
          emptyDefaultBody: true,
        );
        return;
      }

      if (mapper.controllers.isNotEmpty &&
          !await _runControllers(
            mapper.controllers,
            request,
            extras,
            errorListeners,
          )) {
        return;
      }

      HttpSchema? validatedSchema;
      final schemaFactory = mapper.route.schema;
      if (schemaFactory != null) {
        validatedSchema = schemaFactory();
        final validation = validatedSchema._validate(
          request,
          pathParameters: resolution.pathParameters,
        );
        if (validation is Future<void>) {
          await validation;
        }
      }

      await mapper.route.handler!(
        request,
        HttpRoutePayload(
          path: mapper.path,
          extras: extras,
          pathParameters: resolution.pathParameters,
          schema: validatedSchema,
        ),
      );
    } catch (error, stackTrace) {
      if (timedOut) {
        return;
      }

      if (error is HttpValidationException) {
        final failedSchema = error.schema;
        if (failedSchema != null) {
          failedSchema._serverErrorHandler = errorHandler;
          try {
            await failedSchema.onValidationError(request, error.errors);
          } catch (_) {
            // Response already committed or client disconnected.
          } finally {
            failedSchema._serverErrorHandler = null;
          }
          return;
        }

        if (errorHandler != null) {
          await _respondError(request, error);
          return;
        }

        await _respondJsonQuietly(
          request,
          HttpStatus.badRequest,
          {'error': error.message, 'details': error.errors},
        );
        return;
      }

      if (error is HttpError) {
        if (error.statusCode >= HttpStatus.internalServerError) {
          await _notifyErrorListeners(
            errorListeners,
            request,
            error,
            stackTrace,
          );
        }
        await _respondError(request, error);
        return;
      }

      await _notifyErrorListeners(errorListeners, request, error, stackTrace);

      final handler = listenOnError ?? onError;

      if (handler != null) {
        try {
          await handler(request, error, stackTrace);
        } catch (e) {
          // ignore: avoid_print
          print('Error in global error handler: $e');
        }
        return;
      }

      await _respondError(
        request,
        HttpError(
          HttpStatus.internalServerError,
          'Internal server error',
          code: 'INTERNAL_ERROR',
          cause: error,
        ),
        emptyDefaultBody: true,
      );
    } finally {
      timeoutTimer?.cancel();
      _maxBodySizes[request] = null;
      _activeRequests--;
    }
  }

  static Future<void> _notifyErrorListeners(
    List<HttpErrorCallback> errorListeners,
    HttpRequest request,
    Object? error,
    StackTrace stackTrace,
  ) async {
    for (final callback in errorListeners) {
      try {
        await callback(request, error, stackTrace);
      } catch (e) {
        // ignore: avoid_print
        print('Error in error listener: $e');
      }
    }
  }

  Future<void> _respondError(
    HttpRequest request,
    HttpError error, {
    bool closeConnection = false,
    bool emptyDefaultBody = false,
  }) async {
    if (closeConnection) {
      try {
        request.response.persistentConnection = false;
      } catch (_) {
        // Response already committed.
      }
    }

    final handler = errorHandler;
    if (handler != null) {
      try {
        await handler(request, error);
      } catch (e) {
        // ignore: avoid_print
        print('Error in errorHandler: $e');
      }
      return;
    }

    await _respondQuietly(
      request,
      error.statusCode,
      emptyDefaultBody ? null : error.message,
    );
  }

  /// Sends [statusCode], swallowing the failure when the response is already
  /// committed or the client is gone.
  static Future<void> _respondQuietly(
    HttpRequest request,
    int statusCode,
    String? message, {
    bool closeConnection = false,
  }) async {
    try {
      if (closeConnection) {
        request.response.persistentConnection = false;
      }
      await request.response.status(statusCode, message: message);
    } catch (_) {
      // Nothing can be delivered anymore.
    }
  }

  static Future<void> _respondJsonQuietly(
    HttpRequest request,
    int statusCode,
    Object data,
  ) async {
    try {
      await request.response.json(data, code: statusCode);
    } catch (_) {
      // Nothing can be delivered anymore.
    }
  }
}
