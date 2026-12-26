import 'dart:io';

import 'package:dox_io/src/pool/hosts.dart';
import 'package:test/test.dart';

void main() {
  test('the last good addresses stay while no lookup works', () async {
    List<InternetAddress> good = <InternetAddress>[
      InternetAddress.loopbackIPv4,
    ];
    List<InternetAddress> other = <InternetAddress>[
      InternetAddress.loopbackIPv6,
    ];
    List<InternetAddress>? answer;
    int lookups = 0;
    Hosts hosts = Hosts(() async {
      lookups++;
      return answer ?? (throw const SocketException('no DNS'));
    });
    await expectLater(hosts.get(), throwsA(isA<SocketException>()));
    hosts.stale();
    answer = good;
    expect(await hosts.get(), good);
    answer = null;
    expect(await hosts.get(), good);
    expect(lookups, 2);
    hosts.stale();
    expect(await hosts.get(), good);
    expect(await hosts.get(), good);
    expect(lookups, 3, reason: 'one for each connect that failed');
    hosts.stale();
    answer = other;
    expect(await hosts.get(), other);
  });
}
