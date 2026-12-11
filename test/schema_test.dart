import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lite_server/lite_server.dart';
import 'package:test/test.dart';

import 'helpers.dart';

class _CreateUserSchema extends HttpSchema {
  final HttpField<bool> notify = HttpField.boolean(
    'notify',
    source: FieldSource.query,
    required: false,
    defaultValue: false,
  );
  final HttpField<String> apiKey = HttpField.string(
    'x-api-key',
    source: FieldSource.header,
    required: false,
  );
  final HttpField<String> email = HttpField.string(
    'email',
    minLength: 5,
    maxLength: 120,
    pattern: r'^[^@]+@[^@]+\.[^@]+$',
  );
  final HttpField<int> age = HttpField.integer('age', min: 18, max: 120);
  final HttpField<List<String>> roles = HttpField.list<String>(
    'roles',
    item: HttpField.string('role', enumValues: ['admin', 'user', 'editor']),
    maxItems: 3,
    required: false,
  );
  final HttpField<Map<String, Object?>> address = HttpField.object(
    'address',
    required: false,
    fields: [
      HttpField.string('city'),
      HttpField.string('zip', required: false),
    ],
  );

  @override
  List<HttpField<Object?>> get fields => [
        notify,
        apiKey,
        email,
        age,
        roles,
        address,
      ];
}

class _FlexibleSchema extends HttpSchema {
  final HttpField<String> name = HttpField.string('name');

  @override
  bool get allowUnknownBodyFields => true;

  @override
  List<HttpField<Object?>> get fields => [name];
}

class _CustomValidatorSchema extends HttpSchema {
  final HttpField<String> code = HttpField.string(
    'code',
    minLength: 3,
    validator: (v) {
      final normalized = v.trim().toUpperCase();
      return normalized.startsWith('TR-') ? normalized : null;
    },
    errorMessage: 'Code must start with TR-',
  );

  @override
  List<HttpField<Object?>> get fields => [code];
}

class _SilentErrorSchema extends HttpSchema {
  final HttpField<String> name = HttpField.string('name', minLength: 3);

  @override
  bool get useSchemaError => false;

  @override
  List<HttpField<Object?>> get fields => [name];
}

class _CustomErrorResponseSchema extends HttpSchema {
  final HttpField<String> name = HttpField.string('name', minLength: 3);

  @override
  List<HttpField<Object?>> get fields => [name];

  @override
  FutureOr<void> onValidationError(
    HttpRequest request,
    List<String> errors,
  ) {
    return request.response.json(
      {'ok': false, 'count': errors.length},
      code: HttpStatus.unprocessableEntity,
    );
  }
}

class _UserDetailPathSchema extends HttpSchema {
  final HttpField<int> id = HttpField.integer(
    'id',
    source: FieldSource.path,
    min: 1,
  );

  @override
  List<HttpField<Object?>> get fields => [id];
}

class _UserStatusPathSchema extends _UserDetailPathSchema {
  final HttpField<bool> active = HttpField.boolean(
    'active',
    source: FieldSource.path,
  );

  @override
  List<HttpField<Object?>> get fields => [...super.fields, active];
}

class _SmallPostSchema extends HttpSchema {
  final HttpField<String> description = HttpField.string(
    'description',
    minLength: 3,
    errorMessage: 'Description must be at least 3 chars',
  );
  final HttpField<List<String>> tags = HttpField.list<String>(
    'tags',
    item: HttpField.string('tag', enumValues: ['news', 'tech']),
    required: false,
  );
  final HttpField<int> minScore =
      HttpField.integer('minScore', required: false);
  final HttpField<int> maxScore =
      HttpField.integer('maxScore', required: false);

  @override
  int get maxBodyBytes => 128;

  @override
  HttpSchemaMeta get meta => const HttpSchemaMeta(
        summary: 'Create post',
        tags: ['posts'],
      );

  @override
  List<HttpField<Object?>> get fields => [
        description,
        tags,
        minScore,
        maxScore,
      ];

  @override
  void validate(List<String> errors) {
    final min = minScore.valueOrNull;
    final max = maxScore.valueOrNull;
    if (min != null && max != null && min > max) {
      errors.add('minScore must be <= maxScore');
    }
  }
}

class _DuplicateFieldSchema extends HttpSchema {
  final HttpField<String> a = HttpField.string('dup');
  final HttpField<String> b = HttpField.string('dup');

  @override
  List<HttpField<Object?>> get fields => [a, b];
}

class _InvalidPathTypeSchema extends HttpSchema {
  final HttpField<List<String>> id = HttpField.list<String>(
    'id',
    item: HttpField.string('item'),
    source: FieldSource.path,
  );

  @override
  List<HttpField<Object?>> get fields => [id];
}

class _ErgonomicFieldSchema extends HttpSchema {
  final HttpField<String> name = HttpField.string(
    'name',
    trim: true,
    nonBlank: true,
    minLength: 2,
  );
  final HttpField<int> limit = HttpField.integer(
    'limit',
    source: FieldSource.query,
    required: false,
    defaultValue: 20,
    emptyAsNull: true,
  );
  final HttpField<String> q = HttpField.string(
    'q',
    source: FieldSource.query,
    required: false,
    trim: true,
    emptyAsNull: true,
  );

  @override
  List<HttpField<Object?>> get fields => [name, limit, q];
}

void main() {
  group('HttpSchema validation', () {
    test('routes without schema accept arbitrary payloads unchanged', () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.post(
              path: '/free',
              handler: (req, payload) async {
                final body = await req.readBodyAsString();
                await req.response.ok(body: body);
              },
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final res = await server.send('POST', '/free', body: 'anything goes');
      expect(res.statusCode, HttpStatus.ok);
      expect(res.body, 'anything goes');
    });

    test('validates body, query, header and exposes typed fields', () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.post(
              path: '/users',
              schema: _CreateUserSchema.new,
              handler: (req, payload) async {
                final s = payload.schema<_CreateUserSchema>();
                await req.response.json({
                  'email': s.email.value,
                  'age': s.age.value,
                  'notify': s.notify.value,
                  'apiKey': s.apiKey.valueOrNull,
                  'roles': s.roles.valueOrNull,
                  'address': s.address.valueOrNull,
                });
              },
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final res = await server.send(
        'POST',
        '/users?notify=true',
        headers: {
          'content-type': 'application/json',
          'x-api-key': 'secret-1',
        },
        body: jsonEncode({
          'email': 'ada@example.com',
          'age': 32,
          'roles': ['admin', 'editor'],
          'address': {'city': 'Istanbul'},
        }),
      );

      expect(res.statusCode, HttpStatus.ok);
      expect(res.json, {
        'email': 'ada@example.com',
        'age': 32,
        'notify': true,
        'apiKey': 'secret-1',
        'roles': ['admin', 'editor'],
        'address': {'city': 'Istanbul'},
      });
    });

    test('HttpRoute.typed passes schema directly to handler', () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.typed<_CreateUserSchema>(
              path: '/typed',
              methods: const {'POST'},
              schema: _CreateUserSchema.new,
              handler: (req, payload, input) => req.response.json({
                'email': input.email.value,
                'notify': input.notify.value,
              }),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final res = await server.send(
        'POST',
        '/typed',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'email': 'bob@example.com', 'age': 25}),
      );

      expect(res.statusCode, HttpStatus.ok);
      expect(res.json, {'email': 'bob@example.com', 'notify': false});
    });

    test('rejects invalid types, constraints, and unknown fields with 400',
        () async {
      var handlerCalled = false;

      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.post(
              path: '/users',
              schema: _CreateUserSchema.new,
              handler: (req, payload) async {
                handlerCalled = true;
                await req.response.ok();
              },
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final res = await server.send(
        'POST',
        '/users?notify=maybe',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'email': 'bad',
          'age': 12,
          'roles': ['superadmin'],
          'isAdmin': true,
        }),
      );

      expect(handlerCalled, isFalse);
      expect(res.statusCode, HttpStatus.badRequest);

      final body = res.json! as Map<String, Object?>;
      expect(body['error'], 'Validation failed');
      final details = (body['details']! as List).cast<String>();
      expect(details, anyElement(contains('notify')));
      expect(details, anyElement(contains('email')));
      expect(details, anyElement(contains('age')));
      expect(details, anyElement(contains('roles[0]')));
      expect(details, anyElement(contains('Unknown body field "isAdmin"')));
    });

    test('allows extra body fields when allowUnknownBodyFields is true',
        () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.post(
              path: '/flex',
              schema: _FlexibleSchema.new,
              handler: (req, payload) => req.response.json({
                'name': payload.schema<_FlexibleSchema>().name.value,
              }),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final res = await server.send(
        'POST',
        '/flex',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'name': 'ok', 'extra': 123}),
      );

      expect(res.statusCode, HttpStatus.ok);
      expect(res.json, {'name': 'ok'});
    });

    test('isolates schema instances across concurrent requests', () async {
      final firstEntered = Completer<void>();
      final releaseFirst = Completer<void>();

      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.typed<_CreateUserSchema>(
              path: '/concurrent',
              methods: const {'POST'},
              schema: _CreateUserSchema.new,
              handler: (req, payload, input) async {
                if (input.email.value == 'first@example.com') {
                  firstEntered.complete();
                  await releaseFirst.future;
                }
                await req.response.json({
                  'email': input.email.value,
                  'age': input.age.value,
                });
              },
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final firstFuture = server.send(
        'POST',
        '/concurrent',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'email': 'first@example.com', 'age': 20}),
      );

      await firstEntered.future;

      final secondRes = await server.send(
        'POST',
        '/concurrent',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'email': 'second@example.com', 'age': 40}),
      );

      releaseFirst.complete();
      final firstRes = await firstFuture;

      expect(firstRes.json, {'email': 'first@example.com', 'age': 20});
      expect(secondRes.json, {'email': 'second@example.com', 'age': 40});
    });

    test('custom validator transforms accepted value and rejects null with 400',
        () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.typed<_CustomValidatorSchema>(
              path: '/code',
              methods: const {'POST'},
              schema: _CustomValidatorSchema.new,
              handler: (req, _, input) =>
                  req.response.json({'code': input.code.value}),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final ok = await server.send(
        'POST',
        '/code',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'code': '  tr-42  '}),
      );
      expect(ok.statusCode, HttpStatus.ok);
      expect(ok.json, {'code': 'TR-42'});

      final bad = await server.send(
        'POST',
        '/code',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'code': 'us-42'}),
      );
      expect(bad.statusCode, HttpStatus.badRequest);
      expect(
        (bad.json! as Map)['details'],
        ['Code must start with TR-'],
      );
    });

    test('useSchemaError: false returns bare 400 with empty body', () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.post(
              path: '/silent',
              schema: _SilentErrorSchema.new,
              handler: (req, _) => req.response.ok(),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final res = await server.send(
        'POST',
        '/silent',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'name': 'a'}),
      );

      expect(res.statusCode, HttpStatus.badRequest);
      expect(res.body, isEmpty);
    });

    test('custom schema can override onValidationError', () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.post(
              path: '/custom-err',
              schema: _CustomErrorResponseSchema.new,
              handler: (req, _) => req.response.ok(),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final res = await server.send(
        'POST',
        '/custom-err',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'name': 'a'}),
      );

      expect(res.statusCode, HttpStatus.unprocessableEntity);
      expect(res.json, {'ok': false, 'count': 1});
    });

    test('validates and types FieldSource.path parameters on nested routes',
        () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.post(
              path: '/user/<id>',
              schema: _CreateUserSchema.new,
              handler: (req, _) => req.response.ok(),
              routes: [
                HttpRoute.typedGet<_UserDetailPathSchema>(
                  path: 'detail',
                  schema: _UserDetailPathSchema.new,
                  handler: (req, _, input) => req.response.json({
                    'id': input.id.value,
                    'doubled': input.id.value * 2,
                  }),
                ),
                HttpRoute.typedGet<_UserStatusPathSchema>(
                  path: 'status/<active>',
                  schema: _UserStatusPathSchema.new,
                  handler: (req, _, input) => req.response.json({
                    'id': input.id.value,
                    'active': input.active.value,
                  }),
                ),
              ],
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final ok = await server.get('/user/42/detail');
      expect(ok.statusCode, HttpStatus.ok);
      expect(ok.json, {'id': 42, 'doubled': 84});

      final boolRes = await server.get('/user/7/status/true');
      expect(boolRes.statusCode, HttpStatus.ok);
      expect(boolRes.json, {'id': 7, 'active': true});

      final invalidInt = await server.get('/user/abc/detail');
      expect(invalidInt.statusCode, HttpStatus.badRequest);

      final invalidMin = await server.get('/user/0/detail');
      expect(invalidMin.statusCode, HttpStatus.badRequest);
    });

    test('rejects missing FieldSource.path parameter name at startup', () {
      expect(
        () => LiteServer(
          routes: [
            HttpRoute.typedGet<_UserDetailPathSchema>(
              path: '/user/<uid>',
              schema: _UserDetailPathSchema.new,
              handler: (req, _, input) => req.response.ok(),
            ),
          ],
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects duplicate schema fields and non-scalar path types at startup',
        () {
      expect(
        () => LiteServer(
          routes: [
            HttpRoute.post(
              path: '/dup',
              schema: _DuplicateFieldSchema.new,
              handler: (req, _) => req.response.ok(),
            ),
          ],
        ),
        throwsA(isA<ArgumentError>()),
      );

      expect(
        () => LiteServer(
          routes: [
            HttpRoute.get(
              path: '/user/<id>',
              schema: _InvalidPathTypeSchema.new,
              handler: (req, _) => req.response.ok(),
            ),
          ],
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('caps collected validation errors to prevent response amplification',
        () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.post(
              path: '/users',
              schema: _CreateUserSchema.new,
              handler: (req, _) => req.response.ok(),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final payload = <String, Object?>{
        'email': 'ada@example.com',
        'age': 25,
        for (var i = 0; i < 100; i++) 'u$i': 1,
      };

      final res = await server.send(
        'POST',
        '/users',
        headers: {'content-type': 'application/json'},
        body: jsonEncode(payload),
      );

      expect(res.statusCode, HttpStatus.badRequest);
      final details = (res.json! as Map)['details']! as List;
      expect(details.length, lessThanOrEqualTo(32));
    });

    test('supports trim, nonBlank, and emptyAsNull on HttpField', () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.typedPost<_ErgonomicFieldSchema>(
              path: '/search',
              schema: _ErgonomicFieldSchema.new,
              handler: (req, _, input) => req.response.json({
                'name': input.name.value,
                'limit': input.limit.value,
                'q': input.q.valueOrNull,
              }),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      final ok = await server.send(
        'POST',
        '/search?limit=&q=',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'name': '  Ada  '}),
      );
      expect(ok.statusCode, HttpStatus.ok);
      expect(ok.json, {'name': 'Ada', 'limit': 20, 'q': null});

      final blank = await server.send(
        'POST',
        '/search',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'name': '     '}),
      );
      expect(blank.statusCode, HttpStatus.badRequest);
    });

    test('enforces maxBodyBytes, built-in errorMessage, meta, and validate()',
        () async {
      final server = await TestServer.start(
        LiteServer(
          routes: [
            HttpRoute.typedPost<_SmallPostSchema>(
              path: '/posts',
              schema: _SmallPostSchema.new,
              handler: (req, _, input) => req.response.json({
                'description': input.description.value,
                'tags': input.tags.valueOrNull,
              }),
            ),
          ],
        ),
      );
      addTearDown(server.close);

      // 1) Built-in minLength uses custom errorMessage
      final shortRes = await server.send(
        'POST',
        '/posts',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'description': 'hi'}),
      );
      expect(shortRes.statusCode, HttpStatus.badRequest);
      expect(
        (shortRes.json! as Map)['details'],
        ['Description must be at least 3 chars'],
      );

      // 2) Cross-field validate() runs after field checks pass
      final rangeRes = await server.send(
        'POST',
        '/posts',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'description': 'valid title',
          'minScore': 10,
          'maxScore': 5,
        }),
      );
      expect(rangeRes.statusCode, HttpStatus.badRequest);
      expect(
        (rangeRes.json! as Map)['details'],
        ['minScore must be <= maxScore'],
      );

      // 3) Per-schema maxBodyBytes yields 413 even inside global 10MB limit
      final hugeRes = await server.send(
        'POST',
        '/posts',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'description': 'x' * 300}),
      );
      expect(hugeRes.statusCode, HttpStatus.requestEntityTooLarge);

      // 4) Valid request with fields named `description` and `tags`
      final ok = await server.send(
        'POST',
        '/posts',
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'description': 'hello world',
          'tags': ['tech'],
          'minScore': 1,
          'maxScore': 5,
        }),
      );
      expect(ok.statusCode, HttpStatus.ok);
      expect(ok.json, {
        'description': 'hello world',
        'tags': ['tech'],
      });
    });
  });
}
