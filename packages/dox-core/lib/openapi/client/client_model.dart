/// What a value of the API is.
enum ClientKind {
  text,
  integer,
  number,
  boolean,
  dateTime,
  binary,
  choice,
  list,
  map,
  object,

  /// one of [ClientType.options]
  union,

  /// any JSON
  any,
}

/// The type of a value in the generated client.
class ClientType {
  const ClientType(
    this.kind, {
    this.nullable = false,
    this.item,
    this.name = '',
    this.values = const <String>[],
    this.options = const <ClientType>[],
  });

  final ClientKind kind;
  final bool nullable;

  /// The type of the items of a list, or of the values of a map.
  final ClientType? item;

  /// The class name of an object or a [ClientKind.choice].
  final String name;

  /// The values of a [ClientKind.choice].
  final List<String> values;

  /// The types of a [ClientKind.union].
  final List<ClientType> options;

  /// The same type that also allows `null`, or does not.
  ClientType orNull([bool nullable = true]) {
    return ClientType(
      kind,
      nullable: nullable,
      item: item,
      name: name,
      values: values,
      options: options,
    );
  }

  /// A text that is equal for equal types.
  String get key {
    return '$kind $nullable ${item?.key} $name '
        '${<String>[for (ClientType option in options) option.key]}';
  }
}

/// One field of an object, or one query parameter.
class ClientField {
  const ClientField(this.key, this.type, {this.required = false, this.doc});

  /// The name in the JSON.
  final String key;
  final ClientType type;

  /// True when the key is always there.
  final bool required;
  final String? doc;
}

/// One class or interface of the client.
class ClientObject {
  ClientObject(this.name, {this.doc});

  final String name;
  final String? doc;
  final List<ClientField> fields = <ClientField>[];

  /// True when the JSON can have more keys than [fields].
  bool open = false;

  /// True for the body of a PATCH: a missing key keeps the old value and
  /// `null` clears it, so the client must be able to send both.
  bool patch = false;
}

/// One route.
class ClientOperation {
  ClientOperation(this.name, this.method, this.path);

  final String name;

  /// The HTTP method in upper case.
  final String method;

  /// The path with `{param}` parts.
  final String path;
  final List<ClientField> params = <ClientField>[];
  final List<ClientField> query = <ClientField>[];
  ClientType? body;
  bool multipart = false;

  /// The answer, or null when it has no body.
  ClientType? answer;
  String? doc;
  bool deprecated = false;
}

/// The routes of one controller.
class ClientGroup {
  ClientGroup(this.name, this.className);

  /// The field of the client, like `users`.
  final String name;

  /// The class of the group, like `UsersApi`.
  final String className;
  final List<ClientOperation> operations = <ClientOperation>[];
}

/// Everything that a client writer needs.
class ClientModel {
  final List<ClientGroup> groups = <ClientGroup>[];

  /// The objects by class name.
  final Map<String, ClientObject> objects = <String, ClientObject>{};

  /// The choices by class name.
  final Map<String, ClientType> choices = <String, ClientType>{};

  /// The names of the classes that an answer has, also inside another class.
  Set<String> answered() {
    Set<String> seen = <String>{};
    void visit(ClientType? type) {
      if (type == null) return;
      ClientObject? object = type.kind == ClientKind.object
          ? objects[type.name]
          : null;
      if (object != null && seen.add(type.name)) {
        for (ClientField field in object.fields) {
          visit(field.type);
        }
      }
      visit(type.item);
      type.options.forEach(visit);
    }

    for (ClientGroup group in groups) {
      for (ClientOperation op in group.operations) {
        visit(op.answer);
      }
    }
    return seen;
  }

  /// True when the value is, or has, an uploaded or downloaded file. A class
  /// can hold itself, so [seen] has the classes that were looked at.
  bool hasFile(ClientType type, [Set<String>? seen]) {
    if (type.kind == ClientKind.binary) return true;
    seen ??= <String>{};
    ClientObject? object = type.kind == ClientKind.object
        ? objects[type.name]
        : null;
    if (object != null && seen.add(type.name)) {
      for (ClientField field in object.fields) {
        if (hasFile(field.type, seen)) return true;
      }
    }
    ClientType? item = type.item;
    if (item != null && hasFile(item, seen)) return true;
    for (ClientType option in type.options) {
      if (hasFile(option, seen)) return true;
    }
    return false;
  }
}
