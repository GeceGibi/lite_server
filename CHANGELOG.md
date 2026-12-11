# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.7.2] - 2026-12-11

### Added

- `HttpRoute.at(path, {controllers})` (`HttpRouteGroup`) for building
  multi-method routes and nested groups via Dart cascades (`..get`, `..post`,
  `..route`, `..typedGet`, `..typed`, `..group`, `..add`, `..addAll`) while
  keeping `required path` compile-time safety on `HttpRoute` constructors.
- Public `HttpRouteHandler` and `HttpTypedRouteHandler<S>` typedefs.

### Fixed

- Fixed IPv6 host bracket formatting in `Origin`/`Host` matching so IPv6
  origins (`http://[::1]:8080`) work accurately in `CorsOriginController` and
  `CsrfController`.
- Enforced strict RFC 6454 `Origin` parsing (rejecting userinfo, path, query,
  and fragment components) in `CorsOriginController` and `CsrfController`.
- `HttpStaticRoute` now evaluates multiple `If-None-Match` headers per RFC 9110
  instead of falling back to `If-Modified-Since`.
- `LoggerController.skipPaths` now normalizes trailing/duplicate slashes,
  matching `RateLimitController` and `JsonContentTypeController`.
- `RateLimitController` now rejects sub-millisecond `window` values (`< 1ms`)
  at construction time instead of silently failing to rate limit.
- `DocsController` now collapses repeated slashes when matching its base and
  spec paths.

## [0.7.1] - 2026-12-11

### Added

- Automatic `HEAD` fallback to matching `GET` routes (and `HEAD` advertised in
  `405 Allow` headers when `GET` is registered).
- `RequestIdController` and `request.requestId` correlation (automatically
  included in `LoggerController` request/error logs).
- Bounded in-memory `RateLimitController` (`429`, `Retry-After`,
  `X-RateLimit-*`, `maxEntries`, `keyExtractor`, `excludePaths`).
- `HttpResponse.sse()` (`HttpSseChannel`) for Server-Sent Events with
  `no-cache`, `X-Accel-Buffering: no`, `sendEvent`, `sendJson`, `sendComment`,
  and disconnect detection.
- `HttpRequest.readBodyAsForm()` for `application/x-www-form-urlencoded` bodies.

### Fixed

- `JsonContentTypeController` now rejects an explicit wrong `Content-Type`
  (e.g. `text/plain`) with `415` even when the body is empty; empty bodies pass
  only when `Content-Type` is omitted.
- `HttpStaticRoute` now includes `Cache-Control` on `304 Not Modified` responses.

## [0.7.0] - 2026-12-11

### Added

- Route-level `maxRequestSize` and `requestTimeout` overrides on `HttpRoute`
  and `HttpRoute.typed*` (use `HttpRoute.noTimeout` for SSE/streaming).
- `JsonContentTypeController` enforcing `application/json` (`415`) on mutating
  requests (`allowMultipart`, `allowEmptyBody`, `excludePaths`).
- Dynamic `originValidator` callback on `CsrfController` and
  `CorsOriginController`.
- `HttpField` options: `trim`, `nonBlank` (`string`), and `emptyAsNull`
  (scalar `query`/`header`/`path` fields).
- `LiteServer.close({drainTimeout, closeHttpServers})` for graceful request
  draining on shutdown.
- `HttpError.stackTrace`, `.methodNotAllowed`, and `.unsupportedMediaType`.
- Weak `ETag` / `If-None-Match` (`304`) support on `HttpStaticRoute`.
- Tested & documented index route (`path: ''`) support inside `HttpRoute.group`.

### Changed

- `CorsOriginController`, `CsrfController`, and `HttpStaticRoute` error
  responses now throw `HttpError` so they flow uniformly through
  `LiteServer.errorHandler`.
- `413` `Content-Length` check now runs after global controllers so
  `SecurityHeaders` and `CORS` headers are attached before returning `413`.

## [0.6.1] - 2026-12-11

### Added

- Unified `HttpError` base exception (`statusCode`, `message`, `code`,
  `details`, `cause`) with convenience constructors (`.badRequest`,
  `.unauthorized`, `.forbidden`, `.notFound`, `.conflict`, `.tooManyRequests`)
  extended by `HttpBadRequestException`, `HttpValidationException`,
  `HttpMultipartException`, and `HttpRequestTooLargeException`.
- `LiteServer.errorHandler` (`HttpErrorHandler`) to format every framework
  error (`400`, `404`, `405`, `413`, `414`, `500`, `503`) and any thrown
  `HttpError` in one place without leaking internal `500` exception messages.

### Refactored

- Split controllers (`cors`, `csrf`, `logger`, `security_headers`) and
  `HttpStaticRoute` into focused part files; simplified `LiteServer` dispatch/error
  handling, `HttpField` parsers, and `DocsController` response helper.

## [0.6.0] - 2026-12-11

### Breaking Changes

- Moved `HttpSchema` OpenAPI metadata (`summary`, `description`, `tags`,
  `hidden`) under `HttpSchemaMeta get meta` so domain fields named
  `description`, `tags`, `summary`, or `hidden` never collide.

### Security & Hardening

- Added `HttpSchema.maxBodyBytes` for per-route JSON body byte ceilings (`413`),
  capped by `LiteServer.maxRequestSize` on both `Content-Length` and chunked
  streams.
- Capped collected schema validation errors at 32 to prevent `400` response
  amplification on payloads with thousands of invalid keys/items.
- Startup validation now rejects missing `FieldSource.path` parameters,
  duplicate `(source, name)` fields, non-scalar path field types
  (`array`/`object`), and invalid `maxBodyBytes <= 0` with
  `ArgumentError`/`RangeError`.

### Added

- `FieldSource.path` for `HttpField` / `HttpSchema` to validate and type-parse
  route path parameters (including inherited parent `<param>` segments on nested
  routes).
- `HttpSchema.validate(List<String> errors)` cross-field validation hook.
- `HttpRoute.typedGet`, `.typedPost`, `.typedPut`, `.typedPatch`, and
  `.typedDelete` shorthands.
- `OpenApiGenerator` reflects `FieldSource.path` types, constraints, and
  descriptions directly on OpenAPI path parameters.

### Changed

- `HttpField.errorMessage` now applies to all built-in type/constraint checks
  (including required/duplicate header/nested checks) as well as custom
  `validator` failures.
- Body-free `HttpSchema` routes (`path`/`query`/`header` only) run synchronously
  with zero `Future` or body-list allocation.

## [0.5.0] - 2026-12-11

### Breaking Changes

- `CorsOriginController.allowCredentials` now defaults to `false` (was `true`)
  and throws `ArgumentError` when combined with `'*'` in `allowedOrigins` to
  prevent arbitrary origin reflection with credentials.
- `LiteServerLogger` filenames now use chronological ISO dates (`YYYY-MM-DD.log`).
- `HttpStaticRoute` blocks dotfiles (e.g. `.env`, `.git/...`) by default; pass
  `serveDotfiles: true` to opt in.
- Malformed JSON (`readBodyAsJson`) and invalid multipart payloads
  (`HttpMultipartException`) now throw `HttpBadRequestException` (`400`) instead
  of `500`.

### Security

- Added `CsrfController` for stateless Fetch Metadata (`Sec-Fetch-Site`) and
  `Origin`/`Referer` CSRF protection on state-changing requests (including
  TLS-terminated proxy `Host` matching and duplicate header rejection).
- Added `SecurityHeadersController` for modern defensive headers (`nosniff`,
  `X-Frame-Options`, `Referrer-Policy`, `COOP`, optional `CSP`/`HSTS`).
- Fixed symlink directory escape when `HttpStaticRoute.listDirectory` is `true`,
  hid escaping symlinks from listings, and added CSP + `nosniff` headers.
- Hardened `CorsOriginController`: rejects `Origin: null` under `*`, emits
  `Vary: Origin` on every response when allowlisted, allows `HEAD` by default,
  rejects disallowed preflights with `403`, and lets non-CORS `OPTIONS` reach
  route handlers.
- Hardened `multipartData()` with raw stream byte limits, backpressure,
  `maxParts`, `maxHeaderBytes`, `HttpMultiPartData.safeFilename`, and guarded
  `package:mime` error trapping so malformed uploads return `400` instead of
  crashing the isolate.
- Replaced all `HttpHeaders.value(...)` lookups so duplicate headers (e.g.
  multi-proxy `X-Forwarded-For`, duplicate `Origin`/`User-Agent`) never trigger
  `500` errors.
- Sanitized log output (CRLF + ANSI escape stripping) on both stdout and file
  sinks; omitted query strings from logs by default (`includeQuery: false`).
- Hardened route regex compilation against overlapping-delimiter ReDoS, added
  `maxUriLength` (`414`), `maxConcurrentRequests` (`503`), and `Connection:
  close` on early `408`/`413`/`414`/`503` rejections.

### Fixed

- Timeout callback now closes the response even when headers are already sent.
- `HttpErrorCallback` returns `FutureOr<void>` and is awaited; `timedOut`, `413`,
  and `400` responses are handled before custom `onError`.
- Duplicate dynamic routes with different parameter names (e.g. `/user/<id>` and
  `/user/<name>`) and invalid server limits (`<= 0`) are rejected at startup.
- Client disconnects during file streaming (`IOException`) close quietly without
  polluting error logs.
- Removed per-write `flushSync()` and double-sanitization from
  `LiteServerLogger` (added `maxFileSize` rotation and leak-safe `close()`),
  pre-compiled `HttpStaticRoute` config, cached `HttpField` patterns, and made
  controller hot paths zero-allocation synchronous.

### Added

- Typed per-route request validation via `HttpSchema` and `HttpField` (`.string`,
  `.integer`, `.number`, `.boolean`, `.list`, `.object`) with `FieldSource`
  (`body`, `query`, `header`), custom `validator`, unknown-field rejection,
  `useSchemaError`, `onValidationError`, `HttpRoute.typed<S>`, and
  `HttpRoutePayload.schema<S>()`.
- Opt-in `package:lite_server/docs.dart` export with `OpenApiGenerator` and
  `DocsController` (auto-generated OpenAPI 3.1 JSON + Scalar UI with scoped CSP
  from `LiteServer.routesInfo`).
- `HttpRoute.group` for grouping nested routes without a dummy HTTP method.
- `HttpRequest.clientIp({trustedProxies})` and `LiteServer.registeredPaths` /
  `routesInfo` / `activeRequests`.
- `HttpResponse.created()` and `HttpResponse.noContent()`.
- `LoggerController.onLog`, `trustedProxies`, `includeQuery`, and `skipPaths`.
- `HttpStaticRoute.cacheControl` and `serveDotfiles`.
- Nullable `LiteServer.requestTimeout` (`null` disables timeout for streaming).

## [0.4.2] - 2026-10-15

### Added

- `HttpErrorCallback` typedef for server error handlers (`onError`, `listen`).
- Optional `maxSize` parameter to `HttpRequest.readBodyAsString()` to override the default request body size limit.

### Refactored

- Controller pipeline execution in `LiteServer` unified into a single helper (`_runControllers`).

## [0.4.1] - 2026-09-10

### Breaking Changes

- Route constructors take a named `path` argument instead of a positional one:
  `HttpRoute.get(path: '/users', ...)` and
  `HttpStaticRoute(path: '/assets', directoryPath: ...)`.

## [0.4.0] - 2026-09-04

### Breaking Changes

- Path parameters must be non-empty, so `/user/` no longer matches `/user/<id>`.
- Invalid route configuration throws `ArgumentError` instead of `Exception`.
  Registering the same path and method twice is rejected at startup.
- Static routes serve `GET` and `HEAD` by default (was `GET` only).

### Fixed

- Routes are keyed by path **and** method. `GET /user/<id>` and `POST /user/<id>`
  used to overwrite each other in the route map, leaving one unreachable behind
  a `405`.
- Request size limits are enforced while the body is read. A chunked request
  without `Content-Length` previously bypassed the limit entirely.
- Path parameters accept and decode percent-encoded values
  (`/user/John%20Doe` → `id: John Doe`).
- Literal characters in route paths are escaped (`/report.json` no longer
  matches `/reportxjson`).
- A path parameter can no longer capture across `/`.
- The request timeout timer is always cancelled (early returns previously
  leaked a timer that fired ~30s later).
- Errors raised after the response is closed no longer produce an unhandled
  asynchronous error while trying to send a `500`.
- `onError` passed to `listen` is used as a fallback error handler (it was
  accepted and ignored).
- Static routes only match the mount path and paths under it
  (`/imagesEVIL` no longer hits `/images`).
- Nested static routes no longer strip the wrong path prefix.
- Directory listings HTML-escape file names and hide dotfiles (e.g. `.env`).
- CORS: `Access-Control-Allow-Origin` echoes a single allowed origin, never
  pairs `*` with credentials, and sends `Vary: Origin` when the origin varies.
- Response messages are stripped of control characters (no status-line header
  injection).
- `status()` keeps a content type set earlier instead of clearing it.
- `LiteServerLogger` file handles are per-instance and roll over daily (they
  were static and shared across loggers).
- `LoggerController` does not create a log directory when nothing will be
  written.
- Multipart parts use `BytesBuilder` and stream as they arrive (no O(n²)
  rebuild per chunk).
- `content-disposition` splits on the first `=` only (file names with `=`
  survive).
- `isMultipart` checks the media type, not only a boundary parameter.
- Unknown MIME types serve as `application/octet-stream` instead of `500`.
- `analysis_options.yaml` lint disables moved to `analyzer: errors:` so they
  merge with the included rule set.

### Added

- `HttpRoute.put`, `.patch`, `.delete`, `.head`, and `.options`
- `HttpRoutePayload.path`, `.parameter()`, and `.extra<T>()`
- `readBodyAsBytes()`, `readBodyAsJson<T>()`
- `HttpMultiPartData.name`, `.filename`, `.contentType`, `.isFile`, and `.text()`
- `response.text()`, and optional `message` on error helpers
- `HttpRequestTooLargeException` and `HttpMultipartException`
- `LoggerController.printLogs` and `LiteServerLogger.close()`
- `405` responses include an `Allow` header
- Static routes honour `If-Modified-Since` / `Last-Modified` (`304`)
- Test suite for routing, request handling, static-file security, CORS,
  logging, and multipart parsing

### Changed

- Files are streamed instead of buffered in memory (`response.file()` and
  static routes).
- Route patterns are compiled once at startup.
- `listen` returns its `StreamSubscription` and accepts `logStartup`.
- Method matching is case-insensitive.
- Trailing slashes are ignored when matching.
- A `message` without a `body` is written as the response body.

## [0.3.0] - 2024-12-19

- Add request timeout protection (30s default)
- Add request size limits (10MB default)
- Add directory traversal attack prevention
- Add file extension restrictions for static routes
- Add forbidden response helper
- Optimize route matching performance
- Improve error handling and logging
- Update dependencies

## [0.2.4] - 2024-11-15

- Updated dependencies.
- Updated `response.ok()`

## [0.2.3] - 2024-10-20

- Fixed nested route multiple dynamic path parameter parse bug ex. `/<foo>/<bar>/<deep>/<path>/...`

## [0.2.1] - 2024-09-10

- Updated Readme.md

## [0.2.0] - 2024-08-25

- Updated `LoggerController` work logic;
- Relocated `LiteServer(controllers: [...])` => `LiteServer(...).listen(httpServer, controllers: [...])`

## [0.1.5] - 2024-07-15

- Updated `CorsOriginController` `OPTIONS` method response;

## [0.1.4] - 2024-06-30

- Updated LoggerController

## [0.1.3] - 2024-06-10

- Updated Request Logger
- Renamed `HttpService` to `HttpController` and update error handle logic
- Renamed `HttpServiceBehavior` to `HttpControllerBehavior`

## [0.1.2] - 2024-05-20

- Updated Example

## [0.1.1] - 2024-05-05

- Fixed typos
- Fixed minor issues

## [0.1.0] - 2024-04-15

- Fixed allowed methods check logic

## [0.0.9] - 2024-03-25

- Added missing `service` argument for `HttpStaticRoute`

## [0.0.8] - 2024-03-10

- Updated `CorsOriginService`

## [0.0.7] - 2024-02-20

- Fixed null-check issue.

## [0.0.6] - 2024-02-05

- Updated response helper extension methods. `Not need to call .close() anymore`
- Updated logger service

## [0.0.5] - 2024-01-15

- Renamed `HttpServiceBehavior.modeOn` => `HttpServiceBehavior.next`
- Renamed `HttpServiceBehavior.cutOff` => `HttpServiceBehavior.revoke`
- Updated helpers extensions

## [0.0.4] - 2024-01-05

- Updated Logger `printLogs` logic

## [0.0.3] - 2023-12-20

- Moved logging params to LoggerService
- Added `onError` handler to services
- HttpServices now return `HttpServiceBehavior`

## [0.0.2] - 2023-12-10

- Updated LiteServer initialize method

## [0.0.1] - 2023-12-01

- Initial version.
