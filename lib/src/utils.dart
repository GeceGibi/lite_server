part of 'lite_server.dart';

abstract final class _HttpUtils {
  /// Characters accepted inside a `<name>` placeholder.
  static const nameChars = r"[a-zA-Z0-9\-._~:@!$&'()*+,;=]+";

  /// Matches a `<name>` placeholder inside a route path.
  static final pathPattern = RegExp('<($nameChars)>');

  static final _slashes = RegExp('/+');
  static final _controlChars = RegExp(r'[\x00-\x1f\x7f]');
  static final _ansiEscape = RegExp(r'\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b[@-Z\\-_]');
  static final _whitespace = RegExp(r'\s+');
  static final _separators = RegExp(r'[/\\]');
  static const _htmlEscape = HtmlEscape(HtmlEscapeMode.attribute);

  /// Joins route segments into a single absolute path.
  static String normalizePath(List<String> paths) {
    return normalizeRequestPath(paths.join('/'));
  }

  /// Brings a request path into the same shape as a registered route path, so
  /// `/users/`, `//users` and `/users` all resolve to the same route.
  static String normalizeRequestPath(String path) {
    if (path.isEmpty) {
      return '/';
    }

    if (path.startsWith('/') &&
        !path.contains('//') &&
        (path.length == 1 || !path.endsWith('/'))) {
      return path;
    }

    final collapsed =
        (path.startsWith('/') ? path : '/$path').replaceAll(_slashes, '/');

    if (collapsed.length > 1 && collapsed.endsWith('/')) {
      return collapsed.substring(0, collapsed.length - 1);
    }

    return collapsed;
  }

  /// Replaces parameter names with `<_>` so structurally identical routes such
  /// as `/user/<id>` and `/user/<name>` are detected as duplicates.
  static String canonicalPath(String routePath) {
    return routePath.replaceAll(pathPattern, '<_>');
  }

  /// Compiles [routePath] into an anchored pattern plus the ordered names of
  /// the parameters it captures, or `(null, [])` when the path has none.
  ///
  /// Literal parts are escaped so characters such as `.` keep their literal
  /// meaning. When a placeholder is followed by a non-slash literal inside the
  /// same segment (e.g. `/<a>-<b>`), that delimiter is excluded from the
  /// capture class to avoid backtracking blowups (ReDoS).
  static (RegExp?, List<String>) compile(String routePath) {
    final matches = pathPattern.allMatches(routePath).toList();

    if (matches.isEmpty) {
      return (null, const []);
    }

    final names = <String>[];
    final buffer = StringBuffer('^');
    var cursor = 0;

    for (final match in matches) {
      final name = match.group(1)!;

      if (names.contains(name)) {
        throw ArgumentError.value(
          routePath,
          'path',
          'duplicate path parameter <$name>',
        );
      }

      buffer.write(RegExp.escape(routePath.substring(cursor, match.start)));

      final nextChar =
          match.end < routePath.length ? routePath[match.end] : '/';

      if (nextChar == '/') {
        buffer.write('([^/]+)');
      } else {
        buffer.write('([^/${RegExp.escape(nextChar)}]+)');
      }

      names.add(name);
      cursor = match.end;
    }

    buffer
      ..write(RegExp.escape(routePath.substring(cursor)))
      ..write(r'$');

    return (RegExp(buffer.toString()), names);
  }

  /// Matches [requestPath] against a pattern built by [compile], returning the
  /// decoded parameters or `null` when the path does not match.
  static Map<String, String>? matchParams(
    RegExp pattern,
    List<String> names,
    String requestPath,
  ) {
    final match = pattern.firstMatch(requestPath);

    if (match == null) {
      return null;
    }

    return {
      for (var index = 0; index < names.length; index++)
        names[index]: decodeSegment(match.group(index + 1) ?? ''),
    };
  }

  /// Percent decodes a single path segment, keeping the raw value when the
  /// encoding is malformed instead of failing the whole request.
  static String decodeSegment(String value) {
    if (!value.contains('%')) {
      return value;
    }

    try {
      return Uri.decodeComponent(value);
    } catch (_) {
      return value;
    }
  }

  /// Last path segment of [path], for both `/` and `\` separated paths.
  static String basename(String path) {
    final index = path.lastIndexOf(_separators);
    return index == -1 ? path : path.substring(index + 1);
  }

  /// Extracts a safe single-segment filename from user-supplied input, or
  /// returns `null` when the input is empty or unsafe (e.g. `.`, `..`).
  static String? safeFilename(String raw) {
    final base = basename(raw)
        .replaceAll(_controlChars, '')
        .replaceAll('\u0000', '')
        .trim();

    if (base.isEmpty || base == '.' || base == '..' || base.startsWith('.')) {
      return null;
    }

    return base;
  }

  /// Lower cased extension of [path] without the dot. Dotfiles such as `.env`
  /// are treated as having no extension.
  static String extensionOf(String path) {
    final dot = path.lastIndexOf('.');
    final separator = path.lastIndexOf(_separators);

    if (dot <= separator + 1) {
      return '';
    }

    return path.substring(dot + 1).toLowerCase();
  }

  static String escapeHtml(String value) => _htmlEscape.convert(value);

  /// Strips ANSI escapes and control characters, collapsing newlines onto a
  /// single row so user-controlled headers cannot forge log lines.
  static String sanitizeLogLine(String line) {
    final cleaned = line
        .replaceAll(_ansiEscape, '')
        .replaceAll('\r\n', ', ')
        .replaceAll('\n', ', ')
        .replaceAll('\r', ', ')
        .replaceAll(_controlChars, ' ')
        .replaceAll(_whitespace, ' ')
        .trim();

    if (cleaned.endsWith(',')) {
      return cleaned.substring(0, cleaned.length - 1);
    }

    return cleaned;
  }

  /// Strips control characters and clamps the length of [message] so a caller
  /// supplied string can never inject extra headers into the status line.
  static String sanitizeReasonPhrase(String message) {
    final sanitized = message.replaceAll(_controlChars, ' ').trim();

    if (sanitized.length <= 200) {
      return sanitized;
    }

    return sanitized.substring(0, 200);
  }

  /// Resolves the content type for [path], falling back to a binary type when
  /// the extension is unknown or the resolved value cannot be parsed.
  static ContentType contentTypeFor(String path, [String? override]) {
    final mimeType = override ?? lookupMimeType(path);

    if (mimeType == null) {
      return ContentType.binary;
    }

    try {
      return ContentType.parse(mimeType);
    } on FormatException {
      return ContentType.binary;
    }
  }

  /// Returns the single trimmed value of header [name], or `null` when absent
  /// or duplicated (avoiding `dart:io`'s `HttpHeaders.value` `500` throw and
  /// rejecting ambiguous duplicate security headers).
  static String? singleHeader(HttpHeaders headers, String name) {
    final values = headers[name];
    if (values == null || values.length != 1) {
      return null;
    }
    return values.first.trim();
  }

  /// Resolves the client IP address for [request].
  ///
  /// Forwarded headers (`CF-Connecting-IP`, `X-Real-IP`, `X-Forwarded-For`)
  /// are only trusted when the direct peer IP is in [trustedProxies] (or
  /// [trustedProxies] contains `'*'`).
  static String clientIp(
    HttpRequest request, {
    Set<String> trustedProxies = const {},
  }) {
    final peerIp = request.connectionInfo?.remoteAddress.address ?? '';

    if (trustedProxies.isEmpty ||
        (!trustedProxies.contains('*') && !trustedProxies.contains(peerIp))) {
      return peerIp;
    }

    final cfIp = singleHeader(request.headers, 'cf-connecting-ip');
    if (cfIp != null && _isValidIp(cfIp)) {
      return cfIp;
    }

    final realIp = singleHeader(request.headers, 'x-real-ip');
    if (realIp != null && _isValidIp(realIp)) {
      return realIp;
    }

    final forwardedValues = request.headers['x-forwarded-for'];
    if (forwardedValues != null && forwardedValues.isNotEmpty) {
      final hops = forwardedValues.join(',').split(',');
      // Walk right-to-left and pick the first valid IP that is not a trusted
      // proxy, preventing spoofing via forged left-hand XFF entries.
      for (var i = hops.length - 1; i >= 0; i--) {
        final candidate = hops[i].trim();
        if (_isValidIp(candidate) && !trustedProxies.contains(candidate)) {
          return candidate;
        }
      }
    }

    return peerIp;
  }

  static bool _isValidIp(String value) {
    return value.isNotEmpty && InternetAddress.tryParse(value) != null;
  }

  static String _formatHost(String host) {
    final lower = host.toLowerCase();
    return lower.contains(':') ? '[$lower]' : lower;
  }

  /// Extracts normalized `scheme://host[:port]` authority from a URL string.
  ///
  /// When [strict] is `true` (for HTTP `Origin` headers), rejects values
  /// containing userinfo, path, query, or fragment components (RFC 6454).
  static String? originOf(String url, {bool strict = false}) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return null;
    }

    if (strict &&
        (uri.userInfo.isNotEmpty ||
            uri.path.isNotEmpty ||
            uri.hasQuery ||
            uri.hasFragment)) {
      return null;
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      return null;
    }

    final host = _formatHost(uri.host);
    final isDefaultPort = (scheme == 'http' && uri.port == 80) ||
        (scheme == 'https' && uri.port == 443);

    return isDefaultPort ? '$scheme://$host' : '$scheme://$host:${uri.port}';
  }

  /// Returns `true` when [origin] matches the request's `Host` header.
  ///
  /// Compares against the raw `Host` header authority so TLS-terminated
  /// reverse proxies (`Origin: https://example.com`, `Host: example.com`)
  /// match accurately without tripping over internal HTTP port 80 vs 443.
  static bool matchesHost(String origin, HttpRequest request) {
    final parsed = Uri.tryParse(origin);
    final rawHost =
        singleHeader(request.headers, HttpHeaders.hostHeader)?.toLowerCase();
    if (parsed == null ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty ||
        parsed.path.isNotEmpty ||
        parsed.hasQuery ||
        parsed.hasFragment ||
        rawHost == null ||
        rawHost.isEmpty) {
      return false;
    }

    final scheme = parsed.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      return false;
    }

    final host = _formatHost(parsed.host);
    final isDefaultPort = (scheme == 'http' && parsed.port == 80) ||
        (scheme == 'https' && parsed.port == 443);
    final expectedAuthority = isDefaultPort ? host : '$host:${parsed.port}';

    return rawHost == expectedAuthority;
  }
}
