# lite_server

Lightweight, hardened `HttpServer` wrapper for Dart with method-aware routing, nested controllers, static file serving, and built-in security defaults.

## Install

```yaml
dependencies:
  lite_server: ^0.5.1
```

## Request Pipeline

```text
HttpRequest
  -> Concurrency limit (503) -> URI length check (414) -> Content-Length check (413)
  -> Global HttpControllers (SecurityHeaders, Logger, CORS, CSRF, ...)
  -> Route match: Literal -> Dynamic (<param>) -> Static mount (longest prefix)
     -> No match: 405 (with Allow) | onRouteNotFound | 404
  -> Inherited Route HttpControllers
  -> Optional HttpSchema validation (400 JSON on error; skipped if no schema)
  -> Route Handler (HttpRequest, HttpRoutePayload)
  -> Error mapping: 408 timeout | 413 too large | 400 bad request | onError | 500
```

## Quick Start

```dart
import 'dart:io';
import 'dart:isolate';

import 'package:lite_server/lite_server.dart';

Future<void> main() async {
  final app = LiteServer(
    maxRequestSize: 5 * 1024 * 1024,
    maxUriLength: 8 * 1024,
    maxConcurrentRequests: 1000,
    requestTimeout: const Duration(seconds: 30),
    routes: [
      HttpRoute.get(
        path: '/health',
        handler: (req, _) => req.response.json({'ok': true}),
      ),
      HttpRoute.group(
        path: '/api',
        controllers: [AuthController()],
        routes: [
          HttpRoute.get(
            path: 'users/<id>',
            handler: (req, payload) => req.response.json({
              'id': payload.parameter('id'),
              'user': payload.extra<String>('user'),
            }),
          ),
          HttpRoute.post(
            path: 'users/<id>',
            handler: (req, payload) async {
              final body = await req.readBodyAsJson<Map<String, Object?>>();
              await req.response.json({'id': payload.parameter('id'), ...body});
            },
          ),
          HttpRoute.post(
            path: 'upload',
            handler: (req, _) async {
              await for (final part in req.multipartData(maxParts: 20)) {
                if (part.isFile) {
                  final name = part.safeFilename;
                  // Save using `name`, never raw `part.filename`.
                }
              }
              await req.response.noContent();
            },
          ),
        ],
      ),
      HttpStaticRoute(
        path: '/assets',
        directoryPath: 'public',
        allowedExtensions: const {'png', 'jpg', 'css', 'js'},
        cacheControl: 'public, max-age=3600',
      ),
    ],
  );

  for (var i = 0; i < Platform.numberOfProcessors - 1; i++) {
    await Isolate.spawn(_serve, app);
  }
  await _serve(app);
}

Future<void> _serve(LiteServer app) async {
  final server = await HttpServer.bind(
    InternetAddress.anyIPv4,
    8080,
    shared: true,
  )..autoCompress = true;

  app.listen(
    server,
    controllers: [
      const SecurityHeadersController(
        hstsMaxAge: Duration(days: 365),
      ),
      LoggerController(
        level: LogLevel.errors,
        trustedProxies: const {'127.0.0.1'},
        skipPaths: const {'/health'},
      ),
      CorsOriginController(
        allowedOrigins: const {'https://app.example.com'},
        allowCredentials: true,
      ),
      CsrfController(
        trustedOrigins: const {'https://app.example.com'},
      ),
    ],
  );
}
```

## API Reference

### `LiteServer`

| Option | Default | Description |
| --- | --- | --- |
| `routes` | `const []` | Route tree (`HttpRoute`, `HttpRoute.group`, `HttpStaticRoute`) |
| `maxRequestSize` | `10MB` | Body byte limit enforced on `Content-Length` and stream reads (`413`) |
| `maxUriLength` | `8KB` | Max URI length before routing (`414`) |
| `maxConcurrentRequests` | `null` | Per-isolate active request cap; excess gets `503` |
| `requestTimeout` | `30s` | Per-request timeout (`408`); `null` disables timeout (e.g. SSE) |
| `onRouteNotFound` | `null` | Custom `404` handler |
| `onError` | `null` | Async `HttpErrorCallback` for unhandled `500` errors |

- `listen(HttpServer, {controllers, onError, logStartup = true})` returns `StreamSubscription<HttpRequest>`.
- Duplicate path+method definitions (including structurally identical placeholders like `/user/<id>` and `/user/<name>`) throw `ArgumentError` at startup.

### Routing

- Constructors: `HttpRoute`, `HttpRoute.group`, `.get`, `.post`, `.put`, `.patch`, `.delete`, `.head`, `.options`, `.all`.
- Top-level paths start with `/`; nested child paths do not. Trailing slashes are normalized.
- Placeholders (`<id>`) match a single path segment and percent-decode values into `payload.parameter('id')`.
- Route-level `controllers` run in order and are inherited by all nested routes.

### `HttpStaticRoute`

| Option | Default | Description |
| --- | --- | --- |
| `path` | required | Mount prefix |
| `directoryPath` | required | Local directory to serve |
| `methods` | `{'GET', 'HEAD'}` | Allowed HTTP methods |
| `defaultDocument` | `null` | Index file for directory requests (e.g. `'index.html'`) |
| `listDirectory` | `false` | Render HTML directory listing (escaped, CSP-protected) |
| `serveDotfiles` | `false` | Block `.env`, `.git/...`, and any dot-prefixed segment when `false` |
| `allowedExtensions` | `const {}` | Extension allowlist (case-insensitive, dot optional) |
| `cacheControl` | `null` | Optional `Cache-Control` header value |

Supports `Last-Modified` / `If-Modified-Since` (`304`), `X-Content-Type-Options: nosniff`, streaming I/O, and symlink containment checks on both files and listed directories.

### Built-in Controllers

| Controller | Purpose | Key Options |
| --- | --- | --- |
| `SecurityHeadersController` | Defensive headers (`nosniff`, `X-Frame-Options`, `Referrer-Policy`, `COOP`, optional `CSP`/`HSTS`), strips `Server` & `X-XSS-Protection` | `frameOptions`, `contentSecurityPolicy`, `hstsMaxAge`, `removeServerHeader` |
| `CorsOriginController` | Strict CORS + preflight handling (`allowCredentials` defaults to `false`; rejects `*` + `allowCredentials: true` and `Origin: null`) | `allowedOrigins`, `allowedMethods`, `allowedHeaders`, `allowCredentials`, `maxAge`, `exposeHeaders` |
| `CsrfController` | Stateless CSRF guard for unsafe methods using `Sec-Fetch-Site` + `Origin`/`Referer` vs `Host` | `trustedOrigins`, `safeMethods`, `allowMissingOrigin`, `onRejected` |
| `LoggerController` | Sanitized request/error logs (strips CRLF & ANSI), omits query strings by default, ISO daily files (`YYYY-MM-DD.log`) with size rotation | `level`, `path`, `printLogs`, `onLog`, `trustedProxies`, `includeQuery`, `skipPaths`, `maxFileSize` |

### Typed Request Schema (`HttpSchema`)

Optional per-route validation. Routes without `schema` accept any payload; routes with `schema` enforce types, constraints, and reject unknown body keys (`400` JSON) before the handler runs.

```dart
class CreateUserSchema extends HttpSchema {
  final notify = HttpField.boolean('notify', source: FieldSource.query, required: false);
  final email = HttpField.string('email', maxLength: 120);
  final age = HttpField.integer('age', min: 18, max: 120);

  @override
  List<HttpField<Object?>> get fields => [notify, email, age];
}

// Pass the factory tear-off (CreateUserSchema.new) for per-request isolation:
HttpRoute.typed<CreateUserSchema>(
  path: '/users',
  methods: const {'POST'},
  schema: CreateUserSchema.new,
  handler: (req, payload, input) => req.response.json({
    'email': input.email.value,
    'age': input.age.value,
    'notify': input.notify.valueOrNull,
  }),
);
```

- Supported fields: `HttpField.string`, `.integer`, `.number`, `.boolean`, `.list<E>`, `.object` (all support `validator: (v) => ...` — returning non-null sets the value, returning `null` rejects with `400`).
- Sources: `FieldSource.body` (default), `FieldSource.query`, `FieldSource.header`, `FieldSource.path` (validates & types `<param>` segments, including inherited parent path params).
- Schema hooks: `allowUnknownBodyFields` (default `false`), `useSchemaError` (default `true`; set `false` for bare empty `400`), and `onValidationError(request, errors)` for custom error responses.

### Auto OpenAPI / Scalar Docs (Opt-in)

Separate export (`package:lite_server/docs.dart`) that scans `LiteServer.routesInfo` and attached `HttpSchema` definitions with zero manual annotations. Mount only in dev or behind an auth controller.

```dart
import 'package:lite_server/docs.dart';

app.listen(
  server,
  controllers: [
    DocsController(app, path: '/docs', title: 'My API'),
  ],
);
// GET /docs              -> Scalar UI
// GET /docs/openapi.json -> OpenAPI 3.1 JSON
```

### Custom Controller

```dart
class AuthController extends HttpController {
  @override
  Future<HttpControllerBehavior> onRequest(HttpRequest request) async {
    final token = request.headers.value(HttpHeaders.authorizationHeader);
    if (token == null) {
      await request.response.unauthorized(message: 'Missing token');
      return const HttpControllerBehavior.revoke();
    }
    return const HttpControllerBehavior.next(extra: {'user': 'alice'});
  }
}
```

### Request & Response Helpers

- **Request:** `readBodyAsBytes({maxSize})`, `readBodyAsString([encoding, maxSize])`, `readBodyAsJson<T>({maxSize})` (`400` on invalid JSON), `isMultipart`, `multipartData({maxSize, maxParts, maxHeaderBytes})`, `clientIp({trustedProxies})`.
- **Multipart (`HttpMultiPartData`):** `name`, `filename`, `safeFilename`, `contentType`, `isFile`, `bytes`, `text([encoding])`.
- **Response:** `ok()`, `created()`, `noContent()`, `json()`, `text()`, `html()`, `file()`, `status()`, `badRequest()`, `unauthorized()`, `forbidden()`, `notFound()`, `methodNotAllowed()`, `internalServerError()`.
