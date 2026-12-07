import 'dart:typed_data';

import 'package:dox_http_server/src/h2/hpack.dart';
import 'package:test/test.dart';

Uint8List hex(String s) {
  String h = s.replaceAll(RegExp(r'\s'), '');
  Uint8List out = Uint8List(h.length ~/ 2);
  for (int i = 0; i < out.length; i++) {
    out[i] = int.parse(h.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

List<String> decode(
  HpackDecoder d,
  Uint8List block, {
  int maxListSize = 65535,
}) {
  HpackFields f = HpackFields();
  d.decode(block, 0, block.length, f, maxListSize: maxListSize);
  return fieldsOf(f);
}

List<String> fieldsOf(HpackFields f) {
  List<String> r = <String>[];
  for (int i = 0; i < f.count; i++) {
    r.add('${f.name(i)}: ${f.value(i)}');
  }
  return r;
}

void main() {
  group('RFC 7541 C.2', () {
    test('C.2.1 literal with indexing', () {
      expect(
        decode(
          HpackDecoder(),
          hex('400a637573746f6d2d6b65790d637573746f6d2d686561646572'),
        ),
        <String>['custom-key: custom-header'],
      );
    });
    test('C.2.2 literal without indexing', () {
      expect(
        decode(HpackDecoder(), hex('040c2f73616d706c652f70617468')),
        <String>[':path: /sample/path'],
      );
    });
    test('C.2.3 literal never indexed', () {
      expect(
        decode(HpackDecoder(), hex('100870617373776f726406736563726574')),
        <String>['password: secret'],
      );
    });
    test('C.2.4 indexed', () {
      expect(decode(HpackDecoder(), hex('82')), <String>[':method: GET']);
    });
  });

  group('requests', () {
    void run(String a, String b, String c) {
      HpackDecoder d = HpackDecoder();
      expect(decode(d, hex(a)), <String>[
        ':method: GET',
        ':scheme: http',
        ':path: /',
        ':authority: www.example.com',
      ]);
      expect(decode(d, hex(b)), <String>[
        ':method: GET',
        ':scheme: http',
        ':path: /',
        ':authority: www.example.com',
        'cache-control: no-cache',
      ]);
      expect(decode(d, hex(c)), <String>[
        ':method: GET',
        ':scheme: https',
        ':path: /index.html',
        ':authority: www.example.com',
        'custom-key: custom-value',
      ]);
    }

    test('C.3 without Huffman', () {
      run(
        '828684410f7777772e6578616d706c652e636f6d',
        '828684be58086e6f2d6361636865',
        '828785bf400a637573746f6d2d6b65790c637573746f6d2d76616c7565',
      );
    });
    test('C.4 with Huffman', () {
      run(
        '828684418cf1e3c2e5f23a6ba0ab90f4ff',
        '828684be5886a8eb10649cbf',
        '828785bf408825a849e95ba97d7f8925a849e95bb8e8b4bf',
      );
    });
  });

  group('responses (table size 256)', () {
    void run(String a, String b, String c) {
      HpackDecoder d = HpackDecoder(maxTableSize: 256);
      expect(decode(d, hex(a)), <String>[
        ':status: 302',
        'cache-control: private',
        'date: Mon, 21 Oct 2013 20:13:21 GMT',
        'location: https://www.example.com',
      ]);
      expect(decode(d, hex(b)), <String>[
        ':status: 307',
        'cache-control: private',
        'date: Mon, 21 Oct 2013 20:13:21 GMT',
        'location: https://www.example.com',
      ]);
      expect(decode(d, hex(c)), <String>[
        ':status: 200',
        'cache-control: private',
        'date: Mon, 21 Oct 2013 20:13:22 GMT',
        'location: https://www.example.com',
        'content-encoding: gzip',
        'set-cookie: foo=ASDJKHQKBZXOQWEOPIUAXQWEOIU; max-age=3600; version=1',
      ]);
    }

    test('C.5 without Huffman', () {
      run(
        '4803333032580770726976617465611d4d6f6e2c203231204f637420323031332032303a31333a323120474d546e1768747470733a2f2f7777772e6578616d706c652e636f6d',
        '4803333037c1c0bf',
        '88c1611d4d6f6e2c203231204f637420323031332032303a31333a323220474d54c05a04677a69707738666f6f3d4153444a4b48514b425a584f5157454f50495541585157454f49553b206d61782d6167653d333630303b2076657273696f6e3d31',
      );
    });
    test('C.6 with Huffman', () {
      run(
        '488264025885aec3771a4b6196d07abe941054d444a8200595040b8166e082a62d1bff6e919d29ad171863c78f0b97c8e9ae82ae43d3',
        '4883640effc1c0bf',
        '88c16196d07abe941054d444a8200595040b8166e084a62d1bffc05a839bd9ab77ad94e7821dd7f2e6c7b335dfdfcd5b3960d5af27087f3672c1ab270fb5291f9587316065c003ed4ee5b1063d5007',
      );
    });
  });

  group('Huffman codes', () {
    test('13 and 30 bit codes', () {
      // value "\x00" (13 bits + 3 ones) and "\n" (30 bits + 2 ones)
      expect(decode(HpackDecoder(), hex('00 01 61 82 ffc7')), <String>[
        'a: \x00',
      ]);
      expect(decode(HpackDecoder(), hex('00 01 61 84 fffffff3')), <String>[
        'a: \n',
      ]);
    });
  });

  group('errors', () {
    void bad(String name, String block, {int maxTableSize = 4096}) {
      test(name, () {
        expect(
          () => decode(HpackDecoder(maxTableSize: maxTableSize), hex(block)),
          throwsA(isA<HpackException>()),
        );
      });
    }

    bad('index 0', '80');
    bad('index past the table', 'bf');
    bad('index past the table, dynamic', 'c0');
    bad('size update over the limit', '3fe21f');
    bad('size update after a field', '8220');
    bad('EOS in a Huffman string', '00 84 ffffffff 01 61');
    bad('Huffman padding over 7 bits', '00 01 61 81 ff');
    bad('Huffman padding not ones', '00 01 61 81 18');
    bad('integer overflow', 'ff ff ff ff ff ff 01');
    bad('integer truncated', 'ff');
    bad('string past the end', '00 05 6162');
    bad('value missing', '00 01 61');

    test('a good block still decodes after a size update at the start', () {
      expect(decode(HpackDecoder(), hex('3f e1 1f 82')), <String>[
        ':method: GET',
      ]);
    });
  });

  group('dynamic table', () {
    test('evicts the oldest entries', () {
      HpackDecoder d = HpackDecoder(maxTableSize: 100);
      // a:1, b:2, c:3 are 34 bytes each: only two fit
      decode(d, hex('40016101 31 40016201 32 40016301 33'));
      expect(decode(d, hex('be bf')), <String>['c: 3', 'b: 2']);
      expect(() => decode(d, hex('c0')), throwsA(isA<HpackException>()));
    });

    test('a size update to 0 empties the table', () {
      HpackDecoder d = HpackDecoder();
      decode(d, hex('40016101 31'));
      decode(d, hex('20'));
      expect(() => decode(d, hex('be')), throwsA(isA<HpackException>()));
    });

    test('an entry bigger than the table empties it', () {
      HpackDecoder d = HpackDecoder(maxTableSize: 40);
      decode(d, hex('40016101 31'));
      // 3 + 6 + 32 = 41 > 40
      decode(d, hex('40 03 616263 06 787878787878'));
      expect(() => decode(d, hex('be')), throwsA(isA<HpackException>()));
    });
  });

  group('maxListSize', () {
    test('throws after the whole block, the table stays in sync', () {
      HpackDecoder d = HpackDecoder();
      HpackFields f = HpackFields();
      Uint8List block = hex('40016101 31 40016201 32 40016301 33');
      expect(
        () => d.decode(block, 0, block.length, f, maxListSize: 70),
        throwsA(isA<HpackTooLarge>()),
      );
      expect(fieldsOf(f), <String>['a: 1', 'b: 2']);
      expect(decode(d, hex('be bf c0')), <String>['c: 3', 'b: 2', 'a: 1']);
    });

    test('HpackTooLarge is an HpackException', () {
      expect(HpackTooLarge(), isA<HpackException>());
    });

    test('fields appends to what is there', () {
      HpackDecoder d = HpackDecoder();
      HpackFields f = HpackFields();
      Uint8List block = hex('82 84');
      d.decode(block, 0, block.length, f);
      d.decode(block, 0, block.length, f);
      expect(fieldsOf(f), <String>[
        ':method: GET',
        ':path: /',
        ':method: GET',
        ':path: /',
      ]);
      f.clear();
      expect(f.count, 0);
    });

    test('block start and end are respected', () {
      Uint8List block = hex('ff 82 84 ff');
      HpackFields f = HpackFields();
      HpackDecoder().decode(block, 1, 3, f);
      expect(fieldsOf(f), <String>[':method: GET', ':path: /']);
    });
  });

  group('encoder', () {
    String enc(String name, String value) {
      Uint8List out = Uint8List(HpackEncoder.fieldBound(name, value));
      int end = HpackEncoder.writeField(out, 0, name, value);
      expect(end, lessThanOrEqualTo(out.length));
      return out
          .sublist(0, end)
          .map((int b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
    }

    test('static entries', () {
      expect(enc(':method', 'GET'), '82');
      expect(enc('accept-encoding', 'gzip, deflate'), '90');
    });

    test('never indexed secrets use the 0001 flag', () {
      // cookie is static index 32: 0x10 | 15, then 32 - 15 = 17
      expect(enc('cookie', 'a=b'), '1f11 03 613d62'.replaceAll(' ', ''));
    });

    test('indexed name, new name', () {
      expect(
        enc('content-type', 'text/plain'),
        '0f 10 0a 746578742f706c61696e'.replaceAll(' ', ''),
      );
      expect(enc('x-a', 'b'), '00 03 782d61 01 62'.replaceAll(' ', ''));
    });

    test('statuses', () {
      Uint8List out = Uint8List(5);
      for (int s in <int>[200, 204, 206, 304, 400, 404, 500]) {
        expect(HpackEncoder.writeStatus(out, 0, s), 1);
      }
      expect(HpackEncoder.writeStatus(out, 0, 418), 5);
      expect(out.sublist(0, 5), <int>[0x08, 3, 0x34, 0x31, 0x38]);
    });

    test('round trip', () {
      List<List<String>> input = <List<String>>[
        <String>['content-type', 'application/json'],
        <String>['content-length', '1234'],
        <String>['set-cookie', 'sid=abc; HttpOnly'],
        <String>['x-long', 'v' * 300],
        <String>['x-latin', '\xe9\xff'],
        <String>['server', ''],
        <String>['date', 'Mon, 21 Oct 2013 20:13:21 GMT'],
      ];
      int size = 5;
      for (List<String> f in input) {
        size += HpackEncoder.fieldBound(f[0], f[1]);
      }
      Uint8List out = Uint8List(size);
      int at = 0;
      for (int status in <int>[200, 418]) {
        at = HpackEncoder.writeStatus(out, at, status);
      }
      for (List<String> f in input) {
        at = HpackEncoder.writeField(out, at, f[0], f[1]);
      }
      HpackFields f = HpackFields();
      HpackDecoder().decode(out, 0, at, f);
      List<String> expected = <String>[
        ':status: 200',
        ':status: 418',
        for (List<String> x in input) '${x[0]}: ${x[1]}',
      ];
      expect(fieldsOf(f), expected);
    });

    test('the out buffer grows inside a field: its name stays', () {
      // the name fits the first 4 KiB, the value does not
      String value = 'v' * 5000;
      Uint8List out = Uint8List(HpackEncoder.fieldBound('x-dummy', value));
      int at = HpackEncoder.writeField(out, 0, 'x-dummy', value);
      HpackFields f = HpackFields();
      HpackDecoder().decode(out, 0, at, f);
      expect(fieldsOf(f), <String>['x-dummy: $value']);
    });
  });

  group('repeated Huffman strings', () {
    test('a repeat decodes the same; another string of the same length '
        'decodes its own bytes', () {
      HpackDecoder d = HpackDecoder();
      // :path (index 4) without indexing, Huffman: "/a" = 60 7f, "/c" = 60 9f
      expect(decode(d, hex('04 82 607f')), <String>[':path: /a']);
      expect(decode(d, hex('04 82 607f')), <String>[':path: /a']);
      expect(decode(d, hex('04 82 609f')), <String>[':path: /c']);
      expect(decode(d, hex('04 82 607f')), <String>[':path: /a']);
      // a longer one, then a short one again
      expect(decode(d, hex('04 8c f1e3c2e5f23a6ba0ab90f4ff')), <String>[
        ':path: www.example.com',
      ]);
      expect(
        decode(d, hex('04 8c f1e3c2e5f23a6ba0ab90f4ff 04 82 609f')),
        <String>[':path: www.example.com', ':path: /c'],
      );
    });
    test('a bad string after a cached one still fails', () {
      HpackDecoder d = HpackDecoder();
      expect(decode(d, hex('04 82 607f')), <String>[':path: /a']);
      // EOS in the string
      expect(
        () => decode(d, hex('04 84 ffffffff')),
        throwsA(isA<HpackException>()),
      );
    });
  });

  group('our table for answers (HpackTable)', () {
    const List<(String, String)> fields = <(String, String)>[
      ('content-type', 'text/plain; charset=utf-8'),
      ('x-frame-options', 'SAMEORIGIN'),
      ('x-content-type-options', 'nosniff'),
      ('server', 'dox'),
    ];

    /// one header block of [fields] through [t]
    Uint8List block(HpackTable t, List<(String, String)> fields) {
      Uint8List out = Uint8List(16384);
      int at = t.start(out, 0);
      for ((String, String) f in fields) {
        at = t.writeField(out, at, f.$1, f.$2);
      }
      return Uint8List.sublistView(out, 0, at);
    }

    List<String> text(List<(String, String)> fields) => <String>[
      for ((String, String) f in fields) '${f.$1}: ${f.$2}',
    ];

    test('a field goes in once, then it is one byte', () {
      HpackTable t = HpackTable();
      HpackDecoder d = HpackDecoder();
      Uint8List first = block(t, fields);
      expect(decode(d, first), text(fields));
      int generation = t.generation;
      Uint8List again = block(t, fields);
      expect(again.length, fields.length);
      expect(decode(d, again), text(fields));
      expect(t.generation, generation);
      // a new field goes in: the older ones move, and still decode right
      List<(String, String)> more = <(String, String)>[
        ('content-type', 'application/json'),
        ...fields,
      ];
      expect(decode(d, block(t, more)), text(more));
      expect(decode(d, block(t, more)), text(more));
    });

    test('secrets and static entries do not go in', () {
      HpackTable t = HpackTable();
      HpackDecoder d = HpackDecoder();
      List<(String, String)> f = <(String, String)>[
        ('set-cookie', 'sid=1'),
        ('authorization', 'x'),
        ('accept-encoding', 'gzip, deflate'),
      ];
      Uint8List b = block(t, f);
      expect(t.generation, 0);
      // set-cookie and authorization: never indexed (0001)
      expect(b[0] & 0xf0, 0x10);
      expect(decode(d, b), text(f));
      expect(decode(d, block(t, f)), text(f));
    });

    test('a full table sends the rest as literals', () {
      HpackTable t = HpackTable();
      HpackDecoder d = HpackDecoder();
      // 100 + 32 bytes each: 31 fit in 4096
      List<(String, String)> f = <(String, String)>[
        for (int i = 0; i < 40; i++) ('x-$i'.padRight(10, 'n'), 'v' * 90),
      ];
      expect(decode(d, block(t, f)), text(f));
      int generation = t.generation;
      Uint8List again = block(t, f);
      expect(t.generation, generation);
      expect(decode(d, again), text(f));
      expect(again.length, lessThan(9 * 100 + 31 * 2));
    });

    test('a smaller client size empties both tables', () {
      HpackTable t = HpackTable();
      HpackDecoder d = HpackDecoder();
      expect(decode(d, block(t, fields)), text(fields));
      t.setMax(100);
      Uint8List b = block(t, fields);
      // size updates to 0, then 100
      expect(b.sublist(0, 3), <int>[0x20, 0x3f, 0x45]);
      expect(decode(d, b), text(fields));
      expect(decode(d, block(t, fields)), text(fields));
      // no update in the next block
      expect(block(t, fields)[0] & 0xe0, isNot(0x20));
    });

    test('a client size over ours changes nothing', () {
      HpackTable t = HpackTable();
      t.setMax(65536);
      expect(t.generation, 0);
      expect(t.start(Uint8List(8), 0), 0);
      t.setMax(0);
      Uint8List b = block(t, fields);
      expect(b.sublist(0, 2), <int>[0x20, 0x20]);
      HpackDecoder d = HpackDecoder();
      expect(decode(d, b), text(fields));
      expect(decode(d, block(t, fields)), text(fields));
    });
  });
}
