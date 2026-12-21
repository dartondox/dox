import 'dart:convert';

import 'package:dox_core/openapi/client/client_model.dart';
import 'package:dox_core/openapi/client/client_names.dart';
import 'package:dox_core/openapi/client/client_words.dart';
import 'package:dox_core/openapi/client/typescript_client_runtime.dart';

/// Writes the TypeScript client. The types have the keys of the JSON, so
/// nothing is changed at runtime. A date stays an ISO text.
class TypescriptClientWriter {
  TypescriptClientWriter(this.model);

  final ClientModel model;
  final StringBuffer _out = StringBuffer();

  static final RegExp _plainKey = RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$');

  String write() {
    _out
      ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND')
      ..writeln('// Made by Dox from the routes of the app.')
      ..writeln()
      ..write(typescriptClientRuntime.trimLeft());
    model.objects.values.forEach(_object);
    for (ClientType choice in model.choices.values) {
      _out
        ..writeln()
        ..writeln(
          'export type ${choice.name} = '
          '${choice.values.map(jsonEncode).join(' | ')};',
        );
    }
    model.groups.forEach(_group);
    _out
      ..writeln()
      ..writeln('/**')
      ..writeln(' * The routes of the app.')
      ..writeln(' *')
      ..writeln(" *     const api = new Api('https://example.com');")
      ..writeln(' */')
      ..writeln('export class Api extends ApiBase {');
    for (ClientGroup group in model.groups) {
      _out.writeln('  readonly ${group.name} = new ${group.className}(this);');
    }
    _out.writeln('}');
    return _out.toString();
  }

  void _object(ClientObject object) {
    _out.writeln();
    _doc(object.doc, '');
    _out.writeln('export interface ${object.name} {');
    for (ClientField field in object.fields) {
      _doc(field.doc, '  ');
      _out.writeln('  ${_field(field)};');
    }
    if (object.open) _out.writeln('  [key: string]: unknown;');
    _out.writeln('}');
  }

  void _group(ClientGroup group) {
    _out
      ..writeln()
      ..writeln('export class ${group.className} {')
      ..writeln('  private readonly _api: ApiBase;')
      ..writeln()
      ..writeln('  constructor(api: ApiBase) {')
      ..writeln('    this._api = api;')
      ..writeln('  }');
    group.operations.forEach(_operation);
    _out.writeln('}');
  }

  void _operation(ClientOperation op) {
    ClientNames names = ClientNames(ClientWords.arguments);
    List<String> args = <String>[];
    String path = op.path
        .replaceAll(r'\', r'\\')
        .replaceAll('`', r'\`')
        .replaceAll(r'$', r'\$');
    for (ClientField param in op.params) {
      String name = names.unique(ClientNames.camel(param.key));
      args.add('$name: ${_type(param.type)}');
      path = path.replaceAll('{${param.key}}', '\${ApiBase.part($name)}');
    }
    List<String> call = <String>[];
    ClientType? body = op.body;
    if (body != null) {
      String name = names.unique('body');
      args.add('$name: ${_type(body)}');
      call.add('${op.multipart ? 'form' : 'body'}: $name');
    }
    if (op.query.isNotEmpty) {
      String name = names.unique('query');
      bool must = false;
      for (ClientField field in op.query) {
        must = must || field.required;
      }
      String fields = op.query.map(_field).join('; ');
      // optional, not `= {}`: `{}` has a `constructor` and a `toString`
      args.add('$name${must ? '' : '?'}: { $fields }');
      call.add('query: $name');
    }
    ClientType? answer = op.answer;
    if (answer?.kind == ClientKind.binary) call.add('blob: true');
    if (answer?.kind == ClientKind.text) call.add('text: true');
    String result = answer == null ? 'void' : _type(answer);
    String more = call.isEmpty ? '' : ', { ${call.join(', ')} }';
    _out.writeln();
    _doc(op.doc, '  ', deprecated: op.deprecated);
    _out
      ..writeln('  ${op.name}(${args.join(', ')}): Promise<$result> {')
      ..writeln("    return this._api.send('${op.method}', `$path`$more);")
      ..writeln('  }');
  }

  String _field(ClientField field) {
    String key = _plainKey.hasMatch(field.key)
        ? field.key
        : jsonEncode(field.key);
    return '$key${field.required ? '' : '?'}: ${_type(field.type)}';
  }

  void _doc(String? text, String indent, {bool deprecated = false}) {
    List<String> lines = <String>[
      if (text != null && text.trim().isNotEmpty)
        ...text
            .trim()
            .replaceAll('*/', '*\\/')
            .split(RegExp(r'\r\n|[\r\n\u2028\u2029]')),
      if (deprecated) '@deprecated',
    ];
    if (lines.isEmpty) return;
    if (lines.length == 1) {
      _out.writeln('$indent/** ${lines.first} */');
      return;
    }
    _out.writeln('$indent/**');
    for (String line in lines) {
      _out.writeln('$indent * $line'.trimRight());
    }
    _out.writeln('$indent */');
  }

  String _type(ClientType type) {
    String name = switch (type.kind) {
      ClientKind.text || ClientKind.dateTime => 'string',
      ClientKind.integer || ClientKind.number => 'number',
      ClientKind.boolean => 'boolean',
      ClientKind.binary => 'Blob',
      ClientKind.choice || ClientKind.object => type.name,
      ClientKind.list => '${_wrapped(_type(type.item!))}[]',
      ClientKind.map => 'Record<string, ${_type(type.item!)}>',
      ClientKind.union => type.options.map(_type).join(' | '),
      ClientKind.any => 'unknown',
    };
    return type.nullable && type.kind != ClientKind.any ? '$name | null' : name;
  }

  String _wrapped(String type) {
    return type.contains(' | ') ? '($type)' : type;
  }
}
