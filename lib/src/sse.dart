part of 'lite_server.dart';

/// Server-Sent Events (SSE) stream wrapper created by `request.response.sse()`.
///
/// Pair with `requestTimeout: HttpRoute.noTimeout` on the route so long-lived
/// streams are not cut off by the default request timeout.
class HttpSseChannel {
  HttpSseChannel._(this._response) {
    unawaited(
      _response.done.then(
        (_) => _abort(),
        onError: (_) => _abort(),
      ),
    );
  }

  final HttpResponse _response;
  final _doneCompleter = Completer<void>();
  Future<void> _writeChain = Future<void>.value();
  bool _closed = false;
  bool _aborted = false;

  /// Whether the SSE stream has closed or the client disconnected.
  bool get isClosed => _closed;

  /// Completes when the client disconnects or [close] is called.
  Future<void> get done => _doneCompleter.future;

  /// Sends a single SSE event frame and flushes immediately.
  ///
  /// Returns `false` if the stream is already closed or the client
  /// disconnected while writing.
  Future<bool> sendEvent(
    String data, {
    String? event,
    String? id,
    Duration? retry,
  }) {
    if (_closed) {
      return Future<bool>.value(false);
    }

    final buffer = StringBuffer();
    if (id != null) {
      buffer.writeln('id: ${_singleLine(id)}');
    }
    if (event != null) {
      buffer.writeln('event: ${_singleLine(event)}');
    }
    if (retry != null && !retry.isNegative) {
      buffer.writeln('retry: ${retry.inMilliseconds}');
    }

    final lines =
        data.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    for (final line in lines) {
      buffer.writeln('data: $line');
    }
    buffer.writeln();

    return _writeFrame(buffer.toString());
  }

  /// JSON-encodes [data] and sends it as an SSE event.
  Future<bool> sendJson(
    Object? data, {
    String? event,
    String? id,
    Duration? retry,
  }) {
    return sendEvent(
      jsonEncode(data),
      event: event,
      id: id,
      retry: retry,
    );
  }

  /// Sends an SSE comment frame (`: keep-alive\n\n`), useful as a heartbeat.
  Future<bool> sendComment([String text = 'keep-alive']) {
    if (_closed) {
      return Future<bool>.value(false);
    }
    return _writeFrame(': ${_singleLine(text)}\n\n');
  }

  /// Closes the underlying response cleanly. Safe to call multiple times.
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _markClosed();
    try {
      await _writeChain;
      await _response.close();
    } catch (_) {}
  }

  Future<bool> _writeFrame(String frame) {
    final result = _writeChain.then((_) async {
      if (_aborted) {
        return false;
      }
      try {
        _response.add(utf8.encode(frame));
        await _response.flush();
        return true;
      } catch (_) {
        _aborted = true;
        _markClosed();
        return false;
      }
    });
    _writeChain = result.then((_) {});
    return result;
  }

  void _abort() {
    _aborted = true;
    _markClosed();
  }

  void _markClosed() {
    _closed = true;
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
  }

  static String _singleLine(String value) {
    return value.replaceAll('\r', ' ').replaceAll('\n', ' ');
  }
}
