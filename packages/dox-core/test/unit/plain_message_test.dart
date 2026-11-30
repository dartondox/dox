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

  test('it does not change the message, and one that holds itself ends', () {
    List<Object?> loop = <Object?>[row(1)];
    loop.add(loop);
    List<Object?> out = PlainMessage.of(loop) as List<Object?>;
    expect(loop.first, isA<MapView<String, dynamic>>());
    expect(out.first, isA<LinkedHashMap<String, dynamic>>());
    expect(identical(out[1], loop), isTrue);
  });
}
