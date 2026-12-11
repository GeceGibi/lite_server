part of 'lite_server.dart';

/// Per request body ceiling, published by [LiteServer] so the body readers can
/// enforce it without every handler having to pass it along.
final _maxBodySizes = Expando<int>('lite_server.maxRequestSize');

/// Per request correlation ID set by [RequestIdController].
final _requestIds = Expando<String>('lite_server.requestId');

extension HttpResponseHelpers on HttpResponse {
  /// Writes [body] with status [code] and closes the response.
  ///
  /// When [body] is omitted, [message] becomes the body as well: HTTP reason
  /// phrases are dropped by HTTP/2 and are invisible to most clients, so a
  /// message that only lives there would never be seen.
  Future<void> status(
    int code, {
    Object? body,
    String? message,
    ContentType? contentType,
  }) async {
    statusCode = code;

    if (contentType != null) {
      headers.contentType = contentType;
    }

    if (message != null) {
      final sanitized = _HttpUtils.sanitizeReasonPhrase(message);

      if (sanitized.isNotEmpty) {
        reasonPhrase = sanitized;
      }
    }

    final payload = body ?? message;

    if (payload != null) {
      if (contentType == null && headers.contentType == null) {
        headers.contentType = ContentType.text;
      }

      if (payload is String) {
        final encoded = utf8.encode(payload);
        if (headers.contentLength == -1) {
          headers.contentLength = encoded.length;
        }
        add(encoded);
      } else {
        write(payload);
      }
    }

    await close();
  }

  Future<void> ok({
    Object? body,
    String? message,
    ContentType? contentType,
  }) async {
    await status(
      HttpStatus.ok,
      body: body,
      message: message,
      contentType: contentType,
    );
  }

  Future<void> created({
    Object? body,
    String? message,
    ContentType? contentType,
  }) async {
    await status(
      HttpStatus.created,
      body: body,
      message: message,
      contentType: contentType,
    );
  }

  Future<void> noContent() async {
    statusCode = HttpStatus.noContent;
    await close();
  }

  /// Encodes [data] as JSON and closes the response.
  Future<void> json<T>(T data, {int code = HttpStatus.ok}) async {
    final encoded = utf8.encode(jsonEncode(data));

    statusCode = code;
    headers
      ..contentType = ContentType.json
      ..contentLength = encoded.length;

    add(encoded);

    await close();
  }

  Future<void> html(String data) {
    return ok(body: data, contentType: ContentType.html);
  }

  Future<void> text(String data, {int code = HttpStatus.ok}) {
    return status(code, body: data, contentType: ContentType.text);
  }

  Future<void> unauthorized({String? message}) async {
    await status(HttpStatus.unauthorized, message: message);
  }

  Future<void> forbidden({String? message}) async {
    await status(HttpStatus.forbidden, message: message);
  }

  Future<void> notFound({String? message}) async {
    await status(HttpStatus.notFound, message: message);
  }

  Future<void> methodNotAllowed({String? message}) async {
    await status(HttpStatus.methodNotAllowed, message: message);
  }

  Future<void> internalServerError({String? message}) async {
    await status(HttpStatus.internalServerError, message: message);
  }

  Future<void> badRequest([String? message]) async {
    await status(HttpStatus.badRequest, message: message);
  }

  /// Streams the file at [path] to the client without buffering it in memory.
  ///
  /// Callers must never pass untrusted user input directly as [path]; use
  /// [HttpStaticRoute] for serving user-addressed files.
  Future<void> file(String path, {String? mimeType}) async {
    final target = File(path);
    final stat = target.statSync();

    if (stat.type != FileSystemEntityType.file) {
      await notFound(message: 'File not found');
      return;
    }

    headers
      ..contentType = _HttpUtils.contentTypeFor(path, mimeType)
      ..contentLength = stat.size
      ..set('X-Content-Type-Options', 'nosniff');

    try {
      await target.openRead().pipe(this);
    } on IOException {
      close().ignore();
    }
  }

  /// Configures this response for Server-Sent Events (`text/event-stream`,
  /// `Cache-Control: no-cache`, `X-Accel-Buffering: no`, `bufferOutput: false`)
  /// and returns an [HttpSseChannel] for sending events.
  HttpSseChannel sse({Map<String, String> headers = const {}}) {
    statusCode = HttpStatus.ok;
    bufferOutput = false;
    this.headers
      ..contentType = ContentType('text', 'event-stream', charset: 'utf-8')
      ..set(HttpHeaders.cacheControlHeader, 'no-cache, no-transform')
      ..set(HttpHeaders.connectionHeader, 'keep-alive')
      ..set('X-Accel-Buffering', 'no');

    headers.forEach(this.headers.set);

    return HttpSseChannel._(this);
  }
}

extension HttpRequestHelpers on HttpRequest {
  /// Body ceiling for this request, taken from
  /// [LiteServer.maxRequestSize] when the request is served by a [LiteServer].
  int get maxBodySize =>
      _maxBodySizes[this] ?? LiteServer.defaultMaxRequestSize;

  /// Request correlation ID populated by [RequestIdController], or `null`.
  String? get requestId => _requestIds[this];

  /// Resolves the client IP address, trusting forwarded headers only when the
  /// direct peer address is listed in [trustedProxies] (or `{'*'}`).
  String clientIp({Set<String> trustedProxies = const {}}) {
    return _HttpUtils.clientIp(this, trustedProxies: trustedProxies);
  }

  /// Buffers the whole body.
  ///
  /// Throws [HttpRequestTooLargeException] as soon as the limit is passed, so
  /// a body that lies about (or omits) its `Content-Length` cannot exhaust
  /// memory. [LiteServer] turns that into a `413` response.
  Future<Uint8List> readBodyAsBytes({int? maxSize}) async {
    final limit = maxSize ?? maxBodySize;
    final builder = BytesBuilder(copy: false);

    await for (final chunk in this) {
      if (builder.length + chunk.length > limit) {
        throw HttpRequestTooLargeException(limit);
      }

      builder.add(chunk);
    }

    return builder.takeBytes();
  }

  /// Buffers the whole body and decodes it as text.
  ///
  /// [maxSize] overrides [maxBodySize] for this call. Throws
  /// [HttpBadRequestException] (`400`) when the bytes are not valid for
  /// [encoding].
  Future<String> readBodyAsString([Encoding? encoding, int? maxSize]) async {
    final bytes = await readBodyAsBytes(maxSize: maxSize);
    try {
      return (encoding ?? utf8).decode(bytes);
    } on FormatException {
      throw const HttpBadRequestException('Invalid request body encoding');
    }
  }

  /// Reads the body and decodes it as JSON.
  ///
  /// Throws [HttpBadRequestException] (answered with `400`) when the payload
  /// is not valid UTF-8/JSON or does not match [T].
  Future<T> readBodyAsJson<T>({int? maxSize}) async {
    final body = await readBodyAsBytes(maxSize: maxSize);

    try {
      final decoded = jsonDecode(utf8.decode(body));
      if (decoded is! T) {
        throw const HttpBadRequestException('Unexpected JSON body type');
      }
      return decoded;
    } on FormatException {
      throw const HttpBadRequestException('Invalid JSON body');
    }
  }

  /// Reads an `application/x-www-form-urlencoded` body into key/value pairs.
  ///
  /// Throws [HttpBadRequestException] (`400`) on malformed encoding.
  Future<Map<String, String>> readBodyAsForm({
    int? maxSize,
    Encoding encoding = utf8,
  }) async {
    final bytes = await readBodyAsBytes(maxSize: maxSize);
    try {
      return Uri.splitQueryString(encoding.decode(bytes), encoding: encoding);
    } catch (_) {
      throw const HttpBadRequestException('Invalid form-urlencoded body');
    }
  }

  ContentType? get _safeContentType {
    try {
      return headers.contentType;
    } catch (_) {
      return null;
    }
  }

  /// Whether the body is a `multipart/*` payload with a boundary.
  bool get isMultipart {
    final contentType = _safeContentType;

    return contentType != null &&
        contentType.primaryType == 'multipart' &&
        contentType.parameters['boundary'] != null;
  }

  /// Streams the parts of a `multipart/*` body.
  ///
  /// Enforces [maxSize] on the raw incoming byte stream (boundaries, headers,
  /// and payloads combined), caps total parts at [maxParts], and caps each
  /// part's headers at [maxHeaderBytes] to defend against part/header bombs.
  Stream<HttpMultiPartData> multipartData({
    int? maxSize,
    int maxParts = 100,
    int maxHeaderBytes = 16 * 1024,
  }) async* {
    final contentType = _safeContentType;

    if (contentType == null) {
      throw const HttpMultipartException(
        'Content-Type header is missing or malformed',
      );
    }

    final boundary = contentType.parameters['boundary'];

    if (boundary == null || boundary.isEmpty) {
      throw const HttpMultipartException('Content-Type has no boundary');
    }

    if (boundary.length > 70) {
      throw const HttpMultipartException('Boundary exceeds 70 characters');
    }

    final limit = maxSize ?? maxBodySize;
    var partCount = 0;

    final parts = _bindSafeMultipart(this, boundary, limit);

    try {
      await for (final part in parts) {
        partCount++;
        if (partCount > maxParts) {
          throw HttpMultipartException(
            'Too many multipart parts (max $maxParts)',
          );
        }

        var headerBytes = 0;
        for (final entry in part.headers.entries) {
          headerBytes += entry.key.length + entry.value.length;
          if (headerBytes > maxHeaderBytes) {
            throw const HttpMultipartException(
              'Multipart part headers too large',
            );
          }
        }

        final partHeaders = Map<String, String>.from(part.headers);
        final contentDisposition = partHeaders.remove('content-disposition');
        final builder = BytesBuilder(copy: false);

        await part.forEach(builder.add);

        yield HttpMultiPartData(
          {
            ...parseContentDisposition(contentDisposition),
            ...partHeaders,
          },
          builder.takeBytes(),
        );
      }
    } on MimeMultipartException catch (e) {
      throw HttpMultipartException(e.message);
    }
  }

  /// Binds [MimeMultipartTransformer] with a raw byte ceiling and traps
  /// synchronous [MimeMultipartException] throws inside `package:mime`'s
  /// `onData`/`onDone` callbacks so malformed uploads become `400` instead of
  /// crashing the isolate.
  static Stream<MimeMultipart> _bindSafeMultipart(
    Stream<List<int>> source,
    String boundary,
    int limit,
  ) {
    final output = StreamController<MimeMultipart>();
    final input = StreamController<List<int>>(sync: true);
    StreamSubscription<List<int>>? sourceSub;
    StreamSubscription<MimeMultipart>? partsSub;
    var total = 0;
    var closed = false;

    void fail(Object error, [StackTrace? stackTrace]) {
      if (closed) {
        return;
      }
      closed = true;
      sourceSub?.cancel().ignore();
      partsSub?.cancel().ignore();
      if (!output.isClosed) {
        output.addError(error, stackTrace);
        output.close().ignore();
      }
      if (!input.isClosed) {
        input.close().ignore();
      }
    }

    input
      ..onPause = () {
        sourceSub?.pause();
      }
      ..onResume = () {
        sourceSub?.resume();
      };

    output
      ..onPause = () {
        partsSub?.pause();
      }
      ..onResume = () {
        partsSub?.resume();
      }
      ..onListen = () {
        runZonedGuarded(
          () {
            partsSub =
                MimeMultipartTransformer(boundary).bind(input.stream).listen(
              output.add,
              onError: (Object error, StackTrace stackTrace) {
                if (error is MimeMultipartException) {
                  fail(HttpMultipartException(error.message), stackTrace);
                } else {
                  fail(error, stackTrace);
                }
              },
              onDone: () {
                if (!closed) {
                  closed = true;
                  output.close().ignore();
                }
              },
            );
          },
          (error, stackTrace) {
            if (error is MimeMultipartException) {
              fail(HttpMultipartException(error.message), stackTrace);
            } else {
              fail(error, stackTrace);
            }
          },
        );

        sourceSub = source.listen(
          (chunk) {
            if (closed) {
              return;
            }
            total += chunk.length;
            if (total > limit) {
              fail(HttpRequestTooLargeException(limit));
              return;
            }
            input.add(chunk);
          },
          onError: fail,
          onDone: () {
            if (!closed && !input.isClosed) {
              input.close().ignore();
            }
          },
        );
      };

    output.onCancel = () async {
      closed = true;
      await sourceSub?.cancel();
      await partsSub?.cancel();
      if (!input.isClosed) {
        await input.close();
      }
    };

    return output.stream;
  }

  /// Parses a `content-disposition` value into its lower cased parameters.
  ///
  /// Values are split on their first `=` only, so a quoted value that itself
  /// contains `=` survives intact.
  Map<String, String> parseContentDisposition(String? contentDisposition) {
    final output = <String, String>{};

    if (contentDisposition == null || contentDisposition.length > 1000) {
      return output;
    }

    final params = <String>[];

    for (final entry in contentDisposition.split(';')) {
      final separator = entry.indexOf('=');

      if (separator == -1) {
        final param = entry.trim();

        if (param.isNotEmpty) {
          params.add(param);
        }

        continue;
      }

      final key = entry.substring(0, separator).trim().toLowerCase();
      final value = entry.substring(separator + 1).trim();

      output[key] =
          value.length > 1 && value.startsWith('"') && value.endsWith('"')
              ? value.substring(1, value.length - 1)
              : value;
    }

    output['params'] = params.join(',');

    return output;
  }
}

/// One part of a `multipart/*` request body.
class HttpMultiPartData {
  const HttpMultiPartData(this.info, this.bytes);

  /// Merged `content-disposition` parameters and part headers.
  final Map<String, String> info;

  /// Raw part payload.
  final List<int> bytes;

  /// Form field name, when the part declares one.
  String? get name => info['name'];

  /// Raw file name declared by the client (untrusted; prefer [safeFilename]
  /// before using on a filesystem).
  String? get filename => info['filename'];

  /// Sanitized single-segment file name stripped of path separators, control
  /// characters, and leading dots, or `null` when missing/unsafe.
  String? get safeFilename {
    final raw = filename;
    return raw == null ? null : _HttpUtils.safeFilename(raw);
  }

  /// Media type declared for the part.
  String? get contentType => info['content-type'];

  /// Whether the part carries a file rather than a plain form field.
  bool get isFile => info.containsKey('filename');

  /// Decodes [bytes] as text.
  String text([Encoding encoding = utf8]) => encoding.decode(bytes);
}
