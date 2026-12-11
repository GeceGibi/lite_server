part of 'lite_server.dart';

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
      throw const HttpError(
        HttpStatus.internalServerError,
        'Static directory does not exist',
        code: 'STATIC_DIR_MISSING',
      );
    }

    final segments = _relativeSegments(
      request.uri.path,
      mountPath,
      serveDotfiles: serveDotfiles,
    );

    if (segments == null) {
      throw const HttpError.forbidden('Invalid path');
    }

    var relative = segments.join('/');
    var target =
        relative.isEmpty ? directory.path : '${directory.path}/$relative';

    var targetStat = FileStat.statSync(target);

    if (targetStat.type == FileSystemEntityType.directory) {
      final targetDir = Directory(target);

      if (!_isInsideRoot(targetDir, rootPath)) {
        throw const HttpError.notFound();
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
        throw const HttpError.notFound();
      }
    }

    if (allowedExtensions.isNotEmpty &&
        !allowedExtensions.contains(_HttpUtils.extensionOf(relative))) {
      throw const HttpError.forbidden('File type not allowed');
    }

    final file = File(target);

    if (targetStat.type != FileSystemEntityType.file ||
        !_isInsideRoot(file, rootPath)) {
      throw const HttpError.notFound('File not found');
    }

    await _sendFile(request, file, targetStat, cacheControl: cacheControl);
  }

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
    final lastModified = modified.subtract(
      Duration(
        milliseconds: modified.millisecond,
        microseconds: modified.microsecond,
      ),
    );

    final etag = 'W/"${stat.size}-${lastModified.millisecondsSinceEpoch}"';
    final ifNoneMatchValues = request.headers[HttpHeaders.ifNoneMatchHeader];

    if (ifNoneMatchValues != null && ifNoneMatchValues.isNotEmpty) {
      final matches = ifNoneMatchValues.any(
        (header) => header.split(',').any((tag) {
          final trimmed = tag.trim();
          return trimmed == '*' || trimmed == etag;
        }),
      );
      if (matches) {
        await _sendNotModified(request, etag, cacheControl);
        return;
      }
    } else {
      // RFC 9110 §13.1.3: evaluate If-Modified-Since only when If-None-Match
      // is absent.
      final ifModifiedSince = request.headers.ifModifiedSince;
      if (ifModifiedSince != null && !lastModified.isAfter(ifModifiedSince)) {
        await _sendNotModified(request, etag, cacheControl);
        return;
      }
    }

    request.response.headers
      ..contentType = _HttpUtils.contentTypeFor(file.path)
      ..contentLength = stat.size
      ..set(HttpHeaders.etagHeader, etag)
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
      request.response.close().ignore();
    }
  }

  static Future<void> _sendNotModified(
    HttpRequest request,
    String etag,
    String? cacheControl,
  ) async {
    request.response.headers.set(HttpHeaders.etagHeader, etag);
    if (cacheControl != null) {
      request.response.headers.set(
        HttpHeaders.cacheControlHeader,
        cacheControl,
      );
    }
    request.response.statusCode = HttpStatus.notModified;
    await request.response.close();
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
