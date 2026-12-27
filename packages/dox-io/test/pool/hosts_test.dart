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

  test('an address that refused a connect goes behind the others', () async {
    InternetAddress v6 = InternetAddress.loopbackIPv6;
    InternetAddress v4 = InternetAddress.loopbackIPv4;
    InternetAddress other = InternetAddress('10.0.0.1');
    List<InternetAddress> answer = <InternetAddress>[v6, v4];
    Hosts hosts = Hosts(() async => answer);
    expect(await hosts.get(), <InternetAddress>[v6, v4]);
    hosts.refused(v6);
    expect(await hosts.get(), <InternetAddress>[v4, v6]);
    // also after a new lookup, with the new addresses in their order
    hosts.stale();
    answer = <InternetAddress>[v6, other, v4];
    expect(await hosts.get(), <InternetAddress>[other, v4, v6]);
    // all refused: the one that failed last is the last one
    hosts
      ..refused(other)
      ..refused(v4);
    expect(await hosts.get(), <InternetAddress>[v6, other, v4]);
    hosts.refused(v6);
    expect(await hosts.get(), <InternetAddress>[other, v4, v6]);
    hosts.allRefused();
    expect(await hosts.get(), same(answer));
    // after its time an address is not behind the others
    Duration keep = Hosts.keep;
    addTearDown(() => Hosts.keep = keep);
    hosts.refused(v6);
    expect((await hosts.get()).last, v6);
    Hosts.keep = const Duration(milliseconds: 20);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(await hosts.get(), same(answer));
    Hosts.keep = keep;
    // one address: no new list
    hosts.refused(v4);
    answer = <InternetAddress>[v4];
    hosts.stale();
    expect(await hosts.get(), same(answer));
  });
}
