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

    test('supports index routes (path: empty) inside HttpRoute.group',
        () async {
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
