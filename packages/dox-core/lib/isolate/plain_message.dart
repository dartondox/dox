import 'dart:collection';
import 'dart:typed_data';

/// Makes a message that a `SendPort` can send to another isolate group.
///
/// Only core types can go to another group. A map of another class (like
/// a row of the database drivers) can not, also when all its values can.
/// So [of] makes a plain map of each such map, also in lists, sets and
/// the values of maps. All the rest stays the same object. Each list, set
/// and map is read once, also when it is in many places or holds itself.
///
/// Internal: `IsolateBus` uses it. Apps do not call it.
class PlainMessage {
  PlainMessage._(this._all);

  /// copy all lists, sets and maps, with no types
  final bool _all;

  /// each list, set and map of the message
  final Map<Object, _Part> _parts = HashMap<Object, _Part>.identity();

  /// the parts in [_parts], in the order they were found
  final List<_Part> _found = <_Part>[];

  /// [message] with plain maps. The same object when it has no other map.
  /// A list or a set keeps its type when the plain maps fit in it.
  ///
  /// With [all], each list, set and map is copied and has no type, eg. a
  /// `List<Object?>`. It also sends a set of another class and an empty
  /// list that has a row class as its type.
  static Object? of(Object? message, {bool all = false}) {
    return _isOpen(message)
        ? PlainMessage._(all)._convert(message as Object)
        : message;
  }

  /// a list, set or map, so it can hold a map
  static bool _isOpen(Object? v) =>
      v is! TypedData && (v is List || v is Set || v is Map);

  Object _convert(Object message) {
    _Part root = _part(message);
    // the list grows in the loop
    for (int i = 0; i < _found.length; i++) {
      _read(_found[i]);
    }
    _markChanged();
    if (!root.changed) return message;
    if (!_all) _markUntyped();
    for (_Part p in _found) {
      if (p.changed) p.copy = _empty(p);
    }
    for (_Part p in _found) {
      if (p.changed) _fill(p);
    }
    return root.copy!;
  }

  _Part _part(Object v) {
    _Part? known = _parts[v];
    if (known != null) return known;
    _Part part = _Part(v);
    _found.add(part);
    return _parts[v] = part;
  }

  void _read(_Part p) {
    Object v = p.value;
    if (v is Map) {
      for (MapEntry<Object?, Object?> e in v.entries) {
        p.keys.add(e.key);
        p.items.add(e.value);
      }
    } else {
      p.items.addAll(v as Iterable<Object?>);
    }
    for (int i = 0; i < p.items.length; i++) {
      Object? item = p.items[i];
      if (!_isOpen(item)) continue;
      _Part part = _part(item as Object);
      part.holders.add(p);
      p.items[i] = part;
    }
  }

  /// the maps of another class, and all that hold one
  void _markChanged() {
    List<_Part> todo = <_Part>[
      for (_Part p in _found)
        if (_all || (p.value is Map && p.value is! LinkedHashMap)) p,
    ];
    while (todo.isNotEmpty) {
      _Part p = todo.removeLast();
      if (p.changed) continue;
      p.changed = true;
      todo.addAll(p.holders);
    }
  }

  /// the lists and sets that the copies in them do not fit
  void _markUntyped() {
    List<_Part> todo = <_Part>[
      for (_Part p in _found)
        if (p.changed && p.value is Map) p,
    ];
    while (todo.isNotEmpty) {
      _Part p = todo.removeLast();
      for (_Part holder in p.holders) {
        if (holder.untyped || holder.value is Map) continue;
        if (_fits(holder, p)) continue;
        holder.untyped = true;
        todo.add(holder);
      }
    }
  }

  /// true when a list or set of the type of [holder] takes the copy of [p]
  bool _fits(_Part holder, _Part p) {
    List<Object?> probe = (holder.value as Iterable<Object?>).take(0).toList();
    try {
      probe.add(_empty(p));
      return true;
    } on TypeError {
      return false;
    }
  }

  /// an empty copy of [p]
  Object _empty(_Part p) {
    bool typed = !_all && !p.untyped;
    return switch (p.value) {
      // take: so it is a plain list or set, and has the same type
      List<Object?> v => typed ? v.take(0).toList() : <Object?>[],
      Set<Object?> v => typed ? v.take(0).toSet() : <Object?>{},
      // ponytail: Dart can not read K and V of a map, so the copy is a
      // Map<String, dynamic> or a Map<Object?, Object?>. Read a more exact
      // type with cast().
      Map<String, dynamic>() => <String, dynamic>{},
      _ => <Object?, Object?>{},
    };
  }

  void _fill(_Part p) {
    Object copy = p.copy!;
    int length = p.items.length;
    if (copy is Map<Object?, Object?>) {
      for (int i = 0; i < length; i++) {
        copy[p.keys[i]] = _plain(p.items[i]);
      }
      if (copy.length == length) return;
    } else if (copy is Set<Object?>) {
      for (Object? item in p.items) {
        copy.add(_plain(item));
      }
      if (copy.length == length) return;
    } else {
      List<Object?> list = copy as List<Object?>;
      for (Object? item in p.items) {
        list.add(_plain(item));
      }
      return;
    }
    // a custom equality: the copy would lose a part of the message
    throw ArgumentError.value(p.value, 'message', 'has equal keys or items');
  }

  Object? _plain(Object? item) =>
      item is _Part ? (item.changed ? item.copy : item.value) : item;
}

/// a list, set or map of the message
class _Part {
  _Part(this.value);

  final Object value;

  /// the keys of a map
  final List<Object?> keys = <Object?>[];

  /// what it holds. A list, set or map in it is a [_Part].
  final List<Object?> items = <Object?>[];

  /// the parts that hold this one
  final List<_Part> holders = <_Part>[];

  bool changed = false;
  bool untyped = false;
  Object? copy;
}
