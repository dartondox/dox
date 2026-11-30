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

  test('only a list that the plain map does not fit loses its type', () {
    List<Object?> out = PlainMessage.of(<Object>[
      <Map<String, dynamic>>[row(1)],
      <MapView<String, dynamic>>[row(2)],
      <MapView<String, dynamic>>{row(3)},
      <List<MapView<String, dynamic>>>[
        <MapView<String, dynamic>>[row(4)],
      ],
      <Map<String, List<Map<String, dynamic>>>>[
        <String, List<Map<String, dynamic>>>{
          'rows': <Map<String, dynamic>>[row(5)],
        },
      ],
    ]) as List<Object?>;
    expect(
      '$out',
      '[[{id: 1}], [{id: 2}], {{id: 3}}, [[{id: 4}]], '
          '[{rows: [{id: 5}]}]]',
    );
    expect(out[0], isA<List<Map<String, dynamic>>>());
    for (int i = 1; i < 5; i++) {
      expect('${out[i].runtimeType}', contains('<Object?>'));
    }
    Object? rows =
        ((out[4] as List<Object?>)[0] as Map<String, dynamic>)['rows'];
    expect(rows, isA<List<Map<String, dynamic>>>());
  });

  test('a list and a map that make their items on each read', () {
    Object? list = PlainMessage.of(_FreshRows());
    expect((list as List<Object?>)[0], isA<LinkedHashMap<String, dynamic>>());
    Object? map = PlainMessage.of(_FreshMap());
    expect(
      (map as Map<String, dynamic>)['a'],
      isA<LinkedHashMap<String, dynamic>>(),
    );
  });

  test('a set of another class, and one that gives itself', () {
    for (Set<Object?> set in <Set<Object?>>[
      HashSet<Object?>()..add(row(1)),
      LinkedHashSet<Object?>.identity()..add(row(1)),
    ]) {
      Object? out = PlainMessage.of(set);
      expect('$out', '{{id: 1}}');
      expect('${out.runtimeType}', '_Set<Object?>');
      expect(set, hasLength(1));
    }
  });

  test('an equality of its own: it throws, and loses nothing', () {
    Map<String, Object> map = LinkedHashMap<String, Object>.identity();
    map[String.fromCharCode(107)] = row(1);
    map[String.fromCharCodes(<int>[107])] = row(2);
    if (map.length == 2) {
      expect(() => PlainMessage.of(map), throwsArgumentError);
    }
  });

  test('all: each part is a copy with no type', () {
    Object? out = PlainMessage.of(<MapView<String, dynamic>>[], all: true);
    expect('${out.runtimeType}', 'List<Object?>');
  });

  test('rows with equal values stay apart', () {
    _EqualRow a = _EqualRow(1);
    _EqualRow b = _EqualRow(2);
    expect('${PlainMessage.of(<Object>[a, b])}', '[{id: 1}, {id: 2}]');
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

/// makes a new row on each read, like a result set of sqlite3
class _FreshRows extends ListBase<Map<String, dynamic>> {
  @override
  int length = 2;

  @override
  Map<String, dynamic> operator [](int index) => row(index);

  @override
  void operator []=(int index, Map<String, dynamic> value) {}
}

class _FreshMap extends MapBase<String, dynamic> {
  @override
  Iterable<String> get keys => <String>['a'];

  @override
  dynamic operator [](Object? key) => row(1);

  @override
  void operator []=(String key, dynamic value) {}

  @override
  void clear() {}

  @override
  dynamic remove(Object? key) => null;
}

/// equal to all the others
class _EqualRow extends MapView<String, dynamic> {
  _EqualRow(int id) : super(<String, dynamic>{'id': id});

  @override
  bool operator ==(Object other) => other is _EqualRow;

  @override
  int get hashCode => 1;
}
