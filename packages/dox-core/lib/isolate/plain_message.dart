import 'dart:collection';
import 'dart:typed_data';

/// Makes a message that a `SendPort` can send to another isolate group.
///
/// Only core types can go to another group. A map of another class (like
/// a row of the database drivers) can not, also when all its values can.
/// So [of] makes a plain map of each such map, also in lists, sets and
/// the values of maps. All the rest stays the same object. Each object is
/// read once, also when it is in many places or holds itself.
///
/// Internal: `IsolateBus` uses it. Apps do not call it.
class PlainMessage {
  PlainMessage._(this._typed);

  /// keep the type of a list or a set, eg. `List<Map<String, dynamic>>`
  final bool _typed;

  /// each list, set and map to copy, and its copy
  final Map<Object, Object> _copies = HashMap<Object, Object>.identity();

  /// the ones with an empty copy
  final List<Object> _todo = <Object>[];

  /// [message] with plain maps. The same object when it has no other map.
  static Object? of(Object? message) {
    if (!_isOpen(message)) return message;
    Set<Object> changed = _changed(message as Object);
    if (!changed.contains(message)) return message;
    try {
      return PlainMessage._(true)._copy(message, changed);
    } on TypeError {
      // a plain map does not fit the type of a list or a set that holds it
      return PlainMessage._(false)._copy(message, changed);
    }
  }

  /// a list, set or map, so it can hold a map
  static bool _isOpen(Object? v) =>
      v is! TypedData && (v is List || v is Set || v is Map);

  static Iterable<Object?> _items(Object v) => switch (v) {
    Map<Object?, Object?>() => v.values,
    _ => v as Iterable<Object?>,
  };

  /// The maps of another class in [message], and all that hold one.
  static Set<Object> _changed(Object message) {
    Map<Object, List<Object>> holders =
        HashMap<Object, List<Object>>.identity();
    holders[message] = <Object>[];
    List<Object> todo = <Object>[message];
    List<Object> up = <Object>[];
    while (todo.isNotEmpty) {
      Object v = todo.removeLast();
      if (v is Map && v is! LinkedHashMap) up.add(v);
      for (Object? item in _items(v)) {
        if (!_isOpen(item)) continue;
        List<Object>? known = holders[item as Object];
        if (known == null) {
          holders[item] = <Object>[v];
          todo.add(item);
        } else {
          known.add(v);
        }
      }
    }
    Set<Object> changed = HashSet<Object>.identity();
    while (up.isNotEmpty) {
      Object v = up.removeLast();
      if (changed.add(v)) up.addAll(holders[v]!);
    }
    return changed;
  }

  Object _copy(Object message, Set<Object> changed) {
    Object out = _start(message);
    while (_todo.isNotEmpty) {
      Object v = _todo.removeLast();
      Object? copy = _copies[v];
      Object? plain(Object? item) =>
          changed.contains(item) ? _start(item as Object) : item;
      switch (v) {
        case List<Object?>():
          List<Object?> list = copy as List<Object?>;
          for (int i = 0; i < v.length; i++) {
            list[i] = plain(v[i]);
          }
        case Set<Object?>():
          Set<Object?> set = copy as Set<Object?>;
          for (Object? item in v) {
            set.add(plain(item));
          }
        case Map<Object?, Object?>():
          Map<Object?, Object?> map = copy as Map<Object?, Object?>;
          for (MapEntry<Object?, Object?> e in v.entries) {
            map[e.key] = plain(e.value);
          }
      }
    }
    return out;
  }

  /// the copy of [v], filled later
  Object _start(Object v) {
    Object? known = _copies[v];
    if (known != null) return known;
    _todo.add(v);
    return _copies[v] = switch (v) {
      List<Object?>() => _typed ? v.toList() : List<Object?>.of(v),
      Set<Object?>() => _typed ? (v.toSet()..clear()) : <Object?>{},
      // ponytail: Dart can not read K and V of a map, so the copy is a
      // Map<String, dynamic> or a Map<Object?, Object?>. Read a more exact
      // type with cast().
      Map<String, dynamic>() => <String, dynamic>{},
      _ => <Object?, Object?>{},
    };
  }
}
