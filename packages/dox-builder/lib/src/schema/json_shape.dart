/// Builds the JSON Schema of an object from what the code surely writes.
///
/// A key that is always written is `required`. A key that only some paths
/// write is optional. A key that can not be read from the code makes the
/// object [open]: it can have more keys, and one of them may replace a key
/// that was written before.
class JsonShape {
  JsonShape();

  /// The shape of an inline object [schema].
  JsonShape.of(Map<String, dynamic> schema) {
    merge(schema);
    open = schema['properties'] == null || isOpen(schema);
  }

  final Map<String, Map<String, dynamic>> properties =
      <String, Map<String, dynamic>>{};
  final Set<String> required = <String>{};

  /// true when the object can have keys that are not in [properties]
  bool open = false;

  static const Map<String, dynamic> nullType = <String, dynamic>{
    'type': 'null',
  };

  /// true when [schema] says that more keys can come
  static bool isOpen(Map<String, dynamic> schema) {
    return schema['additionalProperties'] == true;
  }

  /// true for `{'type': 'null'}`
  static bool isNull(Map<String, dynamic> schema) {
    return schema['type'] == 'null';
  }

  /// Writes [key]. When it is not [certain] that this write runs, the old
  /// type stays possible too.
  void write(String key, Map<String, dynamic> schema, {bool certain = true}) {
    Map<String, dynamic>? before = properties[key];
    if (certain || before == null) {
      properties[key] = schema;
    } else {
      properties[key] = union(<Map<String, dynamic>>[before, schema]);
    }
    if (certain) required.add(key);
  }

  /// A write with a key that is not known. It may replace any key so far.
  void writeUnknown() {
    open = true;
    for (String key in properties.keys.toList()) {
      properties[key] = <String, dynamic>{};
    }
  }

  /// Writes the keys of the object [schema].
  void merge(Map<String, dynamic> schema, {bool certain = true}) {
    Object? always = schema['required'];
    Object? keys = schema['properties'];
    if (keys is! Map<String, dynamic>) return;
    for (MapEntry<String, dynamic> entry in keys.entries) {
      write(
        entry.key,
        entry.value as Map<String, dynamic>,
        certain: certain && always is List && always.contains(entry.key),
      );
    }
  }

  /// The object schema.
  Map<String, dynamic> toSchema() {
    return <String, dynamic>{
      'type': 'object',
      'properties': properties,
      if (required.isNotEmpty) 'required': required.toList(),
      if (open) 'additionalProperties': true,
    };
  }

  /// One schema for a value that has one of [schemas].
  static Map<String, dynamic> union(List<Map<String, dynamic>> schemas) {
    Map<String, Map<String, dynamic>> found = <String, Map<String, dynamic>>{};
    bool nullable = false;
    for (Map<String, dynamic> schema in schemas) {
      if (isNull(schema)) {
        nullable = true;
        continue;
      }
      if (schema.isEmpty) return <String, dynamic>{};
      Map<String, dynamic> plain = withoutNull(schema);
      nullable = nullable || !identical(plain, schema);
      Object? choices = plain.length == 1 ? plain['anyOf'] : null;
      for (Object? choice in choices is List ? choices : <Object?>[plain]) {
        found['$choice'] = choice as Map<String, dynamic>;
      }
    }
    if (found.isEmpty) return nullType;
    Map<String, dynamic> result = found.length == 1
        ? found.values.first
        : <String, dynamic>{'anyOf': found.values.toList()};
    return nullable ? orNull(result) : result;
  }

  /// [schema] that also allows `null`.
  static Map<String, dynamic> orNull(Map<String, dynamic> schema) {
    if (schema.isEmpty || !identical(withoutNull(schema), schema)) {
      return schema;
    }
    Object? type = schema['type'];
    if (type == 'null') return schema;
    if (type is String) {
      return <String, dynamic>{
        ...schema,
        'type': <String>[type, 'null'],
      };
    }
    Object? choices = schema.length == 1 ? schema['anyOf'] : null;
    return <String, dynamic>{
      'anyOf': <Map<String, dynamic>>[
        if (choices is List)
          ...choices.cast<Map<String, dynamic>>()
        else
          schema,
        nullType,
      ],
    };
  }

  /// [schema] without `null`. The same object when it has none.
  static Map<String, dynamic> withoutNull(Map<String, dynamic> schema) {
    Object? type = schema['type'];
    if (type is List && type.contains('null')) {
      List<Object?> rest = <Object?>[
        for (Object? name in type)
          if (name != 'null') name,
      ];
      return <String, dynamic>{
        ...schema,
        'type': rest.length == 1 ? rest.first : rest,
      };
    }
    Object? choices = schema['anyOf'];
    if (choices is! List) return schema;
    List<Map<String, dynamic>> rest = <Map<String, dynamic>>[
      for (Object? choice in choices)
        if (choice is Map<String, dynamic> && !isNull(choice)) choice,
    ];
    if (rest.length == choices.length) return schema;
    if (rest.length == 1 && schema.length == 1) return rest.first;
    return <String, dynamic>{...schema, 'anyOf': rest};
  }

  /// the most parts that a schema may have, see [isBig]
  static const int _maxParts = 2000;

  /// true when [schema] is too big for the docs. A few methods that use
  /// each other's maps many times can make a schema with no end.
  static bool isBig(Map<String, dynamic> schema) {
    return _parts(schema, _maxParts) < 0;
  }

  /// [left] minus the parts of [value]. It stops below zero.
  static int _parts(Object? value, int left) {
    int rest = left - 1;
    Iterable<Object?> parts = switch (value) {
      Map<String, dynamic>() => value.values,
      List<Object?>() => value,
      _ => const <Object?>[],
    };
    for (Object? part in parts) {
      if (rest < 0) return rest;
      rest = _parts(part, rest);
    }
    return rest;
  }

  /// true when [schema] does not tell what is inside: no schema, any
  /// value, an object with no known keys, or a list of such items.
  static bool isWeak(Map<String, dynamic>? schema) {
    if (schema == null) return true;
    if (schema.containsKey(r'$ref') || schema.containsKey('enum')) return false;
    Object? choices = schema['anyOf'];
    if (choices is List) {
      for (Object? choice in choices) {
        if (isWeak(choice as Map<String, dynamic>)) return true;
      }
      return false;
    }
    Object? type = withoutNull(schema)['type'];
    if (type == 'array') {
      return isWeak(schema['items'] as Map<String, dynamic>?);
    }
    if (type != 'object') return type == null;
    Object? keys = schema['properties'];
    if (keys is Map && keys.isNotEmpty) return false;
    Object? values = schema['additionalProperties'];
    return values is! Map<String, dynamic> || isWeak(values);
  }
}
