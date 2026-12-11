part of 'lite_server.dart';

class HttpRoute {
  const HttpRoute({
    required this.path,
    required this.methods,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
    this.maxRequestSize,
    this.requestTimeout,
  });

  /// Groups nested [routes] under a shared [path] and optional [controllers]
  /// without attaching a handler to the prefix itself.
  ///
  /// Nested child routes may use `path: ''` as an index route to register
  /// multiple methods directly on the group's path.
  const HttpRoute.group({
    required this.path,
    required List<HttpRoute> this.routes,
    this.controllers,
  })  : methods = const {},
        handler = null,
        schema = null,
        maxRequestSize = null,
        requestTimeout = null;

  const HttpRoute.get({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
    this.maxRequestSize,
    this.requestTimeout,
  }) : methods = const {'GET'};

  const HttpRoute.post({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
    this.maxRequestSize,
    this.requestTimeout,
  }) : methods = const {'POST'};

  const HttpRoute.put({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
    this.maxRequestSize,
    this.requestTimeout,
  }) : methods = const {'PUT'};

  const HttpRoute.patch({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
    this.maxRequestSize,
    this.requestTimeout,
  }) : methods = const {'PATCH'};

  const HttpRoute.delete({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
    this.maxRequestSize,
    this.requestTimeout,
  }) : methods = const {'DELETE'};

  const HttpRoute.head({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
    this.maxRequestSize,
    this.requestTimeout,
  }) : methods = const {'HEAD'};

  const HttpRoute.options({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
    this.maxRequestSize,
    this.requestTimeout,
  }) : methods = const {'OPTIONS'};

  const HttpRoute.all({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
    this.maxRequestSize,
    this.requestTimeout,
  }) : methods = const {
          'POST',
          'GET',
          'OPTIONS',
          'HEAD',
          'PATCH',
          'DELETE',
          'PUT',
        };

  /// Sentinel passed to [requestTimeout] to disable timeouts on a route
  /// (e.g. SSE or long-running streams).
  static const Duration noTimeout = Duration.zero;

  /// Defines a route whose handler receives the validated [HttpSchema] [S]
  /// directly without an explicit `payload.schema<S>()` call.
  static HttpRoute typed<S extends HttpSchema>({
    required String path,
    required Set<String> methods,
    required HttpSchemaFactory<S> schema,
    required FutureOr<void> Function(
      HttpRequest request,
      HttpRoutePayload payload,
      S input,
    ) handler,
    List<HttpController>? controllers,
    List<HttpRoute>? routes,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) {
    return HttpRoute(
      path: path,
      methods: methods,
      schema: schema,
      controllers: controllers,
      routes: routes,
      maxRequestSize: maxRequestSize,
      requestTimeout: requestTimeout,
      handler: (request, payload) =>
          handler(request, payload, payload.schema<S>()),
    );
  }

  static HttpRoute typedGet<S extends HttpSchema>({
    required String path,
    required HttpSchemaFactory<S> schema,
    required FutureOr<void> Function(
      HttpRequest request,
      HttpRoutePayload payload,
      S input,
    ) handler,
    List<HttpController>? controllers,
    List<HttpRoute>? routes,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      typed<S>(
        path: path,
        methods: const {'GET'},
        schema: schema,
        handler: handler,
        controllers: controllers,
        routes: routes,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  static HttpRoute typedPost<S extends HttpSchema>({
    required String path,
    required HttpSchemaFactory<S> schema,
    required FutureOr<void> Function(
      HttpRequest request,
      HttpRoutePayload payload,
      S input,
    ) handler,
    List<HttpController>? controllers,
    List<HttpRoute>? routes,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      typed<S>(
        path: path,
        methods: const {'POST'},
        schema: schema,
        handler: handler,
        controllers: controllers,
        routes: routes,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  static HttpRoute typedPut<S extends HttpSchema>({
    required String path,
    required HttpSchemaFactory<S> schema,
    required FutureOr<void> Function(
      HttpRequest request,
      HttpRoutePayload payload,
      S input,
    ) handler,
    List<HttpController>? controllers,
    List<HttpRoute>? routes,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      typed<S>(
        path: path,
        methods: const {'PUT'},
        schema: schema,
        handler: handler,
        controllers: controllers,
        routes: routes,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  static HttpRoute typedPatch<S extends HttpSchema>({
    required String path,
    required HttpSchemaFactory<S> schema,
    required FutureOr<void> Function(
      HttpRequest request,
      HttpRoutePayload payload,
      S input,
    ) handler,
    List<HttpController>? controllers,
    List<HttpRoute>? routes,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      typed<S>(
        path: path,
        methods: const {'PATCH'},
        schema: schema,
        handler: handler,
        controllers: controllers,
        routes: routes,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  static HttpRoute typedDelete<S extends HttpSchema>({
    required String path,
    required HttpSchemaFactory<S> schema,
    required FutureOr<void> Function(
      HttpRequest request,
      HttpRoutePayload payload,
      S input,
    ) handler,
    List<HttpController>? controllers,
    List<HttpRoute>? routes,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      typed<S>(
        path: path,
        methods: const {'DELETE'},
        schema: schema,
        handler: handler,
        controllers: controllers,
        routes: routes,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  /// Absolute path for top level routes (`/users`), relative for nested ones
  /// (`users`, or `''` for a group index route). May contain `<name>`
  /// placeholders.
  final String path;

  /// Methods this route answers. Matching is case insensitive.
  final Set<String> methods;

  final FutureOr<void> Function(HttpRequest request, HttpRoutePayload payload)?
      handler;

  /// Optional per-request schema factory validated before [handler] runs.
  /// When `null`, incoming payloads are accepted without schema enforcement.
  final HttpSchemaFactory<HttpSchema>? schema;

  /// Nested routes, appended to [path]. A route without a [handler] acts as a
  /// grouping node for its [routes].
  final List<HttpRoute>? routes;

  /// Controllers that run for this route and every route nested under it.
  final List<HttpController>? controllers;

  /// Optional per-route body byte limit overriding [LiteServer.maxRequestSize]
  /// (useful for large upload routes or tight endpoints).
  final int? maxRequestSize;

  /// Optional per-route timeout overriding [LiteServer.requestTimeout].
  /// Pass [HttpRoute.noTimeout] (`Duration.zero`) to disable timeout (SSE).
  final Duration? requestTimeout;
}
