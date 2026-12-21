import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:build/build.dart';
import 'package:source_gen/source_gen.dart';

import '../dto/dto_model.dart';
import '../openapi/annotation_reader.dart';
import 'dto_schema.dart';
import 'json_shape.dart';
import 'model_schema.dart';
import 'value_reader.dart';

/// Gives the resolved AST of an element, for example a method body.
class AstLoader {
  const AstLoader(this.resolver);

  final Resolver resolver;

  /// The AST node of [element], or null when it has none.
  Future<AstNode?> of(Element element) async {
    try {
      return await resolver.astNodeFor(element.firstFragment, resolve: true);
    } catch (_) {
      return null;
    }
  }
}

/// Turns Dart types into JSON Schema.
///
/// Models (`@DoxModel`), DTOs (`@Dto`) and `Pagination` go to
/// [components] once, and a `$ref` to them is returned.
class JsonSchemaReader {
  JsonSchemaReader(
    this.ast, {
    this.annotations = const AnnotationReader(),
    this.dto = const DtoJsonSchema(),
    this.model = const ModelSchema(),
    this.refPrefix = '#/components/schemas/',
    this.extended = const <String>{},
  });

  final AstLoader ast;
  final AnnotationReader annotations;
  final DtoJsonSchema dto;
  final ModelSchema model;

  /// Named schemas for `components/schemas`, by class name.
  final Map<String, Map<String, dynamic>> components =
      <String, Map<String, dynamic>>{};

  /// The class of each name in [components], to find two classes with
  /// one name.
  final Map<String, ClassElement> _owners = <String, ClassElement>{};

  /// Names of the classes that another class extends or implements, see
  /// [ValueReader.extended].
  final Set<String> extended;

  /// Reads the code of a value when its type does not tell enough.
  late final ValueReader values = ValueReader(this, extended: extended);

  /// Where a `$ref` points: `#/components/schemas/` for OpenAPI,
  /// `#/$defs/` for the JSON Schema of one DTO.
  final String refPrefix;

  static const Map<String, dynamic> _pagination = <String, dynamic>{
    'type': 'object',
    'properties': <String, dynamic>{
      'total': <String, dynamic>{'type': 'integer'},
      'per_page': <String, dynamic>{'type': 'integer'},
      'last_page': <String, dynamic>{'type': 'integer'},
      'current_page': <String, dynamic>{'type': 'integer'},
      'data': <String, dynamic>{'type': 'array', 'items': <String, dynamic>{}},
    },
  };

  /// The schema of [type], or null when it says nothing useful
  /// (`dynamic`, `Object`, `DoxResponse`, ...).
  /// `Future<T>` gives the schema of `T`. When [nullable] is true,
  /// `T?` allows `null` too. An app class with a `toJson()` gives what
  /// that method returns, unless [toJson] is false.
  Future<Map<String, dynamic>?> of(
    DartType type, {
    bool nullable = true,
    bool toJson = true,
  }) async {
    DartType real = values.bound(type);
    if (real is! InterfaceType) return null;
    if (real.isDartAsyncFuture || real.isDartAsyncFutureOr) {
      return of(real.typeArguments.first, nullable: nullable, toJson: toJson);
    }
    Map<String, dynamic>? schema = await _interface(real, toJson);
    if (schema == null) return null;
    bool isNullable =
        type.nullabilitySuffix == NullabilitySuffix.question ||
        real.nullabilitySuffix == NullabilitySuffix.question;
    return nullable && isNullable ? orNull(schema) : schema;
  }

  /// The `T` of a `Future<T>`, else [type].
  DartType valueType(DartType type) {
    return type is InterfaceType &&
            (type.isDartAsyncFuture || type.isDartAsyncFutureOr)
        ? valueType(type.typeArguments.first)
        : type;
  }

  /// [schema] that also allows `null`.
  Map<String, dynamic> orNull(Map<String, dynamic> schema) {
    return JsonShape.orNull(schema);
  }

  /// A `$ref` to the named schema [name].
  Map<String, dynamic> ref(String name) {
    return <String, dynamic>{r'$ref': '$refPrefix$name'};
  }

  /// The text of a `///` doc comment, or null.
  String? docText(String? comment) {
    if (comment == null) return null;
    List<String> lines = <String>[];
    for (String line in comment.split('\n')) {
      String text = line.trim();
      if (text.startsWith('///')) {
        text = text.substring(3);
      } else {
        text = text.replaceFirst(RegExp(r'^/\*\*?|\*/$|^\*'), '');
      }
      lines.add(text.startsWith(' ') ? text.substring(1) : text);
    }
    String text = lines.join('\n').trim();
    return text.isEmpty ? null : text;
  }

  /// The schema of a map literal, like `{'status': 'ok', 'id': id}`.
  Future<Map<String, dynamic>> mapLiteral(SetOrMapLiteral node) async {
    return (await values.shape(node)).toSchema();
  }

  /// The object schema that [schema] points to, or [schema] itself.
  Map<String, dynamic>? resolve(Map<String, dynamic> schema) {
    Object? target = schema[r'$ref'];
    if (target is! String) return schema;
    return components[target.substring(refPrefix.length)];
  }

  /// The schema of the value of [node]: from its static type, or from the
  /// code that makes it when the type does not tell enough.
  Future<Map<String, dynamic>?> expression(
    Expression node, {
    bool nullable = true,
  }) async {
    Map<String, dynamic>? schema = await values.of(node);
    return nullable || schema == null ? schema : JsonShape.withoutNull(schema);
  }

  Future<Map<String, dynamic>?> _interface(
    InterfaceType type,
    bool toJson,
  ) async {
    InterfaceElement element = type.element;
    String name = element.displayName;
    if (type.isDartCoreString) return <String, dynamic>{'type': 'string'};
    if (type.isDartCoreInt) return <String, dynamic>{'type': 'integer'};
    if (type.isDartCoreDouble || type.isDartCoreNum) {
      return <String, dynamic>{'type': 'number'};
    }
    if (type.isDartCoreBool) return <String, dynamic>{'type': 'boolean'};
    if (element.library.isDartCore && name == 'DateTime') {
      return <String, dynamic>{'type': 'string', 'format': 'date-time'};
    }
    if (element.library.isDartCore && name == 'Uri') {
      return <String, dynamic>{'type': 'string', 'format': 'uri'};
    }
    if (type.isDartCoreList || type.isDartCoreSet || type.isDartCoreIterable) {
      Map<String, dynamic>? items = await of(
        type.typeArguments.first,
        toJson: toJson,
      );
      return <String, dynamic>{
        'type': 'array',
        'items': items ?? <String, dynamic>{},
      };
    }
    if (type.isDartCoreMap) {
      Map<String, dynamic>? values = await of(
        type.typeArguments.last,
        toJson: toJson,
      );
      return <String, dynamic>{
        'type': 'object',
        'additionalProperties': ?values,
      };
    }
    if (element is EnumElement) {
      List<String> names = <String>[];
      for (FieldElement value in element.constants) {
        names.add(value.displayName);
      }
      return <String, dynamic>{'type': 'string', 'enum': names};
    }
    if (_isFile(type)) {
      return <String, dynamic>{'type': 'string', 'format': 'binary'};
    }
    if (element is! ClassElement) return null;
    if (dto.isDto(element)) {
      return _component(name, element, _dtoKind);
    }
    if (model.isModel(element)) {
      return _component(name, element, _modelKind);
    }
    if (_plain.plainProblem(element) == null) {
      return _component(name, element, _plainKind);
    }
    if (name == 'Pagination') return _page(type);
    DartType? data = serializedType(type);
    if (data != null) return _serializer(element, data);
    return toJson ? values.toJson(type) : null;
  }

  /// The `T` of a class that extends `Serializer<T>`, or null.
  DartType? serializedType(InterfaceType type) {
    return _supertype(type, 'Serializer')?.typeArguments.firstOrNull;
  }

  /// `Pagination<Post>` gives the schema `Pagination_Post`. A Dart class
  /// is almost never named like that, so it does not clash with one. When
  /// the items have no schema of their own, all pages share `Pagination`.
  Future<Map<String, dynamic>> _page(InterfaceType type) async {
    DartType? item = type.typeArguments.firstOrNull;
    Map<String, dynamic>? items = item == null ? null : await of(item);
    Object? target = items?[r'$ref'];
    if (target is! String) {
      components['Pagination'] = _pagination;
      return ref('Pagination');
    }
    String name = 'Pagination_${target.substring(refPrefix.length)}';
    Map<String, dynamic> properties = _pagination['properties'];
    components[name] = <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        ...properties,
        'data': <String, dynamic>{'type': 'array', 'items': items},
      },
      'required': properties.keys.toList(),
    };
    return ref(name);
  }

  static const int _dtoKind = 0;
  static const int _modelKind = 1;
  static const int _plainKind = 2;

  static const DtoReader _plain = DtoReader();

  /// the schema of a plain `@Serialize()` class: its JSON fields
  Future<Map<String, dynamic>> _plainSchema(ClassElement element) async {
    Map<String, dynamic> properties = <String, dynamic>{};
    List<String> required = <String>[];
    for (DtoField field in _plain.readPlain(element, <String>[]).fields) {
      properties[field.key] =
          await of(field.element.type) ?? <String, dynamic>{};
      required.add(field.key);
    }
    return <String, dynamic>{
      'type': 'object',
      'properties': properties,
      if (required.isNotEmpty) 'required': required,
    };
  }

  /// adds the schema of [element] once, and returns a `$ref` to it.
  /// a placeholder is set first, so classes that point to each other
  /// do not loop.
  Future<Map<String, dynamic>> _component(
    String name,
    ClassElement element,
    int kind,
  ) async {
    ClassElement? owner = _owners[name];
    if (owner != null && owner != element) {
      throw InvalidGenerationSourceError(
        'Two classes are named $name: in ${owner.library.uri} and '
        '${element.library.uri}. Schemas are found by class name, so '
        'rename one.',
        element: element,
      );
    }
    _owners[name] = element;
    if (!components.containsKey(name)) {
      components[name] = <String, dynamic>{};
      components[name] = switch (kind) {
        _dtoKind => await dto.of(element, this),
        _plainKind => await _plainSchema(element),
        _ => await model.of(element, this),
      };
    }
    return ref(name);
  }

  /// a serializer gives what its `convert()` returns, else the schema of
  /// the model [data].
  Future<Map<String, dynamic>?> _serializer(
    ClassElement element,
    DartType data,
  ) async {
    for (MethodElement method in element.methods) {
      if (method.displayName != 'convert') continue;
      Map<String, dynamic>? schema = await values.returns(method, exact: true);
      if (!JsonShape.isWeak(schema)) return schema;
    }
    return of(data, nullable: false);
  }

  /// an uploaded file (`RequestFile` implements `FileInput`)
  bool _isFile(InterfaceType type) {
    return _supertype(type, 'FileInput') != null;
  }

  InterfaceType? _supertype(InterfaceType type, String name) {
    if (type.element.displayName == name) return type;
    for (InterfaceType parent in type.allSupertypes) {
      if (parent.element.displayName == name) return parent;
    }
    return null;
  }
}
