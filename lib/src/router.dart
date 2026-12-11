part of 'lite_server.dart';

class HttpRoute {
  const HttpRoute({
    required this.path,
    required this.methods,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
  });

  /// Groups nested [routes] under a shared [path] and optional [controllers]
  /// without attaching a handler to the prefix itself.
  const HttpRoute.group({
    required this.path,
    required List<HttpRoute> this.routes,
    this.controllers,
  })  : methods = const {},
        handler = null,
        schema = null;

  const HttpRoute.get({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
  }) : methods = const {'GET'};

  const HttpRoute.post({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
  }) : methods = const {'POST'};

  const HttpRoute.put({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
  }) : methods = const {'PUT'};

  const HttpRoute.patch({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
  }) : methods = const {'PATCH'};

  const HttpRoute.delete({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
  }) : methods = const {'DELETE'};

  const HttpRoute.head({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
  }) : methods = const {'HEAD'};

  const HttpRoute.options({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
  }) : methods = const {'OPTIONS'};

  const HttpRoute.all({
    required this.path,
    this.handler,
    this.schema,
    this.controllers,
    this.routes,
  }) : methods = const {
          'POST',
          'GET',
          'OPTIONS',
          'HEAD',
          'PATCH',
          'DELETE',
          'PUT',
        };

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
  }) {
    return HttpRoute(
      path: path,
      methods: methods,
      schema: schema,
      controllers: controllers,
      routes: routes,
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
  }) =>
      typed<S>(
        path: path,
        methods: const {'GET'},
        schema: schema,
        handler: handler,
        controllers: controllers,
        routes: routes,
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
  }) =>
      typed<S>(
        path: path,
        methods: const {'POST'},
        schema: schema,
        handler: handler,
        controllers: controllers,
        routes: routes,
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
  }) =>
      typed<S>(
        path: path,
        methods: const {'PUT'},
        schema: schema,
        handler: handler,
        controllers: controllers,
        routes: routes,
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
  }) =>
      typed<S>(
        path: path,
        methods: const {'PATCH'},
        schema: schema,
        handler: handler,
        controllers: controllers,
        routes: routes,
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
  }) =>
      typed<S>(
        path: path,
        methods: const {'DELETE'},
        schema: schema,
        handler: handler,
        controllers: controllers,
        routes: routes,
      );

  /// Absolute path for top level routes (`/users`), relative for nested ones
  /// (`users`). May contain `<name>` placeholders.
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
}

/// Serves the contents of a directory under the route path.
///
/// Every segment is decoded and validated to block traversal (`..`, `%2e%2e`,
/// `%2f`, `\`, null bytes) and dotfiles (unless `serveDotfiles` is `true`).
/// Both served files and listed directories are verified against the real root
/// directory path, preventing symlink escapes.
class HttpStaticRoute extends HttpRoute {
  factory HttpStaticRoute({
    required String path,
    required String directoryPath,
    Set<String> methods = const {'GET', 'HEAD'},
    List<HttpController>? controllers,
    String? defaultDocument,
    bool listDirectory = false,
    bool serveDotfiles = false,
    Set<String> allowedExtensions = const {},
    String? cacheControl,
  }) {
    final directory = Directory(directoryPath);
    final normalizedExtensions = {
      for (final extension in allowedExtensions)
        extension.toLowerCase().replaceFirst(_leadingDot, ''),
    };

    return HttpStaticRoute._(
      path: path,
      methods: methods,
      controllers: controllers,
      handler: (request, payload) => _serve(
        request,
        mountPath: payload.path,
        directory: directory,
        defaultDocument: defaultDocument,
        listDirectory: listDirectory,
        serveDotfiles: serveDotfiles,
        allowedExtensions: normalizedExtensions,
        cacheControl: cacheControl,
      ),
    );
  }

  const HttpStaticRoute._({
    required super.path,
    required super.methods,
    required super.handler,
    super.controllers,
  });

  static final _leadingDot = RegExp(r'^\.');

  static const _listingCsp = "default-src 'none'; style-src 'unsafe-inline'; "
      "base-uri 'none'; frame-ancestors 'none'";

  static Future<void> _serve(
    HttpRequest request, {
    required String mountPath,
    required Directory directory,
    required String? defaultDocument,
    required bool listDirectory,
    required bool serveDotfiles,
    required Set<String> allowedExtensions,
    required String? cacheControl,
  }) async {
    final rootPath = _resolveRealPath(directory);
    if (rootPath == null) {
      await request.response.internalServerError(
        message: 'Static directory does not exist',
      );
      return;
    }

    final segments = _relativeSegments(
      request.uri.path,
      mountPath,
      serveDotfiles: serveDotfiles,
    );

    if (segments == null) {
      await request.response.forbidden(message: 'Invalid path');
      return;
    }

    var relative = segments.join('/');
    var target =
        relative.isEmpty ? directory.path : '${directory.path}/$relative';

    var targetStat = FileStat.statSync(target);

    if (targetStat.type == FileSystemEntityType.directory) {
      final targetDir = Directory(target);

      if (!_isInsideRoot(targetDir, rootPath)) {
        await request.response.notFound(message: 'Not found');
        return;
      }

      if (defaultDocument != null) {
        relative =
            relative.isEmpty ? defaultDocument : '$relative/$defaultDocument';
        target = '${directory.path}/$relative';
        targetStat = FileStat.statSync(target);
      } else if (listDirectory) {
        await _listDirectory(
          request,
          targetDir,
          rootPath,
          mountPath,
          segments,
          showDotfiles: serveDotfiles,
        );
        return;
      } else {
        /// Answer as if nothing is there rather than confirming the directory.
        await request.response.notFound(message: 'Not found');
        return;
      }
    }

    if (allowedExtensions.isNotEmpty &&
        !allowedExtensions.contains(_HttpUtils.extensionOf(relative))) {
      await request.response.forbidden(message: 'File type not allowed');
      return;
    }

    final file = File(target);

    if (targetStat.type != FileSystemEntityType.file ||
        !_isInsideRoot(file, rootPath)) {
      await request.response.notFound(message: 'File not found');
      return;
    }

    await _sendFile(request, file, targetStat, cacheControl: cacheControl);
  }

  /// Splits the part of [requestPath] below [mountPath] into decoded segments.
  ///
  /// Returns `null` when a segment could escape the mount point or targets a
  /// dotfile while [serveDotfiles] is `false`.
  static List<String>? _relativeSegments(
    String requestPath,
    String mountPath, {
    required bool serveDotfiles,
  }) {
    var relative = _HttpUtils.normalizeRequestPath(requestPath);

    if (mountPath != '/' && relative.startsWith(mountPath)) {
      relative = relative.substring(mountPath.length);
    }

    final segments = <String>[];

    for (final raw in relative.split('/')) {
      if (raw.isEmpty) {
        continue;
      }

      final segment = _HttpUtils.decodeSegment(raw);

      if (segment == '.' ||
          segment == '..' ||
          segment.contains('/') ||
          segment.contains(r'\') ||
          segment.contains('\u0000') ||
          (!serveDotfiles && segment.startsWith('.'))) {
        return null;
      }

      segments.add(segment);
    }

    return segments;
  }

  static String? _resolveRealPath(Directory root) {
    try {
      return root.resolveSymbolicLinksSync();
    } on FileSystemException {
      return null;
    }
  }

  /// Whether [entity] really lives inside [rootPath] once symlinks are
  /// resolved.
  static bool _isInsideRoot(FileSystemEntity entity, String rootPath) {
    try {
      final entityPath = entity.resolveSymbolicLinksSync();

      return entityPath == rootPath ||
          entityPath.startsWith('$rootPath${Platform.pathSeparator}');
    } on FileSystemException {
      return false;
    }
  }

  static Future<void> _sendFile(
    HttpRequest request,
    File file,
    FileStat stat, {
    required String? cacheControl,
  }) async {
    final modified = stat.modified.toUtc();

    // `Last-Modified` only has second precision, so drop anything below it
    // before comparing or every conditional request would miss.
    final lastModified = modified.subtract(
      Duration(
        milliseconds: modified.millisecond,
        microseconds: modified.microsecond,
      ),
    );

    final ifModifiedSince = request.headers.ifModifiedSince;

    if (ifModifiedSince != null && !lastModified.isAfter(ifModifiedSince)) {
      request.response.statusCode = HttpStatus.notModified;
      await request.response.close();
      return;
    }

    request.response.headers
      ..contentType = _HttpUtils.contentTypeFor(file.path)
      ..contentLength = stat.size
      ..set(HttpHeaders.lastModifiedHeader, HttpDate.format(lastModified))
      ..set('X-Content-Type-Options', 'nosniff');

    if (cacheControl != null) {
      request.response.headers.set(
        HttpHeaders.cacheControlHeader,
        cacheControl,
      );
    }

    if (request.method == 'HEAD') {
      await request.response.close();
      return;
    }

    try {
      await file.openRead().pipe(request.response);
    } on IOException {
      // Headers are already on the wire (or client disconnected mid-transfer).
      request.response.close().ignore();
    }
  }

  static Future<void> _listDirectory(
    HttpRequest request,
    Directory directory,
    String rootPath,
    String mountPath,
    List<String> segments, {
    required bool showDotfiles,
  }) async {
    final prefix = [
      if (mountPath != '/') mountPath,
      ...segments.map(Uri.encodeComponent),
    ].join('/');

    final entities = await directory.list(followLinks: false).toList();
    entities.sort((a, b) {
      if ((a is Directory) != (b is Directory)) {
        return a is Directory ? -1 : 1;
      }

      return a.path.toLowerCase().compareTo(b.path.toLowerCase());
    });

    final items = <String>[];

    for (final entity in entities) {
      final name = _HttpUtils.basename(entity.path);

      if (name.isEmpty || (!showDotfiles && name.startsWith('.'))) {
        continue;
      }

      if (entity is Link && !_isInsideRoot(entity, rootPath)) {
        continue;
      }

      final isDirectory = entity is Directory;
      final label = isDirectory ? '$name/' : name;
      final href = '$prefix/${Uri.encodeComponent(name)}';

      items.add(
        '<li><a href="${_HttpUtils.escapeHtml(href)}">'
        '${_HttpUtils.escapeHtml(label)}</a></li>',
      );
    }

    final html = _getListDirectoryHtml(prefix.isEmpty ? '/' : prefix, items);
    final encoded = utf8.encode(html);

    request.response.statusCode = HttpStatus.ok;
    request.response.headers
      ..contentType = ContentType.html
      ..contentLength = encoded.length
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Content-Security-Policy', _listingCsp);

    if (request.method != 'HEAD') {
      request.response.add(encoded);
    }

    await request.response.close();
  }

  static String _getListDirectoryHtml(String title, List<String> items) {
    final body =
        items.isEmpty ? '<p>Empty directory</p>' : '<ul>${items.join()}</ul>';

    final buffer = StringBuffer()
      ..write('<!DOCTYPE html><html lang="en"><head><meta charset="UTF-8">')
      ..write('<meta name="viewport" content="width=device-width,')
      ..write(' initial-scale=1.0"><title>Directory Listing</title>')
      ..write(_listDirectoryStyle)
      ..write('</head><body><h1>')
      ..write(_HttpUtils.escapeHtml(title))
      ..write('</h1>')
      ..write(body)
      ..write('</body></html>');

    return buffer.toString();
  }

  static const _listDirectoryStyle =
      '<style>body{font-family:Arial,sans-serif;margin:40px;background:#f5f5f5}ul{list-style:none;padding:0}li{margin:5px 0}li a{text-decoration:none;color:#0066cc;padding:8px 12px;background:white;border-radius:4px;display:inline-block;box-shadow:0 1px 3px rgba(0,0,0,0.1)}li a:hover{background:#f0f0f0}</style>';
}
