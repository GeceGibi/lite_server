part of '../lite_server.dart';

/// Applies modern defensive HTTP response headers.
class SecurityHeadersController extends HttpController {
  const SecurityHeadersController({
    this.frameOptions = 'DENY',
    this.referrerPolicy = 'strict-origin-when-cross-origin',
    this.crossOriginOpenerPolicy = 'same-origin',
    this.contentSecurityPolicy,
    this.permissionsPolicy,
    this.hstsMaxAge,
    this.hstsIncludeSubDomains = true,
    this.removeServerHeader = true,
  });

  final String? frameOptions;
  final String? referrerPolicy;
  final String? crossOriginOpenerPolicy;
  final String? contentSecurityPolicy;
  final String? permissionsPolicy;

  /// When set, emits `Strict-Transport-Security`. Enable only behind HTTPS.
  final Duration? hstsMaxAge;
  final bool hstsIncludeSubDomains;
  final bool removeServerHeader;

  @override
  FutureOr<HttpControllerBehavior> onRequest(HttpRequest request) {
    final headers = request.response.headers
      ..set('X-Content-Type-Options', 'nosniff')
      ..removeAll('x-xss-protection');

    if (removeServerHeader) {
      headers.removeAll(HttpHeaders.serverHeader);
    }

    if (frameOptions != null) {
      headers.set('X-Frame-Options', frameOptions!);
    }

    if (referrerPolicy != null) {
      headers.set('Referrer-Policy', referrerPolicy!);
    }

    if (crossOriginOpenerPolicy != null) {
      headers.set('Cross-Origin-Opener-Policy', crossOriginOpenerPolicy!);
    }

    if (contentSecurityPolicy != null) {
      headers.set('Content-Security-Policy', contentSecurityPolicy!);
    }

    if (permissionsPolicy != null) {
      headers.set('Permissions-Policy', permissionsPolicy!);
    }

    if (hstsMaxAge != null) {
      final suffix = hstsIncludeSubDomains ? '; includeSubDomains' : '';
      headers.set(
        'Strict-Transport-Security',
        'max-age=${hstsMaxAge!.inSeconds}$suffix',
      );
    }

    return const HttpControllerBehavior.next();
  }
}
