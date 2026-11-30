import 'dart:collection';
import 'dart:typed_data';

import 'package:dox_core/isolate/plain_message.dart';
import 'package:test/test.dart';

MapView<String, dynamic> row(int id) =>
    MapView<String, dynamic>(<String, dynamic>{'id': id});

void main() {
  test('a message of core types stays the same object', () {
    for (Object? m in <Object?>[
      null,
      1,
      'x',
      Uint8List(3),
      <Object?>[
        1,
        <String, int>{'a': 1},
        <int>{2},
      ],
      <String, Map<String, int>>{
        'a': <String, int>{'b': 1},
      },
    ]) {
      expect(identical(PlainMessage.of(m), m), isTrue, reason: '$m');
    }
  });

  test('a map of another class becomes a plain map, at each place', () {
    expect(PlainMessage.of(row(1)), isA<LinkedHashMap<String, dynamic>>());
    Object? list = PlainMessage.of(<Map<String, dynamic>>[row(1), row(2)]);
    expect(list, isA<List<Map<String, dynamic>>>());
    expect(
      (list as List<Object?>).first,
      isA<LinkedHashMap<String, dynamic>>(),
    );
    Object? set = PlainMessage.of(<Map<String, dynamic>>{row(1)});
    expect(set, isA<Set<Map<String, dynamic>>>());
    expect((set as Set<Object?>).first, isA<LinkedHashMap<String, dynamic>>());
    Map<String, dynamic> map = PlainMessage.of(<String, dynamic>{
      'b': <Object?>[row(1)],
      'a': 2,
    }) as Map<String, dynamic>;
    expect(map.keys, <String>['b', 'a']);
    expect(
      (map['b'] as List<Object?>).first,
      isA<LinkedHashMap<String, dynamic>>(),
    );
  });

  test('a plain map that does not fit the type of its list or set', () {
    for (Object m in <Object>[
      <Map<String, Map<String, dynamic>>>[
        <String, Map<String, dynamic>>{'user': row(1)},
      ],
      <Map<String, List<Map<String, dynamic>>>>[
        <String, List<Map<String, dynamic>>>{
          'rows': <Map<String, dynamic>>[row(1)],
        },
      ],
      <MapView<String, dynamic>>[row(1)],
      <MapView<String, dynamic>>{row(1)},
      <Map<int, String>>[
        UnmodifiableMapView<int, String>(<int, String>{1: 'a'}),
      ],
    ]) {
      expect('${PlainMessage.of(m)}', '$m');
    }
  });

  test('it does not change the message', () {
    List<Object?> m = <Object?>[row(1)];
    PlainMessage.of(m);
    expect(m.first, isA<MapView<String, dynamic>>());
  });

  test('a message that holds itself', () {
    List<Object?> loop = <Object?>[row(1)];
    loop.add(loop);
    List<Object?> out = PlainMessage.of(loop) as List<Object?>;
    expect(out.first, isA<LinkedHashMap<String, dynamic>>());
    expect(identical(out[1], out), isTrue);
  });

  test('each object is read once: many links and deep levels end', () {
    // each map links to all the others
    List<Map<String, dynamic>> all = <Map<String, dynamic>>[
      for (int i = 0; i < 30; i++) <String, dynamic>{'row': row(i)},
    ];
    for (Map<String, dynamic> m in all) {
      m['friends'] = all;
    }
    expect(PlainMessage.of(all), hasLength(30));
    Object shared = <Object?>[row(1)];
    Object plain = <Object?>[DateTime(2024)];
    Object deep = row(1);
    for (int i = 0; i < 60; i++) {
      shared = <Object?>[shared, shared];
      plain = <Object?>[plain, plain];
    }
    for (int i = 0; i < 50000; i++) {
      deep = <Object?>[deep];
    }
    List<Object?> out = PlainMessage.of(shared) as List<Object?>;
    expect(identical(out[0], out[1]), isTrue);
    expect(identical(PlainMessage.of(plain), plain), isTrue);
    expect(identical(PlainMessage.of(deep), deep), isFalse);
  });
}
