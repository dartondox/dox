import 'dart:io';

import 'package:test/test.dart';

/// The HTTPS tests need OpenSSL 3 or later as `openssl`. Fails with the
/// version that it found: call it in `setUpAll`, before the first certificate.
///
/// OpenSSL 1.1.1 and LibreSSL make other certificates and another server:
/// - `req -addext basicConstraints=...` adds a second `basicConstraints` to
///   the one of the config file. A certificate with an extension two times is
///   not valid (RFC 5280, 4.2), and the client refuses it.
/// - `s_server -www` ends a page with no close_notify of TLS. For the client
///   that is a cut body.
void needsOpenssl3() {
  String? problem = opensslProblem(_version());
  if (problem != null) fail(problem);
}

/// Null when [version], the first line of `openssl version`, is OpenSSL 3 or
/// later. If not, the text for the failure.
String? opensslProblem(String version) {
  RegExpMatch? found = RegExp(r'^OpenSSL (\d+)\.').firstMatch(version);
  if (found != null && int.parse(found.group(1)!) >= 3) return null;
  return 'The HTTPS tests need OpenSSL 3 or later as `openssl` in the PATH. '
      'Found: ${version.isEmpty ? 'no openssl' : version}';
}

String _version() {
  try {
    ProcessResult result = Process.runSync('openssl', <String>['version']);
    if (result.exitCode != 0) return '';
    return '${result.stdout}'.split('\n').first.trim();
  } on ProcessException {
    return '';
  }
}
