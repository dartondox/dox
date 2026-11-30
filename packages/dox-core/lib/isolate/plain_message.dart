import 'dart:collection';
import 'dart:typed_data';

/// Makes a message that a `SendPort` can send to another isolate group.
///
/// Only core types can go to another group. A map of another class (like
/// a row of the database drivers) can not, also when all its values can.
/// So [of] makes a plain map of each such map, also in lists, sets and
/// maps. All the rest stays the same object.
///
/// Internal: `IsolateBus` uses it. Apps do not call it.
class PlainMessage {
  PlainMessage._();

  /// the lists, sets and maps that are open now: a message can hold itself
  final Set<Object> _open = HashSet<Object>.identity();

  /// [message] with plain maps. The same object when it has no other map.
  static Object? of(Object? message) => PlainMessage._()._plain(message);

  Object? _plain(Object? v) {
    if (v is TypedData || (v is! List && v is! Set && v is! Map)) return v;
    Object open = v as Object;
    if (!_open.add(open)) return v;
    try {
      return switch (v) {
        List<Object?>() => _list(v),
        Set<Object?>() => _set(v),
        Map<Object?, Object?>() => _map(v),
        _ => v,
      };
    } finally {
      _open.remove(open);
    }
  }

  List<Object?> _list(List<Object?> list) {
    List<Object?>? out;
    for (int i = 0; i < list.length; i++) {
      Object? plain = _plain(list[i]);
      // toList keeps the type of the list, eg. List<Map<String, dynamic>>
      if (!identical(plain, list[i])) (out ??= list.toList())[i] = plain;
    }
    return out ?? list;
  }

  Set<Object?> _set(Set<Object?> set) {
    List<Object?> plain = set.map(_plain).toList();
    int i = 0;
    bool same = set.every((Object? v) => identical(v, plain[i++]));
    if (same) return set;
    // toSet keeps the type of the set
    Set<Object?> out = set.toSet()..clear();
    // not addAll: it wants a list of the exact type
    for (Object? v in plain) {
      out.add(v);
    }
    return out;
  }

  Map<Object?, Object?> _map(Map<Object?, Object?> map) {
    bool same = map is LinkedHashMap;
    // ponytail: Dart can not read K and V of a map, so a map that changes
    // is a Map<String, dynamic> or a Map<Object?, Object?>. Read a more
    // exact type with cast().
    Map<Object?, Object?> out = map is Map<String, dynamic>
        ? <String, dynamic>{}
        : <Object?, Object?>{};
    for (MapEntry<Object?, Object?> e in map.entries) {
      Object? plain = _plain(e.value);
      if (!identical(plain, e.value)) same = false;
      out[e.key] = plain;
    }
    return same ? map : out;
  }
}
