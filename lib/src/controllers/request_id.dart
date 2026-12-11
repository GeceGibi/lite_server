part of '../lite_server.dart';

/// Attaches a request correlation ID to every request (`request.requestId`) and
/// echoes it on the response (`X-Request-Id`).
///
/// When [trustIncoming] is `true`, an incoming header is reused only if it is
/// 1..128 safe ASCII characters (`[a-zA-Z0-9._-]`), preventing header/log
/// injection.
class RequestIdController extends HttpController {
  RequestIdController({
    this.headerName = 'x-request-id',
    this.trustIncoming = true,
    this.generator,
  });

  final String headerName;
  final bool trustIncoming;
  final String Function()? generator;

  static final _safeId = RegExp(r'^[a-zA-Z0-9._\-]{1,128}$');
  static final _random = Random.secure();

  static String _defaultGenerate() {
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  @override
  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request) {
    String? id;
    if (trustIncoming) {
      final incoming = _HttpUtils.singleHeader(request.headers, headerName);
      if (incoming != null && _safeId.hasMatch(incoming)) {
        id = incoming;
      }
    }

    id ??= (generator ?? _defaultGenerate)();

    _requestIds[request] = id;
    request.response.headers.set(headerName, id);

    return const HttpControllerBehavior.next();
  }
}
