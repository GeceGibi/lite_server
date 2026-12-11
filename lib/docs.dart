import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:lite_server/lite_server.dart';

/// Generates an OpenAPI 3.1 document from a [LiteServer]'s registered routes
/// and their optional [HttpSchema] definitions.
abstract final class OpenApiGenerator {
  static final _paramPattern = RegExp('<([^>]+)>');

  static Map<String, Object?> build(
    LiteServer server, {
    String title = 'API',
    String version = '1.0.0',
    String? description,
    List<String> servers = const [],
    bool includeStatic = false,
  }) {
    final paths = <String, Map<String, Object?>>{};

    for (final info in server.routesInfo) {
      if (info.isStatic && !includeStatic) {
        continue;
      }

      final schema = info.schema;
      if (schema != null && schema.meta.hidden) {
        continue;
      }

      final docMethods = [
        for (final method in info.methods)
          if (method.toLowerCase() != 'head' &&
              method.toLowerCase() != 'options')
            method.toLowerCase(),
      ];

      if (docMethods.isEmpty) {
        continue;
      }

      final openApiPath = info.path.replaceAllMapped(
        _paramPattern,
        (match) => '{${match.group(1)}}',
      );
      final pathEntry = paths.putIfAbsent(openApiPath, () => {});
      final operation = _buildOperation(info, schema);

      for (final lower in docMethods) {
        pathEntry[lower] = operation;
      }
    }

    final doc = <String, Object?>{
      'openapi': '3.1.0',
      'info': {
        'title': title,
        'version': version,
        if (description != null) 'description': description,
      },
      if (servers.isNotEmpty)
        'servers': [
          for (final url in servers) {'url': url},
        ],
      'paths': paths,
    };

    return doc;
  }

  static Map<String, Object?> _buildOperation(
    HttpRouteInfo info,
    HttpSchema? schema,
  ) {
    final pathFields = <String, HttpField<Object?>>{
      if (schema != null)
        for (final field in schema.fields)
          if (field.source == FieldSource.path) field.name: field,
    };

    final parameters = <Map<String, Object?>>[
      for (final param in info.pathParameters)
        {
          'name': param,
          'in': 'path',
          'required': true,
          'schema':
              pathFields[param]?.toJsonSchema() ?? const {'type': 'string'},
          if (pathFields[param]?.description != null)
            'description': pathFields[param]!.description,
        },
    ];

    final bodyProperties = <String, Object?>{};
    final requiredBody = <String>[];

    if (schema != null) {
      for (final field in schema.fields) {
        switch (field.source) {
          case FieldSource.path:
            break;

          case FieldSource.query:
            parameters.add({
              'name': field.name,
              'in': 'query',
              'required': field.required && field.defaultValue == null,
              'schema': field.toJsonSchema(),
              if (field.description != null) 'description': field.description,
            });

          case FieldSource.header:
            parameters.add({
              'name': field.name,
              'in': 'header',
              'required': field.required && field.defaultValue == null,
              'schema': field.toJsonSchema(),
              if (field.description != null) 'description': field.description,
            });

          case FieldSource.body:
            bodyProperties[field.name] = field.toJsonSchema();
            if (field.required && field.defaultValue == null) {
              requiredBody.add(field.name);
            }
        }
      }
    }

    final meta = schema?.meta;
    final operation = <String, Object?>{
      if (meta?.summary != null) 'summary': meta!.summary,
      if (meta?.description != null) 'description': meta!.description,
      if (meta != null && meta.tags.isNotEmpty) 'tags': meta.tags,
      if (parameters.isNotEmpty) 'parameters': parameters,
      if (bodyProperties.isNotEmpty)
        'requestBody': {
          'required': requiredBody.isNotEmpty,
          'content': {
            'application/json': {
              'schema': {
                'type': 'object',
                'properties': bodyProperties,
                if (requiredBody.isNotEmpty) 'required': requiredBody,
                'additionalProperties': schema!.allowUnknownBodyFields,
              },
            },
          },
        },
      'responses': {
        '200': {'description': 'OK'},
        if (schema != null) '400': {'description': 'Validation error'},
      },
    };

    return operation;
  }
}

/// Opt-in [HttpController] serving an auto-generated OpenAPI 3.1 JSON spec and
/// a Scalar API Reference UI by scanning [LiteServer.routesInfo].
///
/// Mount only in development or behind an authentication controller in
/// production.
class DocsController extends HttpController {
  DocsController(
    this.server, {
    String path = '/docs',
    this.title = 'API Reference',
    this.version = '1.0.0',
    this.description,
    this.servers = const [],
    this.includeStatic = false,
    this.cdnUrl = 'https://cdn.jsdelivr.net/npm/@scalar/api-reference',
  }) : path = _normalizeBase(path);

  final LiteServer server;
  final String path;
  final String title;
  final String version;
  final String? description;
  final List<String> servers;
  final bool includeStatic;
  final String cdnUrl;

  static const _htmlEscape = HtmlEscape(HtmlEscapeMode.attribute);
  static final _slashes = RegExp('/+');

  Uint8List? _cachedSpec;
  Uint8List? _cachedHtml;

  String get specPath => '$path/openapi.json';

  static String _normalizeBase(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed == '/') {
      return '/docs';
    }
    final collapsed = (trimmed.startsWith('/') ? trimmed : '/$trimmed')
        .replaceAll(_slashes, '/');
    if (collapsed == '/') {
      return '/docs';
    }
    return collapsed.endsWith('/')
        ? collapsed.substring(0, collapsed.length - 1)
        : collapsed;
  }

  /// Clears cached spec/HTML if routes were rebuilt at runtime.
  void invalidateCache() {
    _cachedSpec = null;
    _cachedHtml = null;
  }

  @override
  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request) {
    if (request.method != 'GET' && request.method != 'HEAD') {
      return const HttpControllerBehavior.next();
    }

    final reqPath = _normalizeRequestPath(request.uri.path);

    if (reqPath == specPath) {
      return _serveSpec(request);
    }

    if (reqPath == path) {
      return _serveHtml(request);
    }

    return const HttpControllerBehavior.next();
  }

  static String _normalizeRequestPath(String value) {
    final collapsed =
        (value.startsWith('/') ? value : '/$value').replaceAll(_slashes, '/');
    if (collapsed.length > 1 && collapsed.endsWith('/')) {
      return collapsed.substring(0, collapsed.length - 1);
    }
    return collapsed;
  }

  Future<HttpControllerBehavior> _serveSpec(HttpRequest request) {
    final bytes = _cachedSpec ??= Uint8List.fromList(
      utf8.encode(
        jsonEncode(
          OpenApiGenerator.build(
            server,
            title: title,
            version: version,
            description: description,
            servers: servers,
            includeStatic: includeStatic,
          ),
        ),
      ),
    );
    return _sendBytes(request, bytes, ContentType.json);
  }

  Future<HttpControllerBehavior> _serveHtml(HttpRequest request) {
    final bytes = _cachedHtml ??= Uint8List.fromList(utf8.encode(_buildHtml()));
    final cdnOrigin = Uri.tryParse(cdnUrl)?.origin ?? '';
    final csp = "default-src 'self'; "
        "script-src 'self' $cdnOrigin 'unsafe-inline'; "
        "style-src 'self' $cdnOrigin 'unsafe-inline'; "
        "connect-src 'self'; "
        "img-src 'self' data: https:; "
        "font-src 'self' $cdnOrigin data:; "
        "frame-ancestors 'none'";
    return _sendBytes(request, bytes, ContentType.html, csp: csp);
  }

  static Future<HttpControllerBehavior> _sendBytes(
    HttpRequest request,
    Uint8List bytes,
    ContentType contentType, {
    String? csp,
  }) async {
    request.response.statusCode = HttpStatus.ok;
    request.response.headers
      ..contentType = contentType
      ..contentLength = bytes.length
      ..set('X-Content-Type-Options', 'nosniff');

    if (csp != null) {
      request.response.headers.set('Content-Security-Policy', csp);
    }

    if (request.method != 'HEAD') {
      request.response.add(bytes);
    }

    await request.response.close();
    return const HttpControllerBehavior.revoke();
  }

  String _buildHtml() {
    final escapedTitle = _htmlEscape.convert(title);
    final escapedSpec = _htmlEscape.convert(specPath);
    final escapedCdn = _htmlEscape.convert(cdnUrl);

    return '<!doctype html>\n'
        '<html lang="en">\n'
        '<head>\n'
        '<meta charset="utf-8">\n'
        '<meta name="viewport" content="width=device-width, initial-scale=1">\n'
        '<title>$escapedTitle</title>\n'
        '</head>\n'
        '<body>\n'
        '<script id="api-reference" data-url="$escapedSpec"></script>\n'
        '<script src="$escapedCdn"></script>\n'
        '</body>\n'
        '</html>';
  }
}
