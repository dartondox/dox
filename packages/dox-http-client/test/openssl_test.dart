import 'package:test/test.dart';

import '_openssl.dart';

// The check of the `openssl` version that the HTTPS tests do first.
void main() {
  test('OpenSSL 3 and later are good', () {
    expect(opensslProblem('OpenSSL 3.0.2 15 Mar 2022'), isNull);
    expect(
      opensslProblem('OpenSSL 3.6.3 9 Jun 2026 (Library: OpenSSL 3.6.3)'),
      isNull,
    );
    expect(opensslProblem('OpenSSL 4.1.0 23 Oct 2026'), isNull);
    expect(opensslProblem('OpenSSL 10.0.0 1 Jan 2030'), isNull);
  });

  test('OpenSSL 1.1.1, LibreSSL and no openssl are named in the failure', () {
    for (String version in <String>[
      'OpenSSL 1.1.1t  7 Feb 2023',
      'OpenSSL 1.0.2u  20 Dec 2019',
      'LibreSSL 3.3.6',
    ]) {
      expect(opensslProblem(version), endsWith('Found: $version'));
    }
    expect(opensslProblem(''), endsWith('Found: no openssl'));
  });
}
