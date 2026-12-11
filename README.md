# lite_server

Lightweight, hardened `HttpServer` wrapper for Dart with method-aware routing, nested controllers, typed request schemas, static file serving, and opt-in OpenAPI / Scalar docs.

## Install

```yaml
dependencies:
  lite_server: ^0.7.2
```

## Request Pipeline

```text
HttpRequest
  -> Concurrency cap (503) -> URI length (414) -> Content-Length (413)
  -> Global HttpControllers (SecurityHeaders, Logger, CORS, CSRF, ...)
  -> Route match: Literal -> Dynamic (<param>) -> Static mount (longest prefix)
     -> No match: 405 (with Allow) | onRouteNotFound | 404
  -> Inherited Route HttpControllers
  -> Optional HttpSchema validation (skipped when route has no schema)
  -> Route Handler (HttpRequest, HttpRoutePayload[, Schema])
  -> Error mapping: 408 timeout | 413 too large | 400 validation/bad request | onError | 500
```

## Quick Start

```dart
import 'dart:io';
import 'dart:isolate';

import 'package:lite_server/lite_server.dart';

class UpdateUserSchema extends HttpSchema {
  final HttpField<int> id = HttpField.integer('id', source: FieldSource.path, min: 1);
  final HttpField<bool> notify = HttpField.boolean('notify', source: FieldSource.query, required: false, defaultValue: false);
  final HttpField<String> email = HttpField.string('email', maxLength: 120);
  final HttpField<String> description = HttpField.string('description', minLength: 3, required: false);

  @override
  int get maxBodyBytes => 64 * 1024;

  @override
  HttpSchemaMeta get meta => const HttpSchemaMeta(
        summary: 'Update user',
        tags: ['users'],
      );

  @override
  List<HttpField<Object?>> get fields => [id, notify, email, description];
}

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
          HttpRoute.typedPost<UpdateUserSchema>(
            path: 'users/<id>',
            schema: UpdateUserSchema.new,
            handler: (req, payload, input) => req.response.json({
              'id': input.id.value,
              'email': input.email.value,
              'notify': input.notify.value,
              'user': payload.extra<String>('user'),
            }),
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
      const SecurityHeadersController(hstsMaxAge: Duration(days: 365)),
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
| `routes` | `const []` | Route tree (`HttpRoute`, `HttpRoute.group`, `HttpRoute.at`, `HttpStaticRoute`) |
| `maxRequestSize` | `10MB` | Global body ceiling enforced on `Content-Length` and stream reads (`413`) |
| `maxUriLength` | `8KB` | Max URI length before routing (`414`) |
| `maxConcurrentRequests` | `null` | Per-isolate active request cap; excess receives `503` |
| `requestTimeout` | `30s` | Per-request timeout (`408`); `null` disables timeout (e.g. SSE) |
| `onRouteNotFound` | `null` | Custom `404` handler (overrides `errorHandler` for 404) |
| `errorHandler` | `null` | Unified `HttpErrorHandler` (`(req, HttpError)`) for all framework errors (`400`/`404`/`405`/`413`/`414`/`500`/`503`) and thrown `HttpError`s |
| `onError` | `null` | Async `HttpErrorCallback` for unhandled `500` errors (overrides `errorHandler` for 500) |

- `listen(HttpServer, {controllers, onError, logStartup = true})` returns `StreamSubscription<HttpRequest>`.
- `close({drainTimeout = 10s, closeHttpServers = true})` stops accepting requests and drains in-flight requests gracefully.
- Introspection: `registeredPaths`, `routesInfo`, `activeRequests`.
- Startup checks throw `ArgumentError`/`RangeError` on duplicate routes (including `/user/<id>` vs `/user/<name>`), invalid limits, duplicate schema fields, or mismatched `FieldSource.path` names.

### Routing

- Constructors: `HttpRoute`, `HttpRoute.group`, `.get`, `.post`, `.put`, `.patch`, `.delete`, `.head`, `.options`, `.all`.
- Typed schema shorthands: `HttpRoute.typed`, `.typedGet`, `.typedPost`, `.typedPut`, `.typedPatch`, `.typedDelete`.
- Fluent cascade groups: `HttpRoute.at(path, {controllers})` (`HttpRouteGroup`) attaches multiple methods and nested `..group(...)` trees directly with Dart cascades without repeating `path`:
  ```dart
  HttpRoute.at('/services', controllers: [adminAuth, csrf, jsonOnly])
    ..get(_list)
    ..typedPost(CreateServiceSchema.new, _create)
    ..group('<id>', (r) => r
      ..typedGet(ServiceIdSchema.new, _get)
      ..typed(const {'PUT', 'PATCH'}, ServiceIdSchema.new, _update)
      ..typedDelete(ServiceIdSchema.new, _delete)
      ..post(_start, path: 'start'),
    )
  ```
- Per-route overrides: `maxRequestSize` and `requestTimeout` (use `HttpRoute.noTimeout` for SSE / long streams).
- Top-level paths start with `/`; nested child paths do not (`path: ''` inside `HttpRoute.group` for index routes). Trailing slashes are normalized.
- `HEAD` requests automatically fall back to matching `GET` routes when no explicit `HEAD` route is registered.
- Placeholders (`<id>`) match one segment, percent-decode into `payload.parameter('id')`, and are inherited by nested routes (`/user/<id>/detail`).
- `controllers` are inherited by all nested routes; `schema` applies only to the route it is attached to.

### Typed Request Schema (`HttpSchema`)

Optional per-route validation. Routes without `schema` accept any payload; routes with `schema` instantiate a fresh schema per request (`MySchema.new`) for concurrency safety.

- **Fields:** `HttpField.string` (supports `trim`, `nonBlank`), `.integer`, `.number`, `.boolean`, `.list<E>`, `.object` — scalar fields support `emptyAsNull` (e.g. `?limit=`), and all fields support `errorMessage` and `validator: (T v) => T?`.
- **Sources:** `FieldSource.body` (default), `FieldSource.query`, `FieldSource.header`, `FieldSource.path`.
- **Hooks:**
  - `int? get maxBodyBytes => null` — per-route body byte limit (`413`, capped by `LiteServer.maxRequestSize`).
  - `bool get allowUnknownBodyFields => false` — reject unexpected JSON keys (`400`).
  - `bool get useSchemaError => true` — `false` returns a bare empty `400`.
  - `HttpSchemaMeta get meta` — OpenAPI metadata (`summary`, `description`, `tags`, `hidden`), separated so domain fields named `description`/`tags` never collide.
  - `FutureOr<void> validate(List<String> errors)` — cross-field validation hook run after field checks pass.
  - `FutureOr<void> onValidationError(HttpRequest, List<String>)` — override to customize error status/format.

### Unified Error Handling (`errorHandler` & `HttpError`)

Configure one `errorHandler` on `LiteServer` to format every framework error (`400`, `404`, `405`, `413`, `414`, `500`, `503`) and any `HttpError` thrown inside handlers into your own envelope:

```dart
final app = LiteServer(
  errorHandler: (req, err) => req.response.json(
    {
      'ok': false,
      'code': err.code,
      'message': err.message,
      if (err.details.isNotEmpty) 'details': err.details,
    },
    code: err.statusCode,
  ),
  routes: [
    HttpRoute.get(
      path: '/items/<id>',
      handler: (req, payload) {
        throw const HttpError.notFound('Item not found');
      },
    ),
  ],
);
```

- Built-in factories: `HttpError.badRequest`, `.unauthorized`, `.forbidden`, `.notFound`, `.conflict`, `.tooManyRequests`, or `HttpError(statusCode, message, code: ...)`.
- Unhandled `500` exceptions log the real error/stack trace via `LoggerController.onError` while `errorHandler` receives a safe generic `'Internal server error'` message (`cause` holds the original error).

### `HttpStaticRoute`

| Option | Default | Description |
| --- | --- | --- |
| `path` | required | Mount prefix |
| `directoryPath` | required | Local directory to serve |
| `methods` | `{'GET', 'HEAD'}` | Allowed HTTP methods |
| `defaultDocument` | `null` | Index file for directory requests (e.g. `'index.html'`) |
| `listDirectory` | `false` | Render HTML directory listing (escaped, CSP-protected, hides dotfiles & escaping symlinks) |
| `serveDotfiles` | `false` | Blocks `.env`, `.git/...`, and any dot-prefixed segment |
| `allowedExtensions` | `const {}` | Extension allowlist (case-insensitive, dot optional) |
| `cacheControl` | `null` | Optional `Cache-Control` header value |

Supports `ETag` / `If-None-Match` and `Last-Modified` / `If-Modified-Since` (`304`), `X-Content-Type-Options: nosniff`, streaming I/O, symlink containment, and unified `errorHandler` errors.

### Built-in Controllers

| Controller | Purpose | Key Options |
| --- | --- | --- |
| `SecurityHeadersController` | Defensive headers (`nosniff`, `X-Frame-Options`, `Referrer-Policy`, `COOP`, optional `CSP`/`HSTS`), strips `Server` & `X-XSS-Protection` | `frameOptions`, `contentSecurityPolicy`, `hstsMaxAge`, `removeServerHeader` |
| `CorsOriginController` | Strict CORS + preflight (`allowCredentials` defaults to `false`; rejects `*` + credentials and `Origin: null`; emits `Vary: Origin` on allowlisted configs) | `allowedOrigins`, `originValidator`, `allowedMethods`, `allowedHeaders`, `allowCredentials`, `maxAge`, `exposeHeaders` |
| `CsrfController` | Stateless CSRF guard for unsafe methods (`Sec-Fetch-Site` + `Origin`/`Referer` vs `Host`, rejects duplicate security headers) | `trustedOrigins`, `originValidator`, `safeMethods`, `allowMissingOrigin`, `onRejected` |
| `JsonContentTypeController` | Enforces `application/json` (or `+json`) on mutating requests (`415` via `errorHandler`) | `methods`, `allowMultipart`, `allowEmptyBody`, `excludePaths` |
| `RequestIdController` | Attaches sanitized `X-Request-Id` (`request.requestId`), echoes on response, and correlates logs | `headerName`, `trustIncoming`, `generator` |
| `RateLimitController` | Bounded per-isolate fixed-window limiter (`429` + `Retry-After` + `X-RateLimit-*`) | `maxRequests`, `window`, `maxEntries`, `trustedProxies`, `keyExtractor`, `excludePaths` |
| `LoggerController` | Sanitized logs (CRLF + ANSI strip), omits query strings by default, ISO daily files (`YYYY-MM-DD.log`) with size rotation | `level`, `path`, `printLogs`, `onLog`, `trustedProxies`, `includeQuery`, `skipPaths`, `maxFileSize` |

### Auto OpenAPI / Scalar Docs (Opt-in)

Separate export (`package:lite_server/docs.dart`) scanning `LiteServer.routesInfo` and attached `HttpSchema` definitions. Mount only in dev or behind an auth controller.

```dart
import 'package:lite_server/docs.dart';

app.listen(
  server,
  controllers: [
    DocsController(app, path: '/docs', title: 'My API'),
  ],
);
// GET /docs              -> Scalar UI (with scoped CSP)
// GET /docs/openapi.json -> OpenAPI 3.1 JSON
```

### Custom Controller

```dart
class AuthController extends HttpController {
  @override
  Future<HttpControllerBehavior> onRequest(HttpRequest request) async {
    final values = request.headers[HttpHeaders.authorizationHeader];
    if (values == null || values.length != 1) {
      await request.response.unauthorized(message: 'Missing token');
      return const HttpControllerBehavior.revoke();
    }
    return const HttpControllerBehavior.next(extra: {'user': 'alice'});
  }
}
```

### Request & Response Helpers

- **Request:** `readBodyAsBytes({maxSize})`, `readBodyAsString([encoding, maxSize])`, `readBodyAsJson<T>({maxSize})` (`400` on invalid JSON), `readBodyAsForm({maxSize})`, `isMultipart`, `multipartData({maxSize, maxParts, maxHeaderBytes})`, `clientIp({trustedProxies})`, `requestId`.
- **Multipart (`HttpMultiPartData`):** `name`, `filename`, `safeFilename`, `contentType`, `isFile`, `bytes`, `text([encoding])`.
- **Response:** `ok()`, `created()`, `noContent()`, `json()`, `text()`, `html()`, `file()`, `sse()` (`HttpSseChannel`), `status()`, `badRequest()`, `unauthorized()`, `forbidden()`, `notFound()`, `methodNotAllowed()`, `internalServerError()`.
