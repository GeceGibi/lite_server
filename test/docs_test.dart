import 'dart:io';

import 'package:lite_server/docs.dart';
import 'package:lite_server/lite_server.dart';
import 'package:test/test.dart';

import 'helpers.dart';

class _UserSchema extends HttpSchema {
  final HttpField<int> id = HttpField.integer(
    'id',
    source: FieldSource.path,
    min: 1,
  );
  final HttpField<bool> verbose = HttpField.boolean(
    'verbose',
    source: FieldSource.query,
    required: false,
  );
  final HttpField<String> email = HttpField.string('email', maxLength: 100);
  final HttpField<int> age = HttpField.integer('age', min: 18);

  @override
  HttpSchemaMeta get meta => const HttpSchemaMeta(
        summary: 'Update user',
        tags: ['users'],
      );

  @override
  List<HttpField<Object?>> get fields => [id, verbose, email, age];
}

class _HiddenSchema extends HttpSchema {
  @override
  HttpSchemaMeta get meta => const HttpSchemaMeta(hidden: true);

  @override
  List<HttpField<Object?>> get fields => const [];
}

void main() {
  group('OpenApiGenerator & DocsController', () {
    test('builds OpenAPI 3.1 spec from routesInfo and schemas', () {
      final app = LiteServer(
        routes: [
          HttpRoute.get(
            path: '/health',
            handler: (req, _) => req.response.ok(),
          ),
          HttpRoute.post(
            path: '/users/<id>',
            schema: _UserSchema.new,
            handler: (req, _) => req.response.ok(),
          ),
          HttpRoute.get(
            path: '/internal',
            schema: _HiddenSchema.new,
            handler: (req, _) => req.response.ok(),
          ),
          HttpStaticRoute(
            path: '/static',
            directoryPath: Directory.systemTemp.path,
          ),
        ],
      );

      final spec = OpenApiGenerator.build(
        app,
        title: 'Test API',
        version: '2.0.0',
      );

      expect(spec['openapi'], '3.1.0');
      expect((spec['info']! as Map)['title'], 'Test API');

      final paths = spec['paths']! as Map<String, Object?>;
      expect(paths.containsKey('/health'), isTrue);
      expect(paths.containsKey('/users/{id}'), isTrue);
      expect(paths.containsKey('/internal'), isFalse);
      expect(paths.containsKey('/static'), isFalse);

      final postUser =
          (paths['/users/{id}']! as Map)['post']! as Map<String, Object?>;
      expect(postUser['summary'], 'Update user');
      expect(postUser['tags'], ['users']);

      final params =
          (postUser['parameters']! as List).cast<Map<Object?, Object?>>();
      final idParam = params.singleWhere((p) => p['name'] == 'id');
      expect(idParam['in'], 'path');
      expect(idParam['schema'], {'type': 'integer', 'minimum': 1});
      expect(params, anyElement(containsPair('name', 'verbose')));

      final bodySchema = (((postUser['requestBody']! as Map)['content']!
              as Map)['application/json']! as Map)['schema']!
          as Map<String, Object?>;
      expect(bodySchema['required'], ['email', 'age']);
      expect(bodySchema['additionalProperties'], isFalse);
    });

    test('DocsController serves Scalar UI and OpenAPI JSON', () async {
      final app = LiteServer(
        routes: [
          HttpRoute.get(
            path: '/ping',
            handler: (req, _) => req.response.text('pong'),
          ),
          HttpRoute.post(
            path: '/users/<id>',
            schema: _UserSchema.new,
            handler: (req, _) => req.response.ok(),
          ),
        ],
      );

      final server = await TestServer.start(
        app,
        controllers: [
          DocsController(app, title: 'Demo API'),
        ],
      );
      addTearDown(server.close);

      final html = await server.get('/docs');
      expect(html.statusCode, HttpStatus.ok);
      expect(html.header('content-type'), contains('text/html'));
      expect(html.body, contains('/docs/openapi.json'));
      expect(html.body, contains('@scalar/api-reference'));

      final spec = await server.get('/docs/openapi.json');
      expect(spec.statusCode, HttpStatus.ok);
      expect(spec.header('content-type'), contains('application/json'));
      final paths = (spec.json! as Map)['paths']! as Map;
      expect(paths.containsKey('/users/{id}'), isTrue);
      expect(paths.containsKey('/ping'), isTrue);

      final ping = await server.get('/ping');
      expect(ping.statusCode, HttpStatus.ok);
      expect(ping.body, 'pong');
    });
  });
}
