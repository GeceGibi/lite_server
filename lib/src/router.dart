part of 'lite_server.dart';

typedef HttpRouteHandler = FutureOr<void> Function(
  HttpRequest request,
  HttpRoutePayload payload,
);

typedef HttpTypedRouteHandler<S extends HttpSchema> = FutureOr<void> Function(
  HttpRequest request,
  HttpRoutePayload payload,
  S input,
);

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
  /// Nested child routes may pass `path: ''` (or use [HttpRoute.at] cascades)
  /// to register multiple methods directly on the group's path.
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

  /// Creates a fluent [HttpRouteGroup] at [path] for registering child routes
  /// and same-path methods via Dart cascades (`..get`, `..typedPost`,
  /// `..group`, etc.).
  static HttpRouteGroup at(
    String path, {
    List<HttpController>? controllers,
  }) =>
      HttpRouteGroup(path, controllers: controllers);

  /// Defines a route whose handler receives the validated [HttpSchema] [S]
  /// directly without an explicit `payload.schema<S>()` call.
  static HttpRoute typed<S extends HttpSchema>({
    required String path,
    required Set<String> methods,
    required HttpSchemaFactory<S> schema,
    required HttpTypedRouteHandler<S> handler,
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
    required HttpTypedRouteHandler<S> handler,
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
    required HttpTypedRouteHandler<S> handler,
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
    required HttpTypedRouteHandler<S> handler,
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
    required HttpTypedRouteHandler<S> handler,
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
    required HttpTypedRouteHandler<S> handler,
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

  final HttpRouteHandler? handler;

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

/// Fluent [HttpRoute] group populated via Dart cascades (`..get`,
/// `..typedPost`, `..group`, etc.).
///
/// Because [HttpRouteGroup] extends [HttpRoute], it plugs directly into
/// `LiteServer(routes: [...])` or any nested `routes:` list.
///
/// ```dart
/// HttpRoute.at('/services', controllers: [adminAuth, csrf, jsonOnly])
///   ..get(_list)
///   ..typedPost(CreateServiceSchema.new, _create)
///   ..group('<id>', (r) => r
///     ..typedGet(ServiceIdPathSchema.new, _get)
///     ..typed(const {'PUT', 'PATCH'}, ServiceIdPathSchema.new, _update)
///     ..typedDelete(ServiceDeleteQuerySchema.new, _delete)
///     ..post(_start, path: 'start'),
///   )
/// ```
class HttpRouteGroup extends HttpRoute {
  HttpRouteGroup(
    String path, {
    List<HttpController>? controllers,
  }) : this._(path, <HttpRoute>[], controllers: controllers);

  HttpRouteGroup._(
    String path,
    this._children, {
    super.controllers,
  }) : super.group(path: path, routes: _children);

  final List<HttpRoute> _children;

  /// Appends a pre-built [HttpRoute] (including [HttpStaticRoute] or another
  /// [HttpRouteGroup]) under this group.
  void add(HttpRoute route) => _children.add(route);

  /// Appends multiple pre-built [routes] under this group.
  void addAll(Iterable<HttpRoute> routes) => _children.addAll(routes);

  /// Registers a nested [HttpRouteGroup] at relative [path].
  void group(
    String path,
    void Function(HttpRouteGroup group) build, {
    List<HttpController>? controllers,
  }) {
    final child = HttpRouteGroup(path, controllers: controllers);
    build(child);
    _children.add(child);
  }

  void route(
    Set<String> methods,
    HttpRouteHandler handler, {
    String path = '',
    HttpSchemaFactory<HttpSchema>? schema,
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) {
    _children.add(
      HttpRoute(
        path: path,
        methods: methods,
        handler: handler,
        schema: schema,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      ),
    );
  }

  void get(
    HttpRouteHandler handler, {
    String path = '',
    HttpSchemaFactory<HttpSchema>? schema,
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      route(
        const {'GET'},
        handler,
        path: path,
        schema: schema,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void post(
    HttpRouteHandler handler, {
    String path = '',
    HttpSchemaFactory<HttpSchema>? schema,
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      route(
        const {'POST'},
        handler,
        path: path,
        schema: schema,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void put(
    HttpRouteHandler handler, {
    String path = '',
    HttpSchemaFactory<HttpSchema>? schema,
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      route(
        const {'PUT'},
        handler,
        path: path,
        schema: schema,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void patch(
    HttpRouteHandler handler, {
    String path = '',
    HttpSchemaFactory<HttpSchema>? schema,
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      route(
        const {'PATCH'},
        handler,
        path: path,
        schema: schema,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void delete(
    HttpRouteHandler handler, {
    String path = '',
    HttpSchemaFactory<HttpSchema>? schema,
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      route(
        const {'DELETE'},
        handler,
        path: path,
        schema: schema,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void head(
    HttpRouteHandler handler, {
    String path = '',
    HttpSchemaFactory<HttpSchema>? schema,
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      route(
        const {'HEAD'},
        handler,
        path: path,
        schema: schema,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void options(
    HttpRouteHandler handler, {
    String path = '',
    HttpSchemaFactory<HttpSchema>? schema,
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      route(
        const {'OPTIONS'},
        handler,
        path: path,
        schema: schema,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void all(
    HttpRouteHandler handler, {
    String path = '',
    HttpSchemaFactory<HttpSchema>? schema,
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      route(
        const {'POST', 'GET', 'OPTIONS', 'HEAD', 'PATCH', 'DELETE', 'PUT'},
        handler,
        path: path,
        schema: schema,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void typed<S extends HttpSchema>(
    Set<String> methods,
    HttpSchemaFactory<S> schema,
    HttpTypedRouteHandler<S> handler, {
    String path = '',
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) {
    _children.add(
      HttpRoute.typed<S>(
        path: path,
        methods: methods,
        schema: schema,
        handler: handler,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      ),
    );
  }

  void typedGet<S extends HttpSchema>(
    HttpSchemaFactory<S> schema,
    HttpTypedRouteHandler<S> handler, {
    String path = '',
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      typed<S>(
        const {'GET'},
        schema,
        handler,
        path: path,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void typedPost<S extends HttpSchema>(
    HttpSchemaFactory<S> schema,
    HttpTypedRouteHandler<S> handler, {
    String path = '',
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      typed<S>(
        const {'POST'},
        schema,
        handler,
        path: path,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void typedPut<S extends HttpSchema>(
    HttpSchemaFactory<S> schema,
    HttpTypedRouteHandler<S> handler, {
    String path = '',
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      typed<S>(
        const {'PUT'},
        schema,
        handler,
        path: path,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void typedPatch<S extends HttpSchema>(
    HttpSchemaFactory<S> schema,
    HttpTypedRouteHandler<S> handler, {
    String path = '',
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      typed<S>(
        const {'PATCH'},
        schema,
        handler,
        path: path,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );

  void typedDelete<S extends HttpSchema>(
    HttpSchemaFactory<S> schema,
    HttpTypedRouteHandler<S> handler, {
    String path = '',
    List<HttpController>? controllers,
    int? maxRequestSize,
    Duration? requestTimeout,
  }) =>
      typed<S>(
        const {'DELETE'},
        schema,
        handler,
        path: path,
        controllers: controllers,
        maxRequestSize: maxRequestSize,
        requestTimeout: requestTimeout,
      );
}
