import 'package:dox_core/openapi/client/client_model.dart';
import 'package:dox_core/openapi/client/client_names.dart';
import 'package:dox_core/openapi/client/client_words.dart';

/// Reads the OpenAPI document into a [ClientModel].
///
/// A type is never more exact than the document. A schema that this class
/// does not know becomes [ClientKind.any].
class ClientReader {
  ClientReader(this.document);

  final Map<String, dynamic> document;

  final ClientModel _model = ClientModel();
  final ClientNames _names = ClientNames(ClientWords.classes);

  /// the class name of each schema in `components/schemas`
  final Map<String, String> _classes = <String, String>{};

  /// the method names of each controller
  final Map<String, ClientNames> _methods = <String, ClientNames>{};

  /// the named schemas that are being read, see [_plain]
  final Set<String> _open = <String>{};

  /// the class name of the choice with these values
  final Map<String, String> _choices = <String, String>{};

  static const String _refPrefix = '#/components/schemas/';
  static const String _validationError = 'ValidationError';
  static const ClientType _any = ClientType(ClientKind.any);

  Map<String, dynamic> get _schemas {
    Object? components = document['components'];
    Object? schemas = components is Map ? components['schemas'] : null;
    return schemas is Map<String, dynamic> ? schemas : <String, dynamic>{};
  }

  ClientModel read() {
    // named schemas first, so they get their own name
    for (String name in _schemas.keys) {
      if (name == _validationError) continue;
      _classes[name] = _names.unique(ClientNames.pascal(name));
    }
    Map<String, List<ClientOperation>> found =
        <String, List<ClientOperation>>{};
    Map<String, dynamic> paths = document['paths'];
    for (MapEntry<String, dynamic> path in paths.entries) {
      Map<String, dynamic> methods = path.value;
      for (MapEntry<String, dynamic> method in methods.entries) {
        if (method.key == 'parameters') continue;
        _operation(path.key, method.key, method.value, found);
      }
    }
    ClientNames fields = ClientNames(ClientWords.api);
    for (MapEntry<String, List<ClientOperation>> entry in found.entries) {
      String name = fields.unique(_groupName(entry.key, entry.value));
      String className = _names.unique('${ClientNames.pascal(name)}Api');
      _model.groups.add(
        ClientGroup(name, className)..operations.addAll(entry.value),
      );
    }
    return _model;
  }

  void _operation(
    String path,
    String method,
    Map<String, dynamic> json,
    Map<String, List<ClientOperation>> found,
  ) {
    // `UserController.store`, or `get_users` for a route with no controller
    String id = json['operationId'] ?? '${method}_$path';
    int dot = id.indexOf('.');
    String controller = dot < 0 ? 'routes' : id.substring(0, dot);
    String name = ClientNames.camel(id.substring(dot + 1));
    List<ClientOperation> group = found[controller] ??= <ClientOperation>[];
    ClientNames names = _methods[controller] ??= ClientNames(
      ClientWords.members,
    );
    ClientOperation op = ClientOperation(
      names.unique(name),
      method.toUpperCase(),
      path,
    );
    group.add(op);
    op.deprecated = json['deprecated'] == true;
    op.doc = <String>[
      ?json['summary'] as String?,
      ?json['description'] as String?,
    ].join('\n\n');
    String base = '${_short(controller)}${ClientNames.pascal(name)}';
    Object? parameters = json['parameters'];
    for (Object? item in parameters is List ? parameters : const <Object?>[]) {
      Map<String, dynamic> param = item as Map<String, dynamic>;
      Map<String, dynamic> schema = param['schema'] ?? <String, dynamic>{};
      ClientField field = ClientField(
        param['name'],
        _type(schema, '$base${ClientNames.pascal(param['name'])}'),
        required: param['required'] == true,
        doc: schema['description'],
      );
      (param['in'] == 'path' ? op.params : op.query).add(field);
    }
    _body(op, json['requestBody'], base);
    _answer(op, json['responses'], base);
  }

  void _body(ClientOperation op, Object? body, String base) {
    Object? content = body is Map ? body['content'] : null;
    if (content is! Map || content.isEmpty) return;
    op.multipart = content.keys.first == 'multipart/form-data';
    Object? first = content.values.first;
    ClientType type = _type(
      first is Map ? first['schema'] : null,
      '${base}Body',
    );
    op.body = type;
    if (op.method == 'PATCH') _model.objects[type.name]?.patch = true;
  }

  /// the body of all 2xx answers
  void _answer(
    ClientOperation op,
    Map<String, dynamic> responses,
    String base,
  ) {
    List<Map<String, dynamic>> schemas = <Map<String, dynamic>>[];
    bool empty = false;
    bool unknown = false;
    for (MapEntry<String, dynamic> entry in responses.entries) {
      if (!entry.key.startsWith('2')) continue;
      Object? content = entry.value['content'];
      Object? first = content is Map && content.isNotEmpty
          ? content.values.first
          : null;
      Object? schema = first is Map ? first['schema'] : null;
      // a 204 never has a body, whatever the document says
      if (entry.key == '204') {
        empty = true;
      } else if (schema is Map<String, dynamic>) {
        schemas.add(schema);
      } else {
        // the document does not say if there is a body
        unknown = true;
      }
    }
    if (schemas.isEmpty && !unknown) return;
    ClientType type = unknown
        ? _any
        : _type(
            schemas.length == 1
                ? schemas.first
                : <String, dynamic>{'anyOf': schemas},
            '${base}Response',
          );
    op.answer = empty ? type.orNull() : type;
  }

  String _short(String controller) {
    String name = ClientNames.pascal(controller);
    return name.endsWith('Controller') && name != 'Controller'
        ? name.substring(0, name.length - 'Controller'.length)
        : name;
  }

  /// `UserController` gives `user`, or `users` when the paths of its routes
  /// have the word `users`.
  String _groupName(String controller, List<ClientOperation> operations) {
    String name = ClientNames.camel(_short(controller));
    List<String> plurals = <String>[
      '${name}s',
      '${name}es',
      if (name.endsWith('y')) '${name.substring(0, name.length - 1)}ies',
    ];
    for (ClientOperation op in operations) {
      for (String part in op.path.split('/')) {
        if (part.isEmpty || part.startsWith('{')) continue;
        String word = ClientNames.camel(part);
        if (plurals.contains(word)) return word;
      }
    }
    return name;
  }

  /// The type of [schema]. An object or a choice with no name of its own
  /// gets [name].
  ClientType _type(Object? schema, String name) {
    if (schema is! Map<String, dynamic>) return _any;
    Object? ref = schema[r'$ref'];
    if (ref is String) return _named(ref.substring(_refPrefix.length));
    Object? options = schema['anyOf'] ?? schema['oneOf'];
    if (options is List) return _oneOf(options, name);
    Object? type = schema['type'];
    if (type is List) {
      List<Object?> rest = <Object?>[
        for (Object? item in type)
          if (item != 'null') item,
      ];
      if (rest.length != 1) return _any;
      ClientType plain = _type(<String, dynamic>{
        ...schema,
        'type': rest.first,
      }, name);
      return rest.length == type.length ? plain : plain.orNull();
    }
    switch (type) {
      case 'string':
        return _text(schema, name);
      case 'integer':
        return const ClientType(ClientKind.integer);
      case 'number':
        return const ClientType(ClientKind.number);
      case 'boolean':
        return const ClientType(ClientKind.boolean);
      case 'array':
        return ClientType(
          ClientKind.list,
          item: _type(schema['items'], '${name}Item'),
        );
      case 'object':
        Object? properties = schema['properties'];
        if (properties is Map && properties.isNotEmpty) {
          return _object(<Map<String, dynamic>>[schema], _names.unique(name));
        }
        return ClientType(
          ClientKind.map,
          item: _type(schema['additionalProperties'], '${name}Value'),
        );
    }
    return _any;
  }

  ClientType _text(Map<String, dynamic> schema, String name) {
    Object? format = schema['format'];
    if (format == 'binary') return const ClientType(ClientKind.binary);
    if (format == 'date-time') return const ClientType(ClientKind.dateTime);
    Object? values = schema['enum'];
    if (values is! List) return const ClientType(ClientKind.text);
    List<String> texts = <String>[
      for (Object? value in values)
        if (value is String) value,
    ];
    if (texts.isEmpty) return const ClientType(ClientKind.text);
    // the title is the name of the enum of the app. Without it, the same
    // values are one choice with the name of the first field that has them.
    Object? title = schema['title'];
    String key = <String>[if (title is String) title, ...texts].join('\n');
    String plain = title is String
        ? ClientNames.pascal(title)
        : name.endsWith('Item')
        ? name.substring(0, name.length - 'Item'.length)
        : name;
    String className = _choices[key] ??= _names.unique(plain);
    ClientType choice = ClientType(
      ClientKind.choice,
      name: className,
      values: texts,
    );
    _model.choices[className] = choice;
    return choice;
  }

  /// a schema of `components/schemas`
  ClientType _named(String name) {
    Object? schema = _schemas[name];
    String? className = _classes[name];
    if (schema is! Map<String, dynamic> || className == null) return _any;
    Object? properties = schema['properties'];
    if (schema['type'] != 'object' ||
        properties is! Map ||
        properties.isEmpty) {
      return _plain(name, schema, className);
    }
    if (_model.objects.containsKey(className)) {
      return ClientType(ClientKind.object, name: className);
    }
    return _object(<Map<String, dynamic>>[schema], className);
  }

  /// a schema of `components/schemas` that is not an object with fields. It
  /// can hold itself, like a map of itself: that inner one is any JSON.
  ClientType _plain(
    String name,
    Map<String, dynamic> schema,
    String className,
  ) {
    if (!_open.add(name)) return _any;
    try {
      return _type(schema, className);
    } finally {
      _open.remove(name);
    }
  }

  ClientType _oneOf(List<Object?> options, String name) {
    List<Map<String, dynamic>> rest = <Map<String, dynamic>>[
      for (Object? option in options)
        if (option is Map<String, dynamic> && option['type'] != 'null') option,
    ];
    bool nullable = rest.length < options.length || rest.any(_allowsNull);
    ClientType type;
    if (rest.length == 1) {
      type = _type(rest.first, name);
    } else if (_areObjects(rest)) {
      type = _object(rest, _names.unique(name));
    } else {
      Map<String, ClientType> found = <String, ClientType>{};
      for (Map<String, dynamic> option in rest) {
        ClientType item = _type(option, name);
        if (item.kind == ClientKind.any) return _any;
        // `null` is for the whole union, not for each option
        nullable = nullable || item.nullable;
        ClientType plain = item.orNull(false);
        found[plain.key] = plain;
      }
      type = found.length == 1
          ? found.values.first
          : ClientType(ClientKind.union, options: found.values.toList());
    }
    return nullable ? type.orNull() : type;
  }

  /// true when [schema] says `type: [..., 'null']`
  bool _allowsNull(Map<String, dynamic> schema) {
    Object? type = schema['type'];
    return type is List && type.contains('null');
  }

  /// true when all of [schemas] are objects with no name of their own
  bool _areObjects(List<Map<String, dynamic>> schemas) {
    for (Map<String, dynamic> schema in schemas) {
      Object? properties = schema['properties'];
      if (properties is! Map || properties.isEmpty) return false;
    }
    return schemas.isNotEmpty;
  }

  /// One class for [variants]. With more than one, a key is required when
  /// all have it, and its type is kept when all agree.
  ClientType _object(List<Map<String, dynamic>> variants, String name) {
    ClientObject object = ClientObject(
      name,
      doc: variants.first['description'],
    );
    // before the fields: a class can hold itself
    _model.objects[name] = object;
    Set<String> keys = <String>{};
    for (Map<String, dynamic> variant in variants) {
      Map<String, dynamic> properties = variant['properties'];
      keys.addAll(properties.keys);
      object.open = object.open || variant['additionalProperties'] == true;
    }
    for (String key in keys) {
      object.fields.add(_field(variants, key, name));
    }
    return ClientType(ClientKind.object, name: name);
  }

  ClientField _field(
    List<Map<String, dynamic>> variants,
    String key,
    String name,
  ) {
    bool required = true;
    bool known = true;
    String? doc;
    Map<String, Object?> schemas = <String, Object?>{};
    for (Map<String, dynamic> variant in variants) {
      Object? schema = variant['properties'][key];
      Object? always = variant['required'];
      required = required && always is List && always.contains(key);
      if (schema != null) {
        schemas['$schema'] = schema;
        if (schema is Map) doc ??= schema['description'];
      } else if (variant['additionalProperties'] == true) {
        // this variant can have the key too, with any value
        known = false;
      }
    }
    String typeName = '$name${ClientNames.pascal(key)}';
    ClientType type = !known
        ? _any
        : _type(
            schemas.length == 1
                ? schemas.values.first
                : <String, dynamic>{'anyOf': schemas.values.toList()},
            typeName,
          );
    return ClientField(key, type, required: required, doc: doc);
  }
}
