part of 'lite_server.dart';

/// Common request interceptor executed before a matched route handler.
abstract class HttpController {
  const HttpController();

  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request);
  void onError(HttpRequest request, Object? error, StackTrace stackTrace) {}
}

/// Decision returned by [HttpController.onRequest].
class HttpControllerBehavior {
  /// Stop processing the request. The controller must have already answered
  /// and closed the response.
  const HttpControllerBehavior.revoke()
      : next = false,
        extra = const {};

  /// Continue to the next controller or route handler, optionally attaching
  /// [extra] values to [HttpRoutePayload.extras].
  const HttpControllerBehavior.next({
    this.extra = const {},
  }) : next = true;

  final bool next;
  final Map<String, Object?> extra;
}
