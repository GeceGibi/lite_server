import 'dart:convert';
import 'dart:io';

import 'package:lite_server/lite_server.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  group('route table', () {
    test('flattens nested routes into absolute paths', () {
      final server = LiteServer(
        routes: [
          const HttpRoute.get(
            path: '/',
            handler: _noop,
            routes: [
              HttpRoute.get(
                path: 'api',
                routes: [
                  HttpRoute.get(path: 'users', handler: _noop),
                ],
              ),
            ],
          ),
          const HttpRoute.get(path: '/user/<id>/posts', handler: _noop),
        ],
      );

      expect(
        server.routeMap.keys,
        containsAll(['/', '/api/users', '/user/<id>/posts']),
      );
    });

    test('keeps routes that share a path but not a method', () {
      final server = LiteServer(
        routes: [
          const HttpRoute.get(path: '/user/<id>', handler: _noop),
          const HttpRoute.post(path: '/user/<id>', handler: _noop),
        ],
      );

      expect(server.routeMap['/user/<id>'], hasLength(2));
    });

    test('rejects two routes claiming the same path and method', () {
      expect(
        () => LiteServer(
          routes: [
            const HttpRoute.get(path: '/user', handler: _noop),
            const HttpRoute.all(path: '/user', handler: _noop),
          ],
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects duplicate dynamic routes with different parameter names', () {
      expect(
        () => LiteServer(
          routes: [
            const HttpRoute.get(path: '/user/<id>', handler: _noop),
            const HttpRoute.get(path: '/user/<name>', handler: _noop),
          ],
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('groups nested routes with HttpRoute.group', () {
      final server = LiteServer(
        routes: [
          const HttpRoute.group(
            path: '/v1',
            routes: [
              HttpRoute.get(path: 'items', handler: _noop),
              HttpRoute.post(path: 'items', handler: _noop),
            ],
          ),
        ],
      );

      expect(server.registeredPaths, ['/v1/items']);
      expect(server.routeMap['/v1/items'], hasLength(2));
    });

    test('supports index routes (path: "") inside HttpRoute.group', () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.group(
              path: '/users/<id>',
              routes: [
                HttpRoute.get(
                  path: '',
                  handler: (req, payload) => req.response.json({
                    'op': 'get',
                    'id': payload.parameter('id'),
                  }),
                ),
                HttpRoute.delete(
                  path: '',
                  handler: (req, payload) => req.response.json({
                    'op': 'delete',
                    'id': payload.parameter('id'),
                  }),
                ),
                HttpRoute.get(
                  path: 'detail',
                  handler: (req, payload) => req.response.json({
                    'op': 'detail',
                    'id': payload.parameter('id'),
                  }),
                ),
              ],
            ),
          ],
        ),
      );
      addTearDown(server.close);

      expect((await server.get('/users/9')).json, {'op': 'get', 'id': '9'});
      expect(
        (await server.send('DELETE', '/users/9')).json,
        {'op': 'delete', 'id': '9'},
      );
      expect(
        (await server.get('/users/9/detail')).json,
        {'op': 'detail', 'id': '9'},
      );
    });

    test('builds nested fluent routes and typed handlers with HttpRoute.at',
        () async {
      const tagParent = _TagController('parent', 'yes');
      const tagChild = _TagController('child', 'yes');

      final app = LiteServer(
        routes: [
          HttpRoute.at('/')
            ..get((req, _) => req.response.json({'root': true}))
            ..get(
              (req, _) => req.response.json({'health': true}),
              path: 'health',
            ),
          HttpRoute.at('/services', controllers: [tagParent])
            ..get(
              (req, payload) => req.response.json({
                'op': 'list',
                'parent': payload.extra<String>('parent'),
              }),
            )
            ..typedPost(
              _CreateItemSchema.new,
              (req, _, input) => req.response.json({
                'op': 'create',
                'name': input.name.value,
              }),
            )
            ..group(
              '<id>',
              controllers: [tagChild],
              (r) => r
                ..typedGet(
                  _ItemIdSchema.new,
                  (req, payload, input) => req.response.json({
                    'op': 'get',
                    'id': input.id.value,
                    'parent': payload.extra<String>('parent'),
                    'child': payload.extra<String>('child'),
                  }),
                )
                ..typed(
                  const {'PUT', 'PATCH'},
                  _ItemIdSchema.new,
                  (req, _, input) => req.response.json({
                    'op': req.method,
                    'id': input.id.value,
                  }),
                )
                ..typedDelete(
                  _ItemIdSchema.new,
                  (req, _, input) => req.response.json({
                    'op': 'delete',
                    'id': input.id.value,
                  }),
                )
                ..post(
                  (req, payload) => req.response.json({
                    'op': 'start',
                    'id': payload.parameter('id'),
                  }),
                  path: 'start',
                ),
            )
            ..add(
              HttpRoute.get(
                path: 'extra',
                handler: (req, _) => req.response.json({'extra': true}),
              ),
            )
            ..addAll([
              HttpRoute.get(
                path: 'more',
                handler: (req, _) => req.response.json({'more': true}),
              ),
            ]),
        ],
      );

      expect(
        app.registeredPaths,
        containsAll([
          '/',
          '/health',
          '/services',
          '/services/<id>',
          '/services/<id>/start',
          '/services/extra',
          '/services/more',
        ]),
      );
      expect(
        app.routesInfo.any(
          (info) =>
              info.path == '/services/<id>' &&
              info.methods.contains('PUT') &&
              info.methods.contains('PATCH') &&
              info.schema is _ItemIdSchema,
        ),
        isTrue,
      );

      final server = await TestServer.start(app);
      addTearDown(server.close);

      expect((await server.get('/')).json, {'root': true});
      expect((await server.get('/health')).json, {'health': true});
      expect(
        (await server.get('/services')).json,
        {'op': 'list', 'parent': 'yes'},
      );
      expect(
        (await server.send(
          'POST',
          '/services',
          body: jsonEncode({'name': 'worker'}),
          headers: {'content-type': 'application/json'},
        ))
            .json,
        {'op': 'create', 'name': 'worker'},
      );
      expect(
        (await server.get('/services/42')).json,
        {'op': 'get', 'id': 42, 'parent': 'yes', 'child': 'yes'},
      );
      expect(
        (await server.send('PUT', '/services/42')).json,
        {'op': 'PUT', 'id': 42},
      );
      expect(
        (await server.send('PATCH', '/services/42')).json,
        {'op': 'PATCH', 'id': 42},
      );
      expect(
        (await server.send('DELETE', '/services/42')).json,
        {'op': 'delete', 'id': 42},
      );
      expect(
        (await server.send('POST', '/services/42/start')).json,
        {'op': 'start', 'id': '42'},
      );
      expect((await server.get('/services/extra')).json, {'extra': true});
      expect((await server.get('/services/more')).json, {'more': true});
      expect(
        (await server.get('/services/not-an-int')).statusCode,
        HttpStatus.badRequest,
      );
    });

    test('plugs HttpRoute.at directly inside HttpRoute.group', () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.group(
              path: '/api',
              routes: [
                HttpRoute.at('items/<id>')
                  ..typedGet(
                    _ItemIdSchema.new,
                    (req, _, input) =>
                        req.response.json({'id': input.id.value}),
                  )
                  ..typedDelete(
                    _ItemIdSchema.new,
                    (req, _, input) =>
                        req.response.json({'deleted': input.id.value}),
                  ),
              ],
            ),
          ],
        ),
      );
      addTearDown(server.close);

      expect((await server.get('/api/items/7')).json, {'id': 7});
      expect(
        (await server.send('DELETE', '/api/items/7')).json,
        {'deleted': 7},
      );
    });

    test('validates HttpRoute.at paths, duplicates, and schemas at startup',
        () {
      expect(
        () => LiteServer(routes: [HttpRoute.at('missing-slash')..get(_noop)]),
        throwsArgumentError,
      );
      expect(
        () => LiteServer(
          routes: [HttpRoute.at('/ok')..get(_noop, path: '/leading-slash')],
        ),
        throwsArgumentError,
      );
      expect(
        () => LiteServer(
          routes: [
            HttpRoute.at('/dup')
              ..get(_noop)
              ..get(_noop),
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => LiteServer(
          routes: [
            HttpRoute.at('/wrong/<uid>')
              ..typedGet(_ItemIdSchema.new, (req, _, input) {}),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('rejects a duplicated path parameter name', () {
      expect(
        () => LiteServer(
          routes: [const HttpRoute.get(path: '/<id>/<id>', handler: _noop)],
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects a nested path that starts with a slash', () {
      expect(
        () => LiteServer(
          routes: [
            const HttpRoute.get(
              path: '/a',
              routes: [HttpRoute.get(path: '/b', handler: _noop)],
            ),
          ],
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects invalid per-route maxRequestSize and negative requestTimeout',
        () {
      expect(
        () => LiteServer(
          routes: [
            const HttpRoute.post(
              path: '/bad-size',
              maxRequestSize: 0,
              handler: _noop,
            ),
          ],
        ),
        throwsRangeError,
      );

      expect(
        () => LiteServer(
          routes: [
            const HttpRoute.get(
              path: '/bad-timeout',
              requestTimeout: Duration(seconds: -1),
              handler: _noop,
            ),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('rejects a top level path without a leading slash', () {
      expect(
        () => LiteServer(
          routes: [const HttpRoute.get(path: 'a', handler: _noop)],
        ),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('matching', () {
    late TestServer server;

    setUpAll(() async {
      server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/user/<id>',
              handler: (request, payload) => request.response
                  .json({'method': 'GET', ...payload.pathParameters}),
            ),
            HttpRoute.post(
              path: '/user/<id>',
              handler: (request, payload) => request.response
                  .json({'method': 'POST', ...payload.pathParameters}),
            ),
            HttpRoute.get(
              path: '/user/settings',
              handler: (request, payload) =>
                  request.response.json({'exact': true}),
            ),
            HttpRoute.get(
              path: '/report.json',
              handler: (request, payload) =>
                  request.response.json({'literal': true}),
            ),
            HttpRoute.get(
              path: '/files/<a>/<b>',
              handler: (request, payload) =>
                  request.response.json(payload.pathParameters),
            ),
            HttpRoute.get(
              path: '/pair/<a>-<b>-<c>',
              handler: (request, payload) =>
                  request.response.json(payload.pathParameters),
            ),
            HttpRoute.put(
              path: '/things/<id>',
              handler: (request, payload) =>
                  request.response.json({'put': true}),
            ),
            HttpRoute(
              path: '/lowercase',
              methods: const {'get'},
              handler: (request, payload) =>
                  request.response.json({'ok': true}),
            ),
          ],
        ),
      );
    });

    tearDownAll(() => server.close());

    test('dispatches on the method, not only the path', () async {
      expect((await server.get('/user/7')).json, {'method': 'GET', 'id': '7'});
      expect(
        (await server.send('POST', '/user/7')).json,
        {'method': 'POST', 'id': '7'},
      );
    });

    test('prefers a literal path over a matching parameter path', () async {
      expect((await server.get('/user/settings')).json, {'exact': true});
    });

    test('decodes percent encoded parameter values', () async {
      expect(
        (await server.get('/user/John%20Doe')).json,
        {'method': 'GET', 'id': 'John Doe'},
      );
    });

    test('captures every parameter of a multi parameter path', () async {
      expect((await server.get('/files/x/y')).json, {'a': 'x', 'b': 'y'});
      expect(
        (await server.get('/pair/one-two-three')).json,
        {'a': 'one', 'b': 'two', 'c': 'three'},
      );
    });

    test('does not let a parameter span path segments', () async {
      expect((await server.get('/user/a/b')).statusCode, HttpStatus.notFound);
    });

    test('treats dots in a literal path as literal characters', () async {
      expect((await server.get('/report.json')).json, {'literal': true});
      expect(
        (await server.get('/reportxjson')).statusCode,
        HttpStatus.notFound,
      );
    });

    test('ignores a trailing slash', () async {
      expect((await server.get('/user/settings/')).json, {'exact': true});
    });

    test('matches methods case insensitively', () async {
      expect((await server.get('/lowercase')).json, {'ok': true});
    });

    test('answers 405 with an Allow header when only the method is wrong',
        () async {
      final response = await server.send('DELETE', '/user/7');

      expect(response.statusCode, HttpStatus.methodNotAllowed);
      expect(
        response.header('allow'),
        allOf(contains('GET'), contains('HEAD'), contains('POST')),
      );
    });

    test('automatically serves HEAD requests using matching GET routes',
        () async {
      final literal = await server.send('HEAD', '/user/settings');
      expect(literal.statusCode, HttpStatus.ok);
      expect(literal.bytes, isEmpty);

      final dynamicRes = await server.send('HEAD', '/user/42');
      expect(dynamicRes.statusCode, HttpStatus.ok);
      expect(dynamicRes.bytes, isEmpty);
    });

    test('answers 404 when nothing matches the path', () async {
      expect((await server.get('/nope')).statusCode, HttpStatus.notFound);
    });
  });
}

void _noop(HttpRequest request, HttpRoutePayload payload) {}

class _ItemIdSchema extends HttpSchema {
  final HttpField<int> id = HttpField.integer('id', source: FieldSource.path);

  @override
  List<HttpField<Object?>> get fields => [id];
}

class _CreateItemSchema extends HttpSchema {
  final HttpField<String> name = HttpField.string('name', nonBlank: true);

  @override
  List<HttpField<Object?>> get fields => [name];
}

class _TagController extends HttpController {
  const _TagController(this.key, this.value);

  final String key;
  final String value;

  @override
  HttpControllerBehavior onRequest(HttpRequest request) =>
      HttpControllerBehavior.next(extra: {key: value});
}
