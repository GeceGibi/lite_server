import 'dart:async';
import 'dart:io';

import 'package:lite_server/lite_server.dart';
import 'package:test/test.dart';

import 'helpers.dart';

class _RecordingController extends HttpController {
  _RecordingController(this.name, this.log, {this.revoke = false});

  final String name;
  final List<String> log;
  final bool revoke;

  @override
  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request) async {
    log.add(name);

    if (revoke) {
      await request.response.status(HttpStatus.paymentRequired);
      return const HttpControllerBehavior.revoke();
    }

    return HttpControllerBehavior.next(extra: {name: true});
  }

  @override
  void onError(HttpRequest request, Object? error, StackTrace stackTrace) {
    log.add('$name:error');
  }
}

class _TinyBodySchema extends HttpSchema {
  final HttpField<String> note = HttpField.string('note');

  @override
  int get maxBodyBytes => 32;

  @override
  List<HttpField<Object?>> get fields => [note];
}

void main() {
  group('request size limit', () {
    test('rejects a declared Content-Length over the limit', () async {
      final server = await TestServer.start(
        LiteServer(
          maxRequestSize: 16,
          routes: [
            HttpRoute.post(
              path: '/echo',
              handler: (request, payload) async {
                final body = await request.readBodyAsString();
                await request.response.ok(body: body);
              },
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final response = await server.send('POST', '/echo', body: 'x' * 5000);

      expect(response.statusCode, HttpStatus.requestEntityTooLarge);
    });

    test('rejects a chunked body over the limit', () async {
      final server = await TestServer.start(
        LiteServer(
          maxRequestSize: 16,
          routes: [
            HttpRoute.post(
              path: '/echo',
              handler: (request, payload) async {
                final body = await request.readBodyAsString();
                await request.response.ok(body: body);
              },
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final response = await server.send(
        'POST',
        '/echo',
        body: 'x' * 5000,
        chunked: true,
      );

      expect(response.statusCode, HttpStatus.requestEntityTooLarge);
    });

    test('accepts a body inside the limit', () async {
      final server = await TestServer.start(
        LiteServer(
          maxRequestSize: 64,
          routes: [
            HttpRoute.post(
              path: '/echo',
              handler: (request, payload) async {
                final body = await request.readBodyAsString();
                await request.response.ok(body: body);
              },
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final response = await server.send('POST', '/echo', body: 'hello');

      expect(response.statusCode, HttpStatus.ok);
      expect(response.body, 'hello');
    });

    test('errorHandler formats every framework and thrown HttpError uniformly',
        () async {
      final server = await TestServer.start(
        LiteServer(
          maxRequestSize: 128,
          maxUriLength: 40,
          errorHandler: (request, error) => request.response.json(
            {
              'ok': false,
              'status': error.statusCode,
              'code': error.code,
              'message': error.message,
              if (error.details.isNotEmpty) 'details': error.details,
              if (error is HttpRequestTooLargeException) 'limit': error.limit,
            },
            code: error.statusCode,
          ),
          routes: [
            HttpRoute.post(
              path: '/echo',
              handler: (request, payload) async {
                await request.readBodyAsJson<Map<String, Object?>>();
                await request.response.ok();
              },
            ),
            HttpRoute.post(
              path: '/tiny',
              schema: _TinyBodySchema.new,
              handler: (request, payload) => request.response.ok(),
            ),
            HttpRoute.get(
              path: '/conflict',
              handler: (request, payload) =>
                  throw const HttpError.conflict('Email already registered'),
            ),
            HttpRoute.get(
              path: '/crash',
              handler: (request, payload) => throw StateError('db password'),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      // 404 Not Found
      final res404 = await server.get('/missing');
      expect(res404.statusCode, HttpStatus.notFound);
      expect(res404.json, {
        'ok': false,
        'status': 404,
        'code': 'NOT_FOUND',
        'message': 'Not found',
      });

      // 405 Method Not Allowed (preserves Allow header)
      final res405 = await server.get('/echo');
      expect(res405.statusCode, HttpStatus.methodNotAllowed);
      expect(res405.header('allow'), contains('POST'));
      expect(res405.json, {
        'ok': false,
        'status': 405,
        'code': 'METHOD_NOT_ALLOWED',
        'message': 'Method not allowed',
      });

      // 400 Bad JSON
      final res400 = await server.send('POST', '/echo', body: '{bad');
      expect(res400.statusCode, HttpStatus.badRequest);
      expect(res400.json, {
        'ok': false,
        'status': 400,
        'code': 'BAD_REQUEST',
        'message': 'Invalid JSON body',
      });

      // 400 Schema validation
      final resVal = await server.send(
        'POST',
        '/tiny',
        headers: {'content-type': 'application/json'},
        body: '{}',
      );
      expect(resVal.statusCode, HttpStatus.badRequest);
      expect((resVal.json! as Map)['code'], 'VALIDATION_ERROR');
      expect((resVal.json! as Map)['details'], isNotEmpty);

      // 413 Global Content-Length
      final res413Global = await server.send('POST', '/echo', body: 'x' * 300);
      expect(res413Global.statusCode, HttpStatus.requestEntityTooLarge);
      expect(res413Global.json, {
        'ok': false,
        'status': 413,
        'code': 'PAYLOAD_TOO_LARGE',
        'message': 'Request too large',
        'limit': 128,
      });

      // 413 Schema maxBodyBytes
      final res413Schema = await server.send(
        'POST',
        '/tiny',
        headers: {'content-type': 'application/json'},
        body: '{"note":"${'a' * 60}"}',
      );
      expect(res413Schema.statusCode, HttpStatus.requestEntityTooLarge);
      expect(res413Schema.json, {
        'ok': false,
        'status': 413,
        'code': 'PAYLOAD_TOO_LARGE',
        'message': 'Request too large',
        'limit': 32,
      });

      // 414 URI Too Long
      final res414 = await server.get('/${'a' * 60}');
      expect(res414.statusCode, HttpStatus.requestUriTooLong);
      expect((res414.json! as Map)['code'], 'URI_TOO_LONG');

      // Handler-thrown HttpError.conflict (409)
      final res409 = await server.get('/conflict');
      expect(res409.statusCode, HttpStatus.conflict);
      expect(res409.json, {
        'ok': false,
        'status': 409,
        'code': 'CONFLICT',
        'message': 'Email already registered',
      });

      // 500 Internal Server Error (never leaks internal exception message)
      final res500 = await server.get('/crash');
      expect(res500.statusCode, HttpStatus.internalServerError);
      expect(res500.json, {
        'ok': false,
        'status': 500,
        'code': 'INTERNAL_ERROR',
        'message': 'Internal server error',
      });
    });

    test(
        '500 HttpError carries stackTrace and CORS/CSRF errors use errorHandler',
        () async {
      StackTrace? capturedStack;

      final server = await TestServer.start(
        LiteServer(
          maxRequestSize: 16,
          errorHandler: (req, err) {
            if (err.statusCode == HttpStatus.internalServerError) {
              capturedStack = err.stackTrace;
            }
            return req.response.json(
              {'code': err.code, 'status': err.statusCode},
              code: err.statusCode,
            );
          },
          routes: [
            HttpRoute.post(
              path: '/echo',
              handler: (req, _) async {
                await req.readBodyAsBytes();
                await req.response.ok();
              },
            ),
            HttpRoute.get(
              path: '/boom',
              handler: (req, _) => throw StateError('fail'),
            ),
          ],
        ),
        controllers: [
          CorsOriginController(allowedOrigins: const {'https://app.test'}),
          CsrfController(trustedOrigins: const {'https://app.test'}),
        ],
      );
      addTearDown(server.close);

      // 413 includes CORS headers so browsers see 413 instead of CORS failure
      final res413 = await server.send(
        'POST',
        '/echo',
        body: 'x' * 5000,
        headers: {
          'origin': 'https://app.test',
          'sec-fetch-site': 'cross-site',
        },
      );
      expect(res413.statusCode, HttpStatus.requestEntityTooLarge);
      expect(res413.header('access-control-allow-origin'), 'https://app.test');
      expect(res413.json, {'code': 'PAYLOAD_TOO_LARGE', 'status': 413});

      // CSRF rejection flows through errorHandler
      final resCsrf = await server.send(
        'POST',
        '/echo',
        headers: {
          'origin': 'https://evil.test',
          'sec-fetch-site': 'cross-site',
        },
      );
      expect(resCsrf.statusCode, HttpStatus.forbidden);
      expect(resCsrf.json, {'code': 'FORBIDDEN', 'status': 403});

      // 500 captures stackTrace
      await server.get('/boom');
      expect(capturedStack, isNotNull);
    });

    test('route maxRequestSize and requestTimeout override defaults', () async {
      final server = await TestServer.start(
        LiteServer(
          maxRequestSize: 16,
          requestTimeout: const Duration(milliseconds: 100),
          routes: [
            HttpRoute.post(
              path: '/big',
              maxRequestSize: 1024,
              handler: (req, _) async {
                final body = await req.readBodyAsString();
                await req.response.ok(body: '${body.length}');
              },
            ),
            HttpRoute.get(
              path: '/stream',
              requestTimeout: HttpRoute.noTimeout,
              handler: (req, _) async {
                await Future<void>.delayed(const Duration(milliseconds: 200));
                await req.response.ok(body: 'survived');
              },
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final bigRes = await server.send('POST', '/big', body: 'x' * 200);
      expect(bigRes.statusCode, HttpStatus.ok);
      expect(bigRes.body, '200');

      final streamRes = await server.get('/stream');
      expect(streamRes.statusCode, HttpStatus.ok);
      expect(streamRes.body, 'survived');
    });

    test('close() drains in-flight requests gracefully', () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final app = LiteServer(
        routes: [
          HttpRoute.get(
            path: '/slow',
            handler: (req, _) async {
              entered.complete();
              await release.future;
              await req.response.ok(body: 'drained');
            },
          ),
        ],
      )..listen(httpServer, logStartup: false);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final reqFuture = client
          .getUrl(Uri.parse('http://127.0.0.1:${httpServer.port}/slow'))
          .then((r) => r.close())
          .then((res) => res.transform(const SystemEncoding().decoder).join());

      await entered.future;
      final closeFuture = app.close(drainTimeout: const Duration(seconds: 2));
      release.complete();

      expect(await reqFuture, 'drained');
      await closeFuture;
      expect(app.activeRequests, 0);
    });
  });

  group('controllers', () {
    test('run global before route controllers and collect extras', () async {
      final log = <String>[];

      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/x',
              controllers: [_RecordingController('route', log)],
              handler: (request, payload) => request.response.json(
                payload.extras.keys.toList(),
              ),
            ),
          ],
        ),
        controllers: [_RecordingController('global', log)],
      );
      addTearDown(server.close);

      final response = await server.get('/x');

      expect(log, ['global', 'route']);
      expect(response.json, ['global', 'route']);
    });

    test('a revoking controller stops the chain', () async {
      final log = <String>[];

      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/x',
              handler: (request, payload) =>
                  request.response.ok(body: 'reached'),
            ),
          ],
        ),
        controllers: [_RecordingController('gate', log, revoke: true)],
      );
      addTearDown(server.close);

      final response = await server.get('/x');

      expect(response.statusCode, HttpStatus.paymentRequired);
      expect(response.body, isNot(contains('reached')));
    });

    test('controller error listeners see a handler failure', () async {
      final log = <String>[];

      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/boom',
              handler: (request, payload) => throw StateError('x'),
            ),
          ],
        ),
        controllers: [_RecordingController('global', log)],
      );
      addTearDown(server.close);

      final response = await server.get('/boom');

      expect(response.statusCode, HttpStatus.internalServerError);
      expect(log, contains('global:error'));
    });
  });

  group('error handling', () {
    test('a throwing handler yields 500', () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/boom',
              handler: (request, payload) => throw StateError('x'),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      expect(
        (await server.get('/boom')).statusCode,
        HttpStatus.internalServerError,
      );
    });

    test('a handler that throws after responding does not break the server',
        () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/late',
              handler: (request, payload) async {
                await request.response.ok(body: 'sent');
                throw StateError('after close');
              },
            ),
            HttpRoute.get(
              path: '/ping',
              handler: (request, payload) => request.response.ok(body: 'pong'),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final response = await server.get('/late');
      expect(response.body, 'sent');

      /// The server must still be serving after the failed error response.
      expect((await server.get('/ping')).body, 'pong');
    });

    test('onError replaces the default 500 response and awaits async handlers',
        () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/boom',
              handler: (request, payload) => throw StateError('x'),
            ),
          ],
          onError: (request, error, stackTrace) async {
            await request.response.status(
              HttpStatus.badGateway,
              body: 'handled',
            );
          },
        ),
      );
      addTearDown(server.close);

      final response = await server.get('/boom');

      expect(response.statusCode, HttpStatus.badGateway);
      expect(response.body, 'handled');
    });

    test('413 takes precedence over custom onError', () async {
      var errorCalled = false;

      final server = await TestServer.start(
        LiteServer(
          maxRequestSize: 8,
          routes: [
            HttpRoute.post(
              path: '/echo',
              handler: (request, payload) async {
                await request.readBodyAsBytes();
                await request.response.ok();
              },
            ),
          ],
          onError: (request, error, stackTrace) async {
            errorCalled = true;
            await request.response.internalServerError();
          },
        ),
      );
      addTearDown(server.close);

      final response = await server.send(
        'POST',
        '/echo',
        body: '0123456789abcdef',
        chunked: true,
      );

      expect(response.statusCode, HttpStatus.requestEntityTooLarge);
      expect(errorCalled, isFalse);
    });

    test('rejects URIs exceeding maxUriLength with 414', () async {
      final server = await TestServer.start(
        LiteServer(
          maxUriLength: 32,
          routes: [
            HttpRoute.get(
              path: '/ok',
              handler: (request, payload) => request.response.ok(),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final response = await server.get('/${'a' * 64}');

      expect(response.statusCode, HttpStatus.requestUriTooLong);
    });

    test('sheds load with 503 when maxConcurrentRequests is reached', () async {
      final gate = Completer<void>();

      final server = await TestServer.start(
        LiteServer(
          maxConcurrentRequests: 1,
          routes: [
            HttpRoute.get(
              path: '/hold',
              handler: (request, payload) async {
                await gate.future;
                await request.response.ok(body: 'done');
              },
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final first = server.get('/hold');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final second = await server.get('/hold');
      expect(second.statusCode, HttpStatus.serviceUnavailable);

      gate.complete();
      expect((await first).body, 'done');
    });

    test('onError passed to listen is used as a fallback', () async {
      final seen = <Object?>[];

      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/boom',
              handler: (request, payload) => throw StateError('x'),
            ),
          ],
        ),
        onError: (request, error, stackTrace) {
          seen.add(error);
          request.response.status(HttpStatus.serviceUnavailable).ignore();
        },
      );
      addTearDown(server.close);

      final response = await server.get('/boom');

      expect(response.statusCode, HttpStatus.serviceUnavailable);
      expect(seen, hasLength(1));
    });

    test('onRouteNotFound replaces the default 404 response', () async {
      final server = await TestServer.start(
        LiteServer(
          onRouteNotFound: (request) =>
              request.response.status(HttpStatus.gone, body: 'custom'),
        ),
      );
      addTearDown(server.close);

      final response = await server.get('/missing');

      expect(response.statusCode, HttpStatus.gone);
      expect(response.body, 'custom');
    });
  });

  group('timeout', () {
    test('answers 408 when a handler never responds', () async {
      final server = await TestServer.start(
        LiteServer(
          requestTimeout: const Duration(milliseconds: 150),
          routes: [
            HttpRoute.get(
              path: '/slow',
              handler: (request, payload) => Completer<void>().future,
            ),
          ],
        ),
      );
      addTearDown(server.close);

      expect(
        (await server.get('/slow')).statusCode,
        HttpStatus.requestTimeout,
      );
    });

    test('does not fire for a handler that responds in time', () async {
      final server = await TestServer.start(
        LiteServer(
          requestTimeout: const Duration(milliseconds: 500),
          routes: [
            HttpRoute.get(
              path: '/quick',
              handler: (request, payload) => request.response.ok(body: 'fast'),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final response = await server.get('/quick');

      expect(response.statusCode, HttpStatus.ok);

      /// Outlive the timeout to prove the timer was cancelled and cannot
      /// touch the already closed response.
      await Future<void>.delayed(const Duration(milliseconds: 700));

      expect((await server.get('/quick')).body, 'fast');
    });
  });

  test('rejects invalid server limits at construction', () {
    expect(() => LiteServer(maxRequestSize: 0), throwsRangeError);
    expect(() => LiteServer(maxUriLength: -1), throwsRangeError);
    expect(() => LiteServer(maxConcurrentRequests: 0), throwsRangeError);
    expect(
      () => LiteServer(requestTimeout: const Duration(seconds: -1)),
      throwsArgumentError,
    );
  });

  test('listen returns a subscription that can be cancelled', () async {
    final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => httpServer.close(force: true));

    final subscription = LiteServer(
      routes: [
        HttpRoute.get(
          path: '/x',
          handler: (request, payload) => request.response.ok(),
        ),
      ],
    ).listen(httpServer, logStartup: false);

    expect(subscription, isA<StreamSubscription<HttpRequest>>());
    await subscription.cancel();
  });
}
