import 'dart:io';

import 'package:lite_server/lite_server.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  Future<TestServer> serve(List<HttpController> controllers) {
    return TestServer.start(
      LiteServer(
        routes: [
          HttpRoute.all(
            path: '/x',
            handler: (request, payload) => request.response.ok(body: 'ok'),
          ),
        ],
      ),
      controllers: controllers,
    );
  }

  group('CorsOriginController', () {
    test('rejects wildcard origin paired with credentials at construction', () {
      expect(
        () => CorsOriginController(allowCredentials: true),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('uses wildcard origin without credentials by default', () async {
      final server = await serve([CorsOriginController()]);
      addTearDown(server.close);

      final response = await server.get(
        '/x',
        headers: {'origin': 'https://any.test'},
      );

      expect(response.header('access-control-allow-origin'), '*');
      expect(response.header('access-control-allow-credentials'), isNull);
    });

    test('echoes a single allowed origin with credentials when explicitly set',
        () async {
      final server = await serve([
        CorsOriginController(
          allowedOrigins: {'https://a.test', 'https://b.test'},
          allowCredentials: true,
        ),
      ]);
      addTearDown(server.close);

      final response = await server.get(
        '/x',
        headers: {'origin': 'https://b.test'},
      );

      expect(
        response.headers['access-control-allow-origin'],
        ['https://b.test'],
      );
      expect(response.header('access-control-allow-credentials'), 'true');
      expect(response.header('vary'), contains('Origin'));
    });

    test('omits the origin header for an origin outside the list', () async {
      final server = await serve([
        CorsOriginController(allowedOrigins: {'https://a.test'}),
      ]);
      addTearDown(server.close);

      final response = await server.get(
        '/x',
        headers: {'origin': 'https://evil.test'},
      );

      expect(response.header('access-control-allow-origin'), isNull);
      expect(response.header('vary'), contains('Origin'));
      expect(response.statusCode, HttpStatus.ok);
    });

    test('rejects Origin: null even with wildcard origins', () async {
      final server = await serve([CorsOriginController()]);
      addTearDown(server.close);

      final response = await server.get(
        '/x',
        headers: {'origin': 'null'},
      );

      expect(response.header('access-control-allow-origin'), isNull);
    });

    test('allows HEAD requests by default', () async {
      final server = await serve([CorsOriginController()]);
      addTearDown(server.close);

      final response = await server.send('HEAD', '/x');

      expect(response.statusCode, HttpStatus.ok);
    });

    test('answers a valid preflight with 204 and negotiated headers', () async {
      final server = await serve([
        CorsOriginController(
          allowedOrigins: {'https://a.test'},
          allowedMethods: {'GET', 'POST', 'OPTIONS'},
          maxAge: const Duration(minutes: 10),
        ),
      ]);
      addTearDown(server.close);

      final response = await server.send(
        'OPTIONS',
        '/x',
        headers: {
          'origin': 'https://a.test',
          'access-control-request-method': 'POST',
        },
      );

      expect(response.statusCode, HttpStatus.noContent);
      expect(response.header('access-control-allow-methods'), contains('POST'));
      expect(response.header('access-control-max-age'), '600');
    });

    test('rejects a preflight from a disallowed origin with 403', () async {
      final server = await serve([
        CorsOriginController(allowedOrigins: {'https://a.test'}),
      ]);
      addTearDown(server.close);

      final response = await server.send(
        'OPTIONS',
        '/x',
        headers: {
          'origin': 'https://evil.test',
          'access-control-request-method': 'POST',
        },
      );

      expect(response.statusCode, HttpStatus.forbidden);
      expect(response.header('access-control-allow-origin'), isNull);
      expect(response.header('access-control-allow-methods'), isNull);
    });

    test('lets non-CORS OPTIONS requests reach the route handler', () async {
      final server = await serve([CorsOriginController()]);
      addTearDown(server.close);

      final response = await server.send('OPTIONS', '/x');

      expect(response.statusCode, HttpStatus.ok);
      expect(response.body, 'ok');
    });

    test('omits an empty expose-headers header', () async {
      final server = await serve([CorsOriginController()]);
      addTearDown(server.close);

      final response = await server.get(
        '/x',
        headers: {'origin': 'https://any.test'},
      );

      expect(response.header('access-control-expose-headers'), isNull);
    });

    test('allows dynamic origins via originValidator with credentials',
        () async {
      final server = await serve([
        CorsOriginController(
          originValidator: (origin) => origin.startsWith('http://localhost:'),
          allowCredentials: true,
        ),
      ]);
      addTearDown(server.close);

      final ok = await server.get(
        '/x',
        headers: {'origin': 'http://localhost:5173'},
      );
      expect(ok.header('access-control-allow-origin'), 'http://localhost:5173');
      expect(ok.header('access-control-allow-credentials'), 'true');
      expect(ok.header('vary'), contains('Origin'));

      final bad = await server.get(
        '/x',
        headers: {'origin': 'https://evil.test'},
      );
      expect(bad.header('access-control-allow-origin'), isNull);
    });

    test('rejects Origin headers with userinfo/path and handles IPv6 origins',
        () async {
      final server = await serve([
        CorsOriginController(
          allowedOrigins: const {
            'https://app.example.com',
            'http://[::1]:8080',
          },
          allowCredentials: true,
        ),
      ]);
      addTearDown(server.close);

      final malformed = await server.get(
        '/x',
        headers: {'origin': 'https://user@app.example.com/evil'},
      );
      expect(malformed.header('access-control-allow-origin'), isNull);

      final ipv6 = await server.get(
        '/x',
        headers: {'origin': 'http://[::1]:8080'},
      );
      expect(ipv6.header('access-control-allow-origin'), 'http://[::1]:8080');
    });

    test('refuses a method outside allowedMethods with an Allow header',
        () async {
      final server = await serve([
        CorsOriginController(allowedMethods: {'GET'}),
      ]);
      addTearDown(server.close);

      final response = await server.send('DELETE', '/x');

      expect(response.statusCode, HttpStatus.methodNotAllowed);
      expect(response.header('allow'), contains('GET'));
    });
  });

  group('CsrfController', () {
    test('allows safe methods even with cross-site fetch metadata', () async {
      final server = await serve([CsrfController()]);
      addTearDown(server.close);

      final response = await server.get(
        '/x',
        headers: {
          'sec-fetch-site': 'cross-site',
          'origin': 'https://evil.test',
        },
      );

      expect(response.statusCode, HttpStatus.ok);
    });

    test('blocks cross-site unsafe requests', () async {
      final server = await serve([CsrfController()]);
      addTearDown(server.close);

      final response = await server.send(
        'POST',
        '/x',
        headers: {
          'sec-fetch-site': 'cross-site',
          'origin': 'https://evil.test',
        },
      );

      expect(response.statusCode, HttpStatus.forbidden);
    });

    test('allows same-origin unsafe requests', () async {
      final server = await serve([CsrfController()]);
      addTearDown(server.close);

      final response = await server.send(
        'POST',
        '/x',
        headers: {'sec-fetch-site': 'same-origin'},
      );

      expect(response.statusCode, HttpStatus.ok);
    });

    test('allows cross-site requests from trustedOrigins', () async {
      final server = await serve([
        CsrfController(trustedOrigins: {'https://app.example.com'}),
      ]);
      addTearDown(server.close);

      final response = await server.send(
        'POST',
        '/x',
        headers: {
          'sec-fetch-site': 'cross-site',
          'origin': 'https://app.example.com',
        },
      );

      expect(response.statusCode, HttpStatus.ok);
    });

    test('allows cross-site requests matched by originValidator', () async {
      final server = await serve([
        CsrfController(
          originValidator: (origin) => origin.startsWith('http://100.'),
        ),
      ]);
      addTearDown(server.close);

      final ok = await server.send(
        'POST',
        '/x',
        headers: {
          'sec-fetch-site': 'cross-site',
          'origin': 'http://100.80.71.16:3000',
        },
      );
      expect(ok.statusCode, HttpStatus.ok);

      final blocked = await server.send(
        'POST',
        '/x',
        headers: {
          'sec-fetch-site': 'cross-site',
          'origin': 'https://evil.test',
        },
      );
      expect(blocked.statusCode, HttpStatus.forbidden);
    });

    test('matches IPv6 Host/Origin and blocks Origin with userinfo or path',
        () async {
      final server = await serve([CsrfController()]);
      addTearDown(server.close);

      final ipv6Ok = await server.send(
        'POST',
        '/x',
        headers: {
          'host': '[::1]:8080',
          'origin': 'http://[::1]:8080',
        },
      );
      expect(ipv6Ok.statusCode, HttpStatus.ok);

      final malformedOrigin = await server.send(
        'POST',
        '/x',
        headers: {
          'host': 'app.example.com',
          'origin': 'https://user@app.example.com/evil',
        },
      );
      expect(malformedOrigin.statusCode, HttpStatus.forbidden);
    });

    test('blocks mismatched Origin when Sec-Fetch-Site is absent', () async {
      final server = await serve([CsrfController()]);
      addTearDown(server.close);

      final response = await server.send(
        'POST',
        '/x',
        headers: {'origin': 'https://evil.test'},
      );

      expect(response.statusCode, HttpStatus.forbidden);
    });

    test('blocks Origin: null on unsafe requests', () async {
      final server = await serve([CsrfController()]);
      addTearDown(server.close);

      final response = await server.send(
        'POST',
        '/x',
        headers: {'origin': 'null'},
      );

      expect(response.statusCode, HttpStatus.forbidden);
    });

    test('allows Origin matching Host behind TLS termination without port',
        () async {
      final server = await serve([CsrfController()]);
      addTearDown(server.close);

      final response = await server.send(
        'POST',
        '/x',
        headers: {
          'host': 'app.example.com',
          'origin': 'https://app.example.com',
        },
      );

      expect(response.statusCode, HttpStatus.ok);
    });

    test('rejects duplicate Origin or Sec-Fetch-Site headers with 403, not 500',
        () async {
      final server = await serve([
        LoggerController(printLogs: false),
        CorsOriginController(allowedOrigins: {'https://app.example.com'}),
        CsrfController(trustedOrigins: {'https://app.example.com'}),
      ]);
      addTearDown(server.close);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final req = await client.openUrl('POST', server.uri('/x'));
      req.headers
        ..add('origin', 'https://app.example.com')
        ..add('origin', 'https://evil.test')
        ..add('user-agent', 'bot-1')
        ..add('user-agent', 'bot-2');
      final res = await req.close();
      await res.drain<void>();

      expect(res.statusCode, HttpStatus.forbidden);
    });

    test('blocks missing origin headers when allowMissingOrigin is false',
        () async {
      final server = await serve([CsrfController(allowMissingOrigin: false)]);
      addTearDown(server.close);

      final response = await server.send('POST', '/x');

      expect(response.statusCode, HttpStatus.forbidden);
    });

    test('allows non-browser requests without origin by default', () async {
      final server = await serve([CsrfController()]);
      addTearDown(server.close);

      final response = await server.send('POST', '/x');

      expect(response.statusCode, HttpStatus.ok);
    });
  });

  group('JsonContentTypeController', () {
    test(
        'enforces application/json on mutating methods and allows empty/multipart',
        () async {
      final server = await TestServer.start(
        LiteServer(
          errorHandler: (req, err) => req.response.json(
            {'code': err.code, 'message': err.message},
            code: err.statusCode,
          ),
          routes: [
            HttpRoute.all(
              path: '/items',
              handler: (req, _) => req.response.ok(body: 'ok'),
            ),
            HttpRoute.post(
              path: '/webhook',
              handler: (req, _) => req.response.ok(body: 'raw'),
            ),
          ],
        ),
        controllers: [
          JsonContentTypeController(excludePaths: const {'/webhook'}),
        ],
      );
      addTearDown(server.close);

      // GET passes without Content-Type
      expect((await server.get('/items')).statusCode, HttpStatus.ok);

      // Empty POST passes by default
      expect((await server.send('POST', '/items')).statusCode, HttpStatus.ok);

      // application/json passes
      final jsonRes = await server.send(
        'POST',
        '/items',
        body: '{}',
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
      expect(jsonRes.statusCode, HttpStatus.ok);

      // multipart/form-data passes when allowMultipart is true
      final mpRes = await server.send(
        'POST',
        '/items',
        body: '--b--\r\n',
        headers: {'content-type': 'multipart/form-data; boundary=b'},
      );
      expect(mpRes.statusCode, HttpStatus.ok);

      // Excluded path passes with text/plain
      final excluded = await server.send(
        'POST',
        '/webhook',
        body: 'plain',
        headers: {'content-type': 'text/plain'},
      );
      expect(excluded.statusCode, HttpStatus.ok);

      // text/plain POST rejected with 415 through errorHandler
      final bad = await server.send(
        'POST',
        '/items',
        body: '{"csrf":true}',
        headers: {'content-type': 'text/plain'},
      );
      expect(bad.statusCode, HttpStatus.unsupportedMediaType);
      expect(bad.json, {
        'code': 'UNSUPPORTED_MEDIA_TYPE',
        'message': 'Content-Type must be application/json',
      });

      // Empty body with explicit wrong Content-Type also rejected with 415
      final emptyWrongType = await server.send(
        'POST',
        '/items',
        headers: {'content-type': 'text/plain'},
      );
      expect(emptyWrongType.statusCode, HttpStatus.unsupportedMediaType);
    });
  });

  group('RequestIdController', () {
    test('generates or validates X-Request-Id and shares with logger/handler',
        () async {
      final logs = <String>[];
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/id',
              handler: (req, _) => req.response.json({'id': req.requestId}),
            ),
          ],
        ),
        controllers: [
          LoggerController(
            printLogs: false,
            onLog: (line, {required isError}) => logs.add(line),
          ),
          RequestIdController(),
        ],
      );
      addTearDown(server.close);

      // Generated ID when absent
      final gen = await server.get('/id');
      final genId = gen.header('x-request-id');
      expect(genId, isNotNull);
      expect(genId!.length, 32);
      expect(gen.json, {'id': genId});

      // Reuses valid incoming ID
      final reused = await server.get(
        '/id',
        headers: {'x-request-id': 'req-abc_123.45'},
      );
      expect(reused.header('x-request-id'), 'req-abc_123.45');
      expect(reused.json, {'id': 'req-abc_123.45'});

      // Replaces invalid incoming ID (spaces/unsafe chars)
      final invalid = await server.get(
        '/id',
        headers: {'x-request-id': 'bad id with spaces!'},
      );
      expect(invalid.header('x-request-id'), isNot('bad id with spaces!'));

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(logs, anyElement(contains('req-abc_123.45')));
    });
  });

  group('RateLimitController', () {
    test('enforces window quota with 429, Retry-After, and X-RateLimit headers',
        () async {
      final server = await TestServer.start(
        LiteServer(
          errorHandler: (req, err) => req.response.json(
            {'code': err.code},
            code: err.statusCode,
          ),
          routes: [
            HttpRoute.get(
              path: '/api',
              handler: (req, _) => req.response.ok(body: 'ok'),
            ),
            HttpRoute.get(
              path: '/health',
              handler: (req, _) => req.response.ok(body: 'ok'),
            ),
          ],
        ),
        controllers: [
          RateLimitController(
            maxRequests: 2,
            window: const Duration(milliseconds: 250),
            maxEntries: 2,
            excludePaths: const {'/health'},
          ),
        ],
      );
      addTearDown(server.close);

      final r1 = await server.get('/api');
      expect(r1.statusCode, HttpStatus.ok);
      expect(r1.header('x-ratelimit-limit'), '2');
      expect(r1.header('x-ratelimit-remaining'), '1');

      final r2 = await server.get('/api');
      expect(r2.statusCode, HttpStatus.ok);
      expect(r2.header('x-ratelimit-remaining'), '0');

      final r3 = await server.get('/api');
      expect(r3.statusCode, HttpStatus.tooManyRequests);
      expect(r3.header('retry-after'), isNotNull);
      expect(r3.json, {'code': 'TOO_MANY_REQUESTS'});

      // Excluded path bypasses limiter
      expect((await server.get('/health')).statusCode, HttpStatus.ok);

      // Resets after window elapses
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect((await server.get('/api')).statusCode, HttpStatus.ok);

      expect(
        () => RateLimitController(
          maxRequests: 1,
          window: const Duration(microseconds: 500),
        ),
        throwsArgumentError,
      );
    });
  });

  group('SecurityHeadersController', () {
    test('sets modern security headers and removes legacy XSS header',
        () async {
      final server = await serve([
        const SecurityHeadersController(
          contentSecurityPolicy: "default-src 'none'",
          hstsMaxAge: Duration(days: 365),
        ),
      ]);
      addTearDown(server.close);

      final response = await server.get('/x');

      expect(response.header('x-content-type-options'), 'nosniff');
      expect(response.header('x-frame-options'), 'DENY');
      expect(
        response.header('referrer-policy'),
        'strict-origin-when-cross-origin',
      );
      expect(response.header('cross-origin-opener-policy'), 'same-origin');
      expect(response.header('content-security-policy'), "default-src 'none'");
      expect(
        response.header('strict-transport-security'),
        'max-age=31536000; includeSubDomains',
      );
      expect(response.header('x-xss-protection'), isNull);
    });
  });

  group('LoggerController', () {
    test('does not create a log directory when logging is disabled', () async {
      final root = Directory.systemTemp.createTempSync('lite_server_logs');
      addTearDown(() => root.deleteSync(recursive: true));

      final logDirectory = Directory('${root.path}/logs');

      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/x',
              handler: (request, payload) => request.response.ok(),
            ),
          ],
        ),
        controllers: [
          LoggerController(path: logDirectory.path, printLogs: false),
        ],
      );
      addTearDown(server.close);

      await server.get('/x');

      expect(logDirectory.existsSync(), isFalse);
    });

    test('writes one request line per request and uses ISO date filenames',
        () async {
      final root = Directory.systemTemp.createTempSync('lite_server_logs');
      addTearDown(() => root.deleteSync(recursive: true));

      final controller = LoggerController(
        level: LogLevel.requests,
        path: '${root.path}/logs',
        printLogs: false,
      );
      addTearDown(controller.logger.close);

      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/x',
              handler: (request, payload) => request.response.ok(),
            ),
          ],
        ),
        controllers: [controller],
      );
      addTearDown(server.close);

      await server.get('/x?secret=token123');
      await server.get('/x');
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(
        RegExp(r'^\d{4}-\d{2}-\d{2}\.log$')
            .hasMatch(controller.logger.fileName),
        isTrue,
      );

      final lines = controller.logger.logFileRequests
          .readAsLinesSync()
          .where((line) => line.isNotEmpty);

      expect(lines, hasLength(2));
      expect(lines.first, contains('GET'));
      expect(lines.first, isNot(contains('token123')));
    });

    test('sanitizes control chars and ANSI sequences in onLog and skips health',
        () async {
      final captured = <String>[];

      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.get(
              path: '/health',
              handler: (request, payload) => request.response.ok(body: 'ok'),
            ),
            HttpRoute.get(
              path: '/boom',
              handler: (request, payload) =>
                  throw StateError('err\x1b[31mred\nforged'),
            ),
          ],
        ),
        controllers: [
          LoggerController(
            printLogs: false,
            skipPaths: const {'/health'},
            onLog: (line, {required isError}) => captured.add(line),
          ),
        ],
      );
      addTearDown(server.close);

      await server.get('/health');
      await server.get('/health/');
      await server.get('/boom');
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(captured.any((l) => l.contains('/health')), isFalse);
      final errorLine = captured.firstWhere((l) => l.contains('errred'));
      expect(errorLine, isNot(contains('\x1b')));
      expect(errorLine, isNot(contains('\n')));
      expect(errorLine, contains('forged'));
    });

    test('two loggers keep separate files', () async {
      final root = Directory.systemTemp.createTempSync('lite_server_logs');
      addTearDown(() => root.deleteSync(recursive: true));

      final first = LiteServerLogger(path: '${root.path}/a');
      final second = LiteServerLogger(path: '${root.path}/b');
      addTearDown(first.close);
      addTearDown(second.close);

      first.appendRequestLine('from-a');
      second.appendRequestLine('from-b');

      expect(first.logFileRequests.readAsStringSync().trim(), 'from-a');
      expect(second.logFileRequests.readAsStringSync().trim(), 'from-b');
    });

    test('collapses a multi line entry onto one row', () async {
      final root = Directory.systemTemp.createTempSync('lite_server_logs');
      addTearDown(() => root.deleteSync(recursive: true));

      final logger = LiteServerLogger(path: '${root.path}/logs');
      addTearDown(logger.close);

      logger.appendErrorLine('line one\nline two\nline three');

      final lines = logger.logFileErrors
          .readAsLinesSync()
          .where((line) => line.isNotEmpty);

      expect(lines, hasLength(1));
      expect(lines.single, 'line one, line two, line three');
    });
  });
}
