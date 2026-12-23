import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:build/build.dart';
import 'package:source_gen/source_gen.dart';

import '../dto/dto_model.dart';
import '../openapi/annotation_reader.dart';
import '../util.dart';
import 'dto_schema.dart';
import 'json_shape.dart';
import 'model_schema.dart';
import 'subclass_index.dart';
import 'value_reader.dart';

/// Gives the resolved AST of an element, for example a method body.
class AstLoader {
  AstLoader(this.resolver);

  final Resolver resolver;

  /// The declarations of the files that were read last. The analyzer
  /// resolves the whole library again for each element, which is slow.
  final Map<LibraryFragment, Map<Fragment, AstNode>> _files =
      <LibraryFragment, Map<Fragment, AstNode>>{};

  /// a resolved file is big, so not all files of an app are kept
  static const int _maxFiles = 50;

  /// The AST node of [element], or null when it has none.
  Future<AstNode?> of(Element element) async {
    Fragment fragment = element.firstFragment;
    LibraryFragment? file = fragment.libraryFragment;
    if (file == null) return null;
    // the file goes to the end: the first one was not used for longest
    Map<Fragment, AstNode> nodes = _files.remove(file) ?? await _read(file);
    _files[file] = nodes;
    if (_files.length > _maxFiles) _files.remove(_files.keys.first);
    return nodes[fragment];
  }

  Future<Map<Fragment, AstNode>> _read(LibraryFragment file) async {
    DeclarationCollector collector = DeclarationCollector();
    try {
      AstNode? unit = await resolver.astNodeFor(file, resolve: true);
      unit?.accept(collector);
    } catch (_) {
      // no code to read: the types are less exact
    }
    return collector.nodes;
  }
}

/// Collects the declarations of one file, by the element that they make.
class DeclarationCollector extends GeneralizingAstVisitor<void> {
  final Map<Fragment, AstNode> nodes = <Fragment, AstNode>{};

  @override
  void visitNode(AstNode node) {
    // a function in a function is a statement, not a visited declaration
    Fragment? fragment = node is Declaration ? node.declaredFragment : null;
    if (fragment != null) nodes[fragment] = node;
    super.visitNode(node);
  }
}

/// Turns Dart types into JSON Schema.
///
/// Models (`@DoxModel`), DTOs (`@Dto`), `Pagination` and classes with a
/// `toJson()` go to [components] once, and a `$ref` to them is returned.
class JsonSchemaReader {
  JsonSchemaReader(
    this.ast, {
    this.annotations = const AnnotationReader(),
    this.dto = const DtoJsonSchema(),
    this.model = const ModelSchema(),
    this.refPrefix = '#/components/schemas/',
    this.extended = const <String>{},
    this.classes = const <String, Set<Uri>>{},
    this.subclasses,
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
  final Map<String, InterfaceType> _owners = <String, InterfaceType>{};

  /// The names in [components] of classes that an annotation or a
  /// declared type uses. Two of these with one name stop the build. A
  /// class that is only found by reading code never does.
  final Set<String> _declared = <String>{};

  /// The names in [components] of a page or a class with a `toJson()`.
  /// Their schemas have all keys.
  final Set<String> _complete = <String>{};

  /// The names in [components] that were used before the schema was ready.
  final Set<String> _early = <String>{};

  /// What the `toJson()` of a class gives, when it is not an object with
  /// known keys: it has no name in [components].
  final Map<InterfaceType, Map<String, dynamic>?> _inline =
      <InterfaceType, Map<String, dynamic>?>{};

  /// The files that have a class of each name.
  final Map<String, Set<Uri>> classes;

  /// Names of the classes that another class extends or implements, see
  /// [ValueReader.extended].
  final Set<String> extended;

  /// The same for the classes of packages.
  final SubclassIndex? subclasses;

  /// Reads the code of a value when its type does not tell enough.
  late final ValueReader values = ValueReader(
    this,
    extended: extended,
    subclasses: subclasses,
  );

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
  /// that method returns, unless [toJson] is false. With [asField], it is
  /// a field of a `@Dto` or a `@Serialize()` class: they write the name of
  /// an enum and the fields of a `@Dto`, and do not call `toJson()`.
  Future<Map<String, dynamic>?> of(
    DartType type, {
    bool nullable = true,
    bool toJson = true,
    bool asField = false,
  }) async {
    DartType real = values.real(type);
    if (real is! InterfaceType) return null;
    if (real.isDartAsyncFuture || real.isDartAsyncFutureOr) {
      return of(
        real.typeArguments.first,
        nullable: nullable,
        toJson: toJson,
        asField: asField,
      );
    }
    Map<String, dynamic>? schema = await _interface(
      real,
      toJson,
      asField || !toJson,
    );
    if (schema == null) return null;
    bool isNullable = real.nullabilitySuffix == NullabilitySuffix.question;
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

  /// The object schema that [schema] points to, or [schema] itself.
  Map<String, dynamic>? resolve(Map<String, dynamic> schema) {
    Object? target = schema[r'$ref'];
    if (target is! String) return schema;
    return components[target.substring(refPrefix.length)];
  }

  /// The keys behind a `$ref`, when the schema has all of them. A model
  /// can have more keys than its schema, like a `pivot`: it stays a `$ref`.
  Map<String, dynamic> complete(Map<String, dynamic> schema) {
    Object? target = schema[r'$ref'];
    if (target is! String) return schema;
    String name = target.substring(refPrefix.length);
    return _complete.contains(name) ? components[name]! : schema;
  }

  /// true when [type] is or holds a serializer: the type does not tell if
  /// it gives one object, a list or null. The code that makes it does.
  bool isVague(DartType type) {
    DartType value = valueType(values.real(type));
    if (value is! InterfaceType) return false;
    if (serializedType(value) != null) return true;
    bool holds =
        value.isDartCoreList ||
        value.isDartCoreSet ||
        value.isDartCoreIterable ||
        value.isDartCoreMap;
    return holds && isVague(value.typeArguments.last);
  }

  Future<Map<String, dynamic>?> _interface(
    InterfaceType type,
    bool toJson,
    bool asField,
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
        asField: asField,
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
        asField: asField,
      );
      return <String, dynamic>{
        'type': 'object',
        'additionalProperties': ?values,
      };
    }
    bool isModel = model.isModel(element);
    // the server calls `writeJson()`, which is not read here
    if (!asField && !isModel && writesItself(type)) return null;
    if (element is EnumElement) {
      if (!asField && type.lookUpMethod('toJson', element.library) != null) {
        return values.toJson(type);
      }
      List<String> names = <String>[];
      for (FieldElement value in element.constants) {
        names.add(value.displayName);
      }
      // the title is the name of the enum, for a typed client
      return <String, dynamic>{'type': 'string', 'title': name, 'enum': names};
    }
    if (_isFile(type)) {
      return <String, dynamic>{'type': 'string', 'format': 'binary'};
    }
    if (element is! ClassElement) return null;
    if (dto.isDto(element)) {
      return !asField && hasMethod(element, 'toJson')
          ? _object(type, suffix: '_Json')
          : _component(name, element, _dtoKind);
    }
    if (isModel) {
      if (!asField && model.changesJson(element, 'writeJson')) return null;
      return !asField && model.changesJson(element)
          ? _object(type, suffix: '_Json')
          : _component(name, element, _modelKind);
    }
    if (_plain.plainProblem(element) == null) {
      return _component(name, element, _plainKind);
    }
    if (name == 'Pagination' && _isFrom(element, 'dox_orm')) {
      return _page(type);
    }
    if (serializedType(type) != null) {
      Map<String, dynamic> item = await serialized(type);
      return JsonShape.union(<Map<String, dynamic>>[
        item,
        <String, dynamic>{'type': 'array', 'items': item},
        JsonShape.nullType,
      ]);
    }
    return toJson ? _object(type) : null;
  }

  bool _isFrom(Element element, String package) {
    return '${element.library?.uri}'.startsWith('package:$package/');
  }

  /// The `T` of a class that extends the `Serializer<T>` of dox_core, or
  /// null. A class with its own `toJson()` can give anything, so it is
  /// not one.
  DartType? serializedType(InterfaceType type) {
    InterfaceType? parent = _supertype(type, 'Serializer');
    if (parent == null || !_isFrom(parent.element, 'dox_core')) return null;
    if (writesItself(type)) return null;
    Element? owner = type
        .lookUpMethod('toJson', type.element.library)
        ?.enclosingElement;
    if (owner != null && owner != parent.element) return null;
    return parent.typeArguments.firstOrNull;
  }

  /// true for a class with a `writeJson()`: the server calls it, and not
  /// `toJson()`.
  bool writesItself(InterfaceType type) {
    InterfaceType? parent = _supertype(type, 'JsonWritable');
    return parent != null && _isFrom(parent.element, 'dox_annotation');
  }

  /// true when a class that is found by reading code can have [name] in
  /// [components]: no other class of the app has that name.
  bool _isFree(String name, InterfaceElement element) {
    // dox_core adds this schema to the docs
    if (name == 'ValidationError') return false;
    Set<Uri>? files = classes[name];
    if (files == null) return true;
    Uri? file = element.firstFragment.libraryFragment.source.uri;
    return element.displayName == name &&
        files.length == 1 &&
        files.first == file;
  }

  /// Takes [name] in [components] for a page or a class with a
  /// `toJson()`. false when it can not have the name.
  bool _take(String name, InterfaceType type) {
    if (_owners.containsKey(name) || !_isFree(name, type.element)) {
      return false;
    }
    _owners[name] = type;
    _complete.add(name);
    components[name] = <String, dynamic>{};
    return true;
  }

  static final RegExp _word = RegExp('[A-Za-z0-9]+');

  /// a class that holds itself with a longer type each time has no end
  static const int _maxName = 100;

  /// The schema of the JSON of a class with a `toJson()`. An object is
  /// read once and gets a name: `Box<Post?>` is `Box_PostOrNull`. So
  /// classes that point to each other do not loop. A `@Dto` or a model
  /// with its own `toJson()` gets a [suffix]: its fields have the name.
  Future<Map<String, dynamic>?> _object(
    InterfaceType type, {
    String suffix = '',
  }) async {
    if (type.lookUpMethod('toJson', type.element.library) == null) return null;
    InterfaceType key = type.element.instantiate(
      typeArguments: type.typeArguments,
      nullabilitySuffix: NullabilitySuffix.none,
    );
    if (_inline.containsKey(key)) return _inline[key];
    String text = key.getDisplayString().replaceAll('?', 'OrNull');
    if (text.length > _maxName) return null;
    String name =
        <String>[
          for (RegExpMatch word in _word.allMatches(text)) word.group(0)!,
        ].join('_') +
        suffix;
    if (_owners[name] == key) {
      if (components[name]!.isEmpty) _early.add(name);
      return ref(name);
    }
    if (!_take(name, key)) return _inline[key] = await values.toJson(key);
    Map<String, dynamic>? schema = await values.toJson(key);
    bool known = schema?['type'] == 'object' && !JsonShape.isWeak(schema);
    if (known || _early.contains(name)) {
      components[name] = schema ?? <String, dynamic>{};
      return ref(name);
    }
    components.remove(name);
    _owners.remove(name);
    _complete.remove(name);
    return _inline[key] = schema;
  }

  /// `Pagination<Post>` gives the schema `Pagination_Post`. A Dart class
  /// is almost never named like that, so it does not clash with one. When
  /// the items have no schema of their own, all pages share `Pagination`.
  Future<Map<String, dynamic>> _page(InterfaceType type) async {
    DartType? item = type.typeArguments.firstOrNull;
    Map<String, dynamic>? items = item == null ? null : await of(item);
    Object? target = items?[r'$ref'];
    if (target is! String) {
      return _pageOf('Pagination', type.element.thisType, _pagination);
    }
    Map<String, dynamic> properties = _pagination['properties'];
    return _pageOf(
      'Pagination_${target.substring(refPrefix.length)}',
      type.element.instantiate(
        typeArguments: type.typeArguments,
        nullabilitySuffix: NullabilitySuffix.none,
      ),
      <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          ...properties,
          'data': <String, dynamic>{'type': 'array', 'items': items},
        },
        'required': properties.keys.toList(),
      },
    );
  }

  /// a `$ref` to the page [schema], or the schema itself when another
  /// class has [name]
  Map<String, dynamic> _pageOf(
    String name,
    InterfaceType type,
    Map<String, dynamic> schema,
  ) {
    if (_owners[name] != type) {
      if (!_take(name, type)) return schema;
      components[name] = schema;
    }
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
          await of(field.element.type, asField: true) ?? <String, dynamic>{};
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
  /// do not loop. Null when the name is not free and the class is only
  /// found by reading code.
  Future<Map<String, dynamic>?> _component(
    String name,
    ClassElement element,
    int kind,
  ) async {
    InterfaceElement? owner = _owners[name]?.element;
    if (owner == null && values.isReading && !_isFree(name, element)) {
      return null;
    }
    if (owner != null && owner != element) {
      if (values.isReading || !_declared.contains(name)) return null;
      throw InvalidGenerationSourceError(
        'Two classes are named $name: in ${owner.library.uri} and '
        '${element.library.uri}. Schemas are found by class name, so '
        'rename one.',
        element: element,
      );
    }
    _owners[name] = element.thisType;
    if (!values.isReading) _declared.add(name);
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

  /// What the serializer [type] gives for one item: what its `convert()`
  /// returns. It is [exact] when no class below it can be used instead.
  Future<Map<String, dynamic>> serialized(
    InterfaceType type, {
    bool exact = false,
  }) async {
    MethodElement? convert = type.lookUpMethod('convert', type.element.library);
    Map<String, dynamic>? schema = convert == null
        ? null
        : await values.returns(convert, receiver: type, exact: exact);
    return schema ?? <String, dynamic>{'type': 'object'};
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
