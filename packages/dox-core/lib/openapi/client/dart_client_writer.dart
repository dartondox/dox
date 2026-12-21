import 'package:dox_core/openapi/client/client_model.dart';
import 'package:dox_core/openapi/client/client_names.dart';
import 'package:dox_core/openapi/client/client_words.dart';
import 'package:dox_core/openapi/client/dart_client_runtime.dart';

/// Writes the Dart client: plain classes with `fromJson` and `toJson`.
class DartClientWriter {
  DartClientWriter(this.model);

  final ClientModel model;
  final StringBuffer _out = StringBuffer();

  /// the classes that an answer has
  Set<String> _answered = <String>{};

  String write() {
    _out
      ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND')
      ..writeln('// Made by Dox from the routes of the app.')
      ..writeln('// ignore_for_file: type=lint, unused_element')
      ..writeln()
      ..writeln("import 'dart:convert';")
      ..writeln("import 'dart:typed_data';")
      ..writeln()
      ..writeln("import 'package:http/http.dart' as http;")
      ..writeln()
      ..writeln('/// The routes of the app.')
      ..writeln('///')
      ..writeln('/// ```dart')
      ..writeln("/// final Api api = Api('https://example.com');")
      ..writeln('/// ```')
      ..writeln('class Api extends ApiBase {')
      ..writeln(
        '  Api(super.baseUrl, {super.token, super.headers, super.client});',
      );
    for (ClientGroup group in model.groups) {
      _out
        ..writeln()
        ..writeln(
          '  late final ${group.className} ${group.name} = '
          '${group.className}._(this);',
        );
    }
    _out.writeln('}');
    model.groups.forEach(_group);
    _answered = model.answered();
    model.objects.values.forEach(_object);
    model.choices.values.forEach(_choice);
    _out
      ..writeln()
      ..write(dartClientRuntime);
    return _out.toString();
  }

  void _group(ClientGroup group) {
    _out
      ..writeln()
      ..writeln('class ${group.className} {')
      ..writeln('  ${group.className}._(this._api);')
      ..writeln()
      ..writeln('  final ApiBase _api;');
    group.operations.forEach(_operation);
    _out.writeln('}');
  }

  void _operation(ClientOperation op) {
    ClientNames names = ClientNames(ClientWords.arguments);
    List<String> args = <String>[];
    String path = _text(op.path);
    for (ClientField param in op.params) {
      String name = names.unique(ClientNames.camel(param.key));
      args.add('${_type(param.type)} $name');
      path = path.replaceAll(
        '{${param.key}}',
        '\${ApiBase._part(${_encode(param.type, name, local: true)})}',
      );
    }
    List<String> call = <String>["'${op.method}'", path];
    ClientType? body = op.body;
    String? bodyCall;
    if (body != null) {
      String name = names.unique('body');
      args.add('${_type(body)} $name');
      bodyCall =
          '${op.multipart ? 'form' : 'body'}: '
          '${_encode(body, name, local: true)}';
    }
    if (op.query.isNotEmpty) {
      List<String> named = <String>[];
      List<String> values = <String>[];
      for (ClientField field in op.query) {
        String name = names.unique(ClientNames.camel(field.key));
        bool must = field.required && !field.type.nullable;
        ClientType type = must ? field.type : field.type.orNull();
        named.add('${must ? 'required ' : ''}${_type(type)} $name');
        values.add('${_text(field.key)}: ${_encode(type, name, local: true)}');
      }
      args.add('{${named.join(', ')}}');
      call.add('query: <String, Object?>{${values.join(', ')}}');
    }
    if (bodyCall != null) call.add(bodyCall);
    ClientType? answer = op.answer;
    bool file = answer?.kind == ClientKind.binary;
    String result = file
        ? 'Uint8List'
        : answer == null
        ? 'void'
        : _type(answer);
    // text is not decoded: it can look like JSON, and it can be empty
    bool text = answer?.kind == ClientKind.text;
    String send =
        'await _api.${file
            ? '_download'
            : text
            ? '_text'
            : '_send'}'
        '(${call.join(', ')})';
    _out.writeln();
    _doc(op.doc, '  ');
    if (op.deprecated) _out.writeln('  @deprecated');
    _out.writeln('  Future<$result> ${op.name}(${args.join(', ')}) async {');
    if (answer == null) {
      _out.writeln('    $send;');
    } else if (file || text || answer.kind == ClientKind.any) {
      _out.writeln('    return $send;');
    } else {
      _out
        ..writeln('    final Object? json = $send;')
        ..writeln('    return ${_decode(answer, 'json')};');
    }
    _out.writeln('  }');
  }

  void _object(ClientObject object) {
    ClientNames names = ClientNames(ClientWords.members);
    Map<ClientField, String> fields = <ClientField, String>{
      for (ClientField field in object.fields)
        field: names.unique(ClientNames.camel(field.key)),
    };
    String name = object.name;
    _out.writeln();
    _doc(object.doc, '');
    _out
      ..writeln('class $name {')
      ..writeln('  const $name({');
    fields.forEach((ClientField field, String key) {
      _out.writeln('    ${field.required ? 'required ' : ''}this.$key,');
    });
    bool read = !model.hasFile(ClientType(ClientKind.object, name: name));
    bool raw = read && _answered.contains(name);
    if (raw) _out.writeln('    this.json = const <String, dynamic>{},');
    _out.writeln('  });');
    if (read) {
      _out
        ..writeln()
        ..writeln('  factory $name.fromJson(Map<String, dynamic> json) {')
        ..writeln('    return $name(');
      fields.forEach((ClientField field, String key) {
        String value = _decode(_fieldType(field), 'json[${_text(field.key)}]');
        if (_isPatch(object, field)) {
          value =
              'json.containsKey(${_text(field.key)}) ? ApiValue($value) : null';
        }
        _out.writeln('      $key: $value,');
      });
      if (raw) _out.writeln('      json: json,');
      _out
        ..writeln('    );')
        ..writeln('  }');
    }
    fields.forEach((ClientField field, String key) {
      _out.writeln();
      _doc(field.doc, '  ');
      String type = _type(_fieldType(field));
      if (_isPatch(object, field)) type = 'ApiValue<$type>?';
      _out.writeln('  final $type $key;');
    });
    if (raw) {
      _out
        ..writeln()
        ..writeln('  /// The JSON of the answer, with the keys that this class')
        ..writeln('  /// has no field for. It is not part of [toJson].')
        ..writeln('  final Map<String, dynamic> json;');
    }
    _out
      ..writeln()
      ..writeln('  Map<String, dynamic> toJson() {')
      ..writeln('    return <String, dynamic>{');
    fields.forEach((ClientField field, String key) {
      String entry = _text(field.key);
      if (_isPatch(object, field)) {
        String value = _encode(field.type, '$key!.value');
        _out.writeln('      if ($key != null) $entry: $value,');
      } else if (field.required) {
        _out.writeln('      $entry: ${_encode(field.type, key)},');
      } else {
        // a field is not promoted by the null check, so it needs the `!`
        String value = _isSame(field.type)
            ? key
            : _encode(field.type.orNull(false), '$key!');
        _out.writeln('      if ($key != null) $entry: $value,');
      }
    });
    _out
      ..writeln('    };')
      ..writeln('  }')
      ..writeln('}');
  }

  /// true when the field needs an `ApiValue`: no value and `null` differ
  bool _isPatch(ClientObject object, ClientField field) {
    return object.patch && !field.required && field.type.nullable;
  }

  ClientType _fieldType(ClientField field) {
    return field.required ? field.type : field.type.orNull();
  }

  void _choice(ClientType choice) {
    ClientNames names = ClientNames(ClientWords.choices);
    String type = choice.name;
    List<String> items = <String>[
      for (String value in choice.values)
        '  ${names.unique(ClientNames.camel(value))}(${_text(value)})',
    ];
    // after the values, so a value `unknown` keeps its name
    String unknown = names.unique('unknown');
    _out
      ..writeln()
      ..writeln('enum $type {')
      ..writeln('${items.join(',\n')},')
      ..writeln(
        '  /// A value that this client does not know: the server has a',
      )
      ..writeln('  /// newer one. It can not be sent.')
      ..writeln('  $unknown(null);')
      ..writeln()
      ..writeln('  const $type(this._value);')
      ..writeln()
      ..writeln('  final String? _value;')
      ..writeln()
      ..writeln('  /// The text in the JSON.')
      ..writeln('  String get value {')
      ..writeln('    final String? text = _value;')
      ..writeln(
        "    if (text == null) throw ArgumentError('$type.$unknown is not sent');",
      )
      ..writeln('    return text;')
      ..writeln('  }')
      ..writeln()
      ..writeln('  static $type parse(Object? value) {')
      ..writeln('    for (final $type item in values) {')
      ..writeln('      if (item._value == value) return item;')
      ..writeln('    }')
      ..writeln('    return $unknown;')
      ..writeln('  }')
      ..writeln('}');
  }

  void _doc(String? text, String indent) {
    if (text == null || text.trim().isEmpty) return;
    for (String line in text.trim().split(RegExp(r'\r\n|\r|\n'))) {
      _out.writeln('$indent/// $line'.trimRight());
    }
  }

  String _type(ClientType type) {
    String name = switch (type.kind) {
      ClientKind.text => 'String',
      ClientKind.integer => 'int',
      ClientKind.number => 'double',
      ClientKind.boolean => 'bool',
      ClientKind.dateTime => 'DateTime',
      ClientKind.binary => 'ApiFile',
      ClientKind.choice || ClientKind.object => type.name,
      ClientKind.list => 'List<${_type(type.item!)}>',
      ClientKind.map => 'Map<String, ${_type(type.item!)}>',
      // ponytail: Dart has no union type. A sealed class per union would
      // give one, add it when an app returns two different models.
      ClientKind.union || ClientKind.any => 'Object?',
    };
    return type.nullable && !name.endsWith('?') ? '$name?' : name;
  }

  /// true when the JSON value is the Dart value
  bool _isSame(ClientType type) {
    return switch (type.kind) {
      ClientKind.text ||
      ClientKind.integer ||
      ClientKind.number ||
      ClientKind.boolean ||
      ClientKind.binary ||
      ClientKind.union ||
      ClientKind.any => true,
      ClientKind.list || ClientKind.map => _isSame(type.item!),
      ClientKind.dateTime || ClientKind.choice || ClientKind.object => false,
    };
  }

  /// the code that makes the Dart value from the JSON value [value]
  String _decode(ClientType type, String value, [int depth = 0]) {
    String mark = type.nullable ? '?' : '';
    String code;
    switch (type.kind) {
      case ClientKind.any || ClientKind.union || ClientKind.binary:
        return value;
      case ClientKind.text:
        return '$value as String$mark';
      case ClientKind.boolean:
        return '$value as bool$mark';
      case ClientKind.integer:
        return '($value as num$mark)$mark.toInt()';
      case ClientKind.number:
        return '($value as num$mark)$mark.toDouble()';
      case ClientKind.dateTime:
        code = 'DateTime.parse($value as String)';
      case ClientKind.choice:
        code = '${type.name}.parse($value)';
      case ClientKind.object:
        code = '${type.name}.fromJson($value as Map<String, dynamic>)';
      case ClientKind.list:
        String item = 'v$depth';
        code =
            '<${_type(type.item!)}>[for (final Object? $item in $value as '
            'List<dynamic>) ${_decode(type.item!, item, depth + 1)}]';
      case ClientKind.map:
        String item = 'v$depth';
        code =
            '<String, ${_type(type.item!)}>{for (final MapEntry<String, dynamic> '
            '$item in ($value as Map<String, dynamic>).entries) $item.key: '
            '${_decode(type.item!, '$item.value', depth + 1)}}';
    }
    return type.nullable ? '$value == null ? null : $code' : code;
  }

  /// the code that makes the JSON value from the Dart value [value]
  String _encode(
    ClientType type,
    String value, {
    int depth = 0,
    bool local = false,
  }) {
    if (_isSame(type)) return value;
    String mark = type.nullable ? '?' : '';
    switch (type.kind) {
      case ClientKind.dateTime:
        return '$value$mark.toUtc().toIso8601String()';
      case ClientKind.choice:
        return '$value$mark.value';
      case ClientKind.object:
        return '$value$mark.toJson()';
      default:
        String item = 'v$depth';
        String self = type.nullable && !local ? '$value!' : value;
        String code = type.kind == ClientKind.list
            ? '<Object?>[for (final ${_type(type.item!)} $item in $self) '
                  '${_encode(type.item!, item, depth: depth + 1, local: true)}]'
            : '<String, Object?>{for (final MapEntry<String, '
                  '${_type(type.item!)}> $item in $self.entries) $item.key: '
                  '${_encode(type.item!, '$item.value', depth: depth + 1)}}';
        return type.nullable ? '$value == null ? null : $code' : code;
    }
  }

  /// [text] as a Dart string
  String _text(String text) {
    String escaped = text
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll(r'$', r'\$')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r');
    return "'$escaped'";
  }
}
