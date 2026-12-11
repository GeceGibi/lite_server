import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:mime/mime.dart';

part 'router.dart';
part 'static_route.dart';
part 'controller.dart';
part 'controllers/logger.dart';
part 'controllers/cors.dart';
part 'controllers/csrf.dart';
part 'controllers/security_headers.dart';
part 'controllers/json_content_type.dart';
part 'controllers/request_id.dart';
part 'controllers/rate_limit.dart';
part 'sse.dart';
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
  /// `Content-Length` and while the body is being read.
  final int maxRequestSize;

  /// Maximum accepted length of `uri.path + uri.query` (`414`).
  final int maxUriLength;

  /// Optional upper bound on in-flight requests per isolate (`503`).
  final int? maxConcurrentRequests;

  /// Per-request timeout (`408`). Set to `null` to disable (e.g. SSE).
  final Duration? requestTimeout;

  /// Controllers passed to the most recent [listen] call.
  List<HttpController> controllers = [];

  /// Absolute route path to every route registered for that path.
  final routeMap = <String, List<_HttpRouteMapper>>{};

  /// Registered route paths in deterministic order.
  List<String> get registeredPaths => List.unmodifiable(routeMap.keys);

  /// Read-only descriptors of every registered route for introspection/docs.
  List<HttpRouteInfo> get routesInfo => List.unmodifiable([
        for (final entries in routeMap.values)
          for (final mapper in entries) mapper.toInfo(),
      ]);

  final _literalRoutes = <String, List<_HttpRouteMapper>>{};
  final _dynamicRoutes = <_HttpRouteMapper>[];
  final _staticFileRoutes = <_HttpRouteMapper>[];
  final _bindings = <(HttpServer, StreamSubscription<HttpRequest>)>[];

  int _activeRequests = 0;
  bool _closing = false;
  Completer<void>? _drainCompleter;

  /// Current number of in-flight requests being handled by this server.
  int get activeRequests => _activeRequests;

  /// Starts handling requests from [server].
  StreamSubscription<HttpRequest> listen(
    HttpServer server, {
    List<HttpController> controllers = const [],
    HttpErrorCallback? onError,
    bool logStartup = true,
  }) {
    _closing = false;
    this.controllers = controllers;

    final subscription = server.listen(
      (request) => _handle(request, controllers, onError).ignore(),
      cancelOnError: false,
      onError: (Object error, StackTrace stackTrace) {
        // ignore: avoid_print
        print('LiteServer socket error: $error');
      },
    );

    _bindings.add((server, subscription));

    if (logStartup) {
      // ignore: avoid_print
      print('LiteServer running on ${server.address.address}:${server.port}');
    }

    return subscription;
  }

  /// Gracefully stops accepting new requests, waits up to [drainTimeout] for
  /// in-flight requests to complete, and closes bound [HttpServer] instances
  /// when [closeHttpServers] is `true`.
  Future<void> close({
    Duration drainTimeout = const Duration(seconds: 10),
    bool closeHttpServers = true,
  }) async {
    _closing = true;
    final activeBindings = List.of(_bindings);
    _bindings.clear();

    for (final (_, sub) in activeBindings) {
      await sub.cancel();
    }

    if (_activeRequests > 0) {
      final completer = _drainCompleter ??= Completer<void>();
      if (drainTimeout > Duration.zero) {
        await completer.future.timeout(drainTimeout, onTimeout: () {});
      }
      _drainCompleter = null;
    }

    if (closeHttpServers) {
      final force = _activeRequests > 0;
      for (final (server, _) in activeBindings) {
        await server.close(force: force);
      }
    }
  }

  /// Rebuilds the route table from [routes].
  void generateRouteMap() {
    routeMap.clear();
    _literalRoutes.clear();
    _dynamicRoutes.clear();
    _staticFileRoutes.clear();

    final canonicalRoutes = <String, List<_HttpRouteMapper>>{};
    _collectRoutes(routes, const [], const [], canonicalRoutes);

    // Longest mount first so `/images/thumbs` wins over `/images`.
    _staticFileRoutes.sort((a, b) => b.path.length.compareTo(a.path.length));
  }

  void _collectRoutes(
    List<HttpRoute> routes,
    List<HttpController> parentControllers,
    List<String> parentPaths,
    Map<String, List<_HttpRouteMapper>> canonicalRoutes,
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

      _collectRoutes(
        route.routes ?? const [],
        controllers,
        paths,
        canonicalRoutes,
      );

      if (route.handler == null) {
        continue;
      }

      _register(
        _HttpRouteMapper(route, controllers, _HttpUtils.normalizePath(paths)),
        canonicalRoutes,
      );
    }
  }

  void _register(
    _HttpRouteMapper mapper,
    Map<String, List<_HttpRouteMapper>> canonicalRoutes,
  ) {
    final siblings =
        canonicalRoutes.putIfAbsent(mapper.canonicalPath, () => []);

    for (final sibling in siblings) {
      final overlap = sibling.methods.intersection(mapper.methods);
      if (overlap.isNotEmpty) {
        throw ArgumentError.value(
          mapper.path,
          'routes',
          'duplicate route for ${overlap.join(', ')}',
        );
      }
    }

    siblings.add(mapper);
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

  _RouteResolution _resolve(String requestPath, String method) {
    final path = _HttpUtils.normalizeRequestPath(requestPath);
    final upperMethod = method.toUpperCase();
    final isHead = upperMethod == 'HEAD';
    Set<String>? allowedMethods;

    final literalMatches = _literalRoutes[path];
    if (literalMatches != null) {
      _HttpRouteMapper? headFallback;
      for (final mapper in literalMatches) {
        if (mapper.methods.contains(upperMethod)) {
          return _RouteResolution(mapper: mapper);
        }
        if (isHead && mapper.methods.contains('GET')) {
          headFallback ??= mapper;
        }
        (allowedMethods ??= <String>{}).addAll(mapper.methods);
      }
      if (headFallback != null) {
        return _RouteResolution(mapper: headFallback);
      }
    }

    _HttpRouteMapper? dynamicHeadFallback;
    Map<String, String>? dynamicHeadParams;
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
      if (isHead &&
          dynamicHeadFallback == null &&
          mapper.methods.contains('GET')) {
        dynamicHeadFallback = mapper;
        dynamicHeadParams = params;
      }
      (allowedMethods ??= <String>{}).addAll(mapper.methods);
    }
    if (dynamicHeadFallback != null) {
      return _RouteResolution(
        mapper: dynamicHeadFallback,
        pathParameters: dynamicHeadParams!,
      );
    }

    _HttpRouteMapper? staticHeadFallback;
    for (final mapper in _staticFileRoutes) {
      if (!_isUnderMount(path, mapper.path)) {
        continue;
      }
      if (mapper.methods.contains(upperMethod)) {
        return _RouteResolution(mapper: mapper);
      }
      if (isHead && mapper.methods.contains('GET')) {
        staticHeadFallback ??= mapper;
      }
      (allowedMethods ??= <String>{}).addAll(mapper.methods);
    }
    if (staticHeadFallback != null) {
      return _RouteResolution(mapper: staticHeadFallback);
    }

    if (allowedMethods != null && allowedMethods.contains('GET')) {
      allowedMethods.add('HEAD');
    }

    return _RouteResolution(allowedMethods: allowedMethods ?? const {});
  }

  static bool _isUnderMount(String path, String mountPath) {
    return mountPath == '/' ||
        path == mountPath ||
        path.startsWith('$mountPath/');
  }

  Future<void> requestHandler(HttpRequest request) {
    return _handle(request, controllers);
  }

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
    if (_closing) {
      await _respondError(
        request,
        const HttpError(
          HttpStatus.serviceUnavailable,
          'Server shutting down',
          code: 'SERVICE_UNAVAILABLE',
        ),
        closeConnection: true,
      );
      return;
    }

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
    Timer? timeoutTimer;

    void setTimeout(Duration? duration) {
      timeoutTimer?.cancel();
      if (duration == null || duration == Duration.zero) {
        timeoutTimer = null;
        return;
      }
      timeoutTimer = Timer(duration, () {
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
    }

    setTimeout(requestTimeout);
    _maxBodySizes[request] = maxRequestSize;

    try {
      await _dispatch(
        request,
        globalControllers,
        errorListeners,
        setTimeout,
      );
    } catch (error, stackTrace) {
      if (!timedOut) {
        await _handleError(
          request,
          error,
          stackTrace,
          errorListeners,
          listenOnError,
        );
      }
    } finally {
      timeoutTimer?.cancel();
      _maxBodySizes[request] = null;
      _activeRequests--;
      if (_closing && _activeRequests == 0) {
        final completer = _drainCompleter;
        if (completer != null && !completer.isCompleted) {
          completer.complete();
        }
      }
    }
  }

  Future<void> _dispatch(
    HttpRequest request,
    List<HttpController> globalControllers,
    List<HttpErrorCallback> errorListeners,
    void Function(Duration? duration) setTimeout,
  ) async {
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

    final extras = <String, Object?>{};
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

    // Enforce body size ceiling after global controllers (SecurityHeaders +
    // CORS) so browsers see a real `413` instead of a masked CORS error, and
    // per-route `maxRequestSize` overrides take effect cleanly.
    final effectiveMaxSize = mapper?.route.maxRequestSize ?? maxRequestSize;
    _maxBodySizes[request] = effectiveMaxSize;
    if (request.headers.contentLength > effectiveMaxSize) {
      await _respondError(
        request,
        HttpRequestTooLargeException(effectiveMaxSize),
        closeConnection: true,
      );
      return;
    }

    if (mapper == null) {
      if (resolution.allowedMethods.isNotEmpty) {
        request.response.headers.set(
          HttpHeaders.allowHeader,
          resolution.allowedMethods.join(', '),
        );
        await _respondError(
          request,
          const HttpError.methodNotAllowed(),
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

    final routeTimeout = mapper.route.requestTimeout;
    if (routeTimeout != null) {
      setTimeout(routeTimeout);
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
  }

  Future<void> _handleError(
    HttpRequest request,
    Object error,
    StackTrace stackTrace,
    List<HttpErrorCallback> errorListeners,
    HttpErrorCallback? listenOnError,
  ) async {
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

      try {
        await request.response.json(
          {'error': error.message, 'details': error.errors},
          code: HttpStatus.badRequest,
        );
      } catch (_) {}
      return;
    }

    if (error is HttpError) {
      if (error.statusCode >= HttpStatus.internalServerError) {
        await _notifyErrorListeners(errorListeners, request, error, stackTrace);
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
        stackTrace: stackTrace,
      ),
      emptyDefaultBody: true,
    );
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
      } catch (_) {}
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

  static Future<void> _respondQuietly(
    HttpRequest request,
    int statusCode,
    String? message,
  ) async {
    try {
      await request.response.status(statusCode, message: message);
    } catch (_) {}
  }
}
