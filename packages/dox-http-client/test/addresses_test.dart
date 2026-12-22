import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_client/src/addresses.dart';
import 'package:test/test.dart';

InternetAddress v6(int n) => InternetAddress('2001:db8::$n');
InternetAddress v4(int n) => InternetAddress('192.0.2.$n');

void main() {
  test('addresses of both families take turns', () {
    // www.google.com: 8 IPv6 addresses, then 8 IPv4 addresses
    List<InternetAddress> found = <InternetAddress>[
      for (int i = 1; i <= 8; i++) v6(i),
      for (int i = 1; i <= 8; i++) v4(i),
    ];
    List<InternetAddress> out = interleaveAddresses(found);
    expect(out.length, 16);
    // the first 8, all the race gets, have both families
    List<InternetAddress> race = out.take(8).toList();
    expect(
      race.where((InternetAddress a) => a.type == InternetAddressType.IPv4),
      hasLength(4),
    );
    expect(out.take(4), <InternetAddress>[v6(1), v4(1), v6(2), v4(2)]);
  });

  test('the first family stays first, one family stays as it is', () {
    expect(
      interleaveAddresses(<InternetAddress>[v4(1), v4(2), v6(1)]),
      <InternetAddress>[v4(1), v6(1), v4(2)],
    );
    List<InternetAddress> same = <InternetAddress>[v6(1), v6(2), v6(3)];
    expect(interleaveAddresses(same), same);
    expect(interleaveAddresses(<InternetAddress>[v6(1)]), hasLength(1));
  });

  group('the sequence with a winner of before', () {
    // places 0..9, and the cached winner at 4
    List<int> order(int index, int front, bool tried, int length) => <int>[
      for (int i = 0; i < dialCount(length, index, front, tried); i++)
        dialSlot(index, front, tried, i),
    ];

    test('a winner in the middle goes first and is not tried twice', () {
      expect(order(0, 4, false, 10), <int>[4, 0, 1, 2, 3, 5, 6, 7, 8, 9]);
    });

    test('a winner at the end (9 of 10) is tried once', () {
      List<int> got = order(0, 9, false, 10);
      expect(got, <int>[9, 0, 1, 2, 3, 4, 5, 6, 7, 8]);
      // the first 8 places, then the rest after a failure
      int index = dialAdvance(0, 9, false, 8);
      expect(index, 7);
      List<int> rest = order(index, 9, true, 10);
      expect(rest, <int>[7, 8]);
    });

    test('the winner at the index is the first address, no skip', () {
      expect(order(2, 2, false, 5), <int>[2, 3, 4]);
    });

    test('after a failure only the addresses that were tried are skipped', () {
      // the record held the winner (4) and 0, 1, 2: 4 places
      expect(dialAdvance(0, 4, false, 4), 3);
      // and the winner is not in what is left
      expect(order(3, 4, true, 10), <int>[3, 5, 6, 7, 8, 9]);
      // one place only (the winner): nothing else was tried
      expect(dialAdvance(0, 4, false, 1), 0);
      // the tried addresses reach the winner: it is skipped over
      expect(dialAdvance(0, 4, false, 5), 5);
    });

    test('with no winner it is a plain list', () {
      expect(order(1, -1, false, 4), <int>[1, 2, 3]);
      expect(dialAdvance(1, -1, false, 2), 3);
    });
  });

  test('the blocks hold the family and the address', () {
    Uint8List blocks = encodeAddresses(<InternetAddress>[v4(7), v6(9)]);
    expect(blocks.length, 2 * addressBlock);
    expect(blocks[0], 4);
    expect(blocks.sublist(3, 7), <int>[192, 0, 2, 7]);
    expect(blocks[addressBlock], 6);
    expect(
      blocks.sublist(addressBlock + 3, addressBlock + 19),
      v6(9).rawAddress,
    );
  });
}
