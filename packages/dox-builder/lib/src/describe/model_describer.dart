import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../model_visitor.dart';
import '../openapi/annotation_reader.dart';
import '../openapi/ast_finders.dart';
import '../schema/json_schema_reader.dart';
import '../util.dart';

/// Describes one `@DoxModel` class as JSON: its table, fields, relations,
/// computed getters and scopes.
///
/// A table or a key that the code does not name gets the default of
/// dox_orm. Its name is then in the `defaults` list, because two
/// `OrmFlags` (`pluralTableNames` and `belongsToKeyFromRelation`) change
/// these defaults when the app runs.
class ModelDescriber {
  const ModelDescriber(this.ast, {this.annotations = const AnnotationReader()});

  final AstLoader ast;
  final AnnotationReader annotations;

  /// The JSON of [model], a class of the package file [file].
  Future<Map<String, dynamic>> describe(ClassElement model, String file) async {
    DartObject? options = annotations.first(model, 'DoxModel');
    String name = model.displayName;
    String? table = options?.getField('table')?.toStringValue();
    // a getter in the class wins over the annotation
    bool ownTable = _isOwn(model, 'tableName');
    if (ownTable) {
      Expression? value = await _value(model, 'tableName');
      table = value is SimpleStringLiteral ? value.value : null;
    }
    String primaryKey = _primaryKey(model);
    DartType? keyType = options?.getField('primaryKeyType')?.toTypeValue();
    ModelVisitor visitor = ModelVisitor();
    String keyField = toCamelCase(primaryKey);
    visitor.columns[keyField] = <String, dynamic>{
      'type': keyType == null ? 'int' : typeCode(keyType, null),
      'jsonKey': primaryKey,
      'nullable': false,
    };
    visitor.visitClass(model);
    // the visitor writes types for the file of the model, like `o.Status`
    for (FieldElement field in model.fields) {
      visitor.columns[field.displayName]?['type'] = typeCode(field.type, null);
    }
    bool managed = false;
    bool timestamps = options?.getField('timestamps')?.toBoolValue() ?? true;
    for (String field in <String>['createdAt', 'updatedAt']) {
      String? column = timestamps
          ? options?.getField(field)?.toStringValue()
          : null;
      if (column == null) continue;
      managed = true;
      visitor.columns[field] = <String, dynamic>{
        'type': 'DateTime?',
        'jsonKey': column,
        'nullable': true,
      };
    }
    return <String, dynamic>{
      'name': name,
      'table': ownTable ? table : table ?? toSnakeCase(name),
      if (table == null && !ownTable) 'defaults': <String>['table'],
      'primary_key': primaryKey,
      'timestamps': managed,
      'soft_deletes':
          _mixesSoftDeletes(model) ||
          (options?.getField('softDelete')?.toBoolValue() ?? false),
      'file': file,
      'fields': <Map<String, dynamic>>[
        for (MapEntry<String, Map<String, dynamic>> column
            in visitor.columns.entries)
          <String, dynamic>{
            'name': column.key,
            'column': column.value['jsonKey'],
            'type': '${column.value['type']}'.replaceFirst(RegExp(r'\?$'), ''),
            'nullable': column.value['nullable'],
          },
      ],
      'relations': <Map<String, dynamic>>[
        for (MapEntry<String, Map<String, dynamic>> relation
            in visitor.relations.entries)
          await _relation(model, relation.key, relation.value),
      ],
      'computed': visitor.computed.keys.toList(),
      'scopes': visitor.scopes.keys.toList(),
      'hidden': await _setsHidden(model)
          ? null
          : await _strings(model, 'hidden'),
      'visible': await _strings(model, 'visibleFields'),
    };
  }

  /// One relation, with the keys that the relation type uses.
  Future<Map<String, dynamic>> _relation(
    ClassElement owner,
    String name,
    Map<String, dynamic> code,
  ) async {
    String type = '${code['relationType']}';
    FieldElement? field = owner.getField(name);
    ClassElement? related = _target(field, type, 'model');
    ClassElement? through = _target(field, type, 'through');
    Map<String, String?> keys = await _defaultKeys(
      type,
      owner,
      related,
      through,
      '${code['name']}',
    );
    List<String> defaults = <String>[];
    Map<String, dynamic> json = <String, dynamic>{
      'name': name,
      'type': type,
      // a MorphTo can point to many models
      if (type != 'MorphTo') 'model': related?.displayName ?? code['model'],
      'through': ?through?.displayName,
      if (type.startsWith('Morph')) 'morph_name': code['name'],
    };
    for (MapEntry<String, String?> key in keys.entries) {
      Object? value = code[key.key];
      if (value == null) {
        if (key.value == null) continue;
        defaults.add(toSnakeCase(key.key));
      }
      json[toSnakeCase(key.key)] = value ?? key.value;
    }
    List<Object?>? pivot = code['withPivot'] as List<Object?>?;
    if (pivot != null && pivot.isNotEmpty) json['with_pivot'] = pivot;
    if (code['eager'] == true) json['eager'] = true;
    if (defaults.isNotEmpty) json['defaults'] = defaults;
    return json;
  }

  /// The keys of a relation [type], each with the default of dox_orm. A
  /// key that the code calculates is null.
  Future<Map<String, String?>> _defaultKeys(
    String type,
    ClassElement owner,
    ClassElement? related,
    ClassElement? through,
    String morphName,
  ) async {
    String? ownerId = await _foreignKey(owner);
    String ownerKey = _primaryKey(owner);
    String? relatedName = related == null
        ? null
        : toSnakeCase(related.displayName);
    String? relatedId = related == null ? null : await _foreignKey(related);
    String? relatedKey = related == null ? null : _primaryKey(related);
    switch (type) {
      case 'BelongsTo':
        return <String, String?>{
          'foreignKey': relatedId,
          'localKey': relatedKey,
        };
      case 'ManyToMany':
        List<String> tables = <String>[
          toSnakeCase(owner.displayName),
          ?relatedName,
        ]..sort();
        return <String, String?>{
          'pivotTable': tables.length == 2 ? tables.join('_') : null,
          'pivotForeignKey': ownerId,
          'pivotRelatedForeignKey': relatedId,
          'localKey': ownerKey,
          'relatedKey': relatedKey,
        };
      case 'HasOneThrough' || 'HasManyThrough':
        return <String, String?>{
          'foreignKey': ownerId,
          'localKey': ownerKey,
          'throughForeignKey': through == null
              ? null
              : await _foreignKey(through),
          'throughLocalKey': through == null ? null : _primaryKey(through),
        };
      case 'MorphOne' || 'MorphMany':
        return <String, String?>{
          'typeColumn': '${morphName}_type',
          'idColumn': '${morphName}_id',
          'localKey': ownerKey,
        };
      case 'MorphTo':
        return <String, String?>{
          'typeColumn': '${morphName}_type',
          'idColumn': '${morphName}_id',
          'ownerKey': null,
        };
    }
    return <String, String?>{'foreignKey': ownerId, 'localKey': ownerKey};
  }

  /// The default foreign key that points to [model], like `user_id`.
  Future<String?> _foreignKey(ClassElement model) async {
    if (!_isOwn(model, 'foreignKeyName')) {
      return '${toSnakeCase(model.displayName)}_id';
    }
    Expression? value = await _value(model, 'foreignKeyName');
    return value is SimpleStringLiteral ? value.value : null;
  }

  /// True for `class Admin extends AdminGenerator with SoftDeletes<Admin>`.
  bool _mixesSoftDeletes(ClassElement model) {
    for (InterfaceType type in <InterfaceType>[
      ...model.mixins,
      ...model.allSupertypes,
    ]) {
      if (type.element.name == 'SoftDeletes' &&
          '${type.element.library.uri}'.startsWith('package:dox_orm/')) {
        return true;
      }
    }
    return false;
  }

  /// True when a constructor of [model] uses `hidden`, like
  /// `User() { hidden = <String>['password']; }`.
  Future<bool> _setsHidden(ClassElement model) async {
    for (ConstructorElement constructor in model.constructors) {
      if (!constructor.isOriginDeclaration) continue;
      AstNode? node = await ast.of(constructor);
      if (node != null && RegExp(r'\bhidden\b').hasMatch(node.toSource())) {
        return true;
      }
    }
    return false;
  }

  /// The class in the argument [name] of the relation annotation [type].
  ClassElement? _target(FieldElement? field, String type, String name) {
    if (field == null) return null;
    Element? element = annotations
        .first(field, type)
        ?.getField(name)
        ?.toTypeValue()
        ?.element;
    return element is ClassElement ? element : null;
  }

  String _primaryKey(ClassElement model) {
    return annotations
            .first(model, 'DoxModel')
            ?.getField('primaryKey')
            ?.toStringValue() ??
        'id';
  }

  /// The strings of the list [name] of [model], like `hidden`. Null when
  /// the code is not a plain list of strings, so the names are not known.
  Future<List<String>?> _strings(ClassElement model, String name) async {
    if (!_isOwn(model, name)) return const <String>[];
    Expression? value = await _value(model, name);
    if (value is! ListLiteral) return null;
    List<String> names = <String>[];
    for (CollectionElement item in value.elements) {
      if (item is! SimpleStringLiteral) return null;
      names.add(item.value);
    }
    return names;
  }

  /// True when the code of the app gives the getter or field [name] of
  /// [model], and not dox_orm or the generated class.
  bool _isOwn(ClassElement model, String name) {
    Element? owner = model.thisType
        .lookUpGetter(name, model.library)
        ?.enclosingElement;
    if (owner == null) return false;
    return !'${owner.library?.uri}'.startsWith('package:dox_orm/') &&
        !'${owner.firstFragment.libraryFragment?.source.uri}'.endsWith(
          '.g.dart',
        );
  }

  /// The only value that the getter or field [name] of [model] gives, or
  /// null when the code has more than one.
  Future<Expression?> _value(ClassElement model, String name) async {
    PropertyAccessorElement? getter = model.thisType.lookUpGetter(
      name,
      model.library,
    );
    if (getter == null) return null;
    AstNode? node = await ast.of(
      getter.isOriginDeclaration ? getter : getter.variable,
    );
    if (node is VariableDeclaration) return node.initializer;
    if (node is! MethodDeclaration) return null;
    List<Expression> values = ReturnCollector.of(node.body);
    return values.length == 1 ? values.first : null;
  }
}
