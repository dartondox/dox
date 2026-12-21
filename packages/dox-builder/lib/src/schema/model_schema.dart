import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';

import '../openapi/annotation_reader.dart';
import '../openapi/ast_finders.dart';
import '../util.dart';
import 'json_schema_reader.dart';

/// The JSON Schema of a `@DoxModel` class: what `toJson()` gives.
///
/// It has the primary key, the `@Column` fields, the timestamps, the
/// relations (only there when loaded) and the `@Computed` getters.
/// Keys in the `hidden` list are left out. With a `visibleFields`
/// list, only its keys are kept.
class ModelSchema {
  const ModelSchema({this.annotations = const AnnotationReader()});

  final AnnotationReader annotations;

  static const List<String> _relations = <String>[
    'HasOne',
    'HasMany',
    'BelongsTo',
    'ManyToMany',
    'HasOneThrough',
    'HasManyThrough',
    'MorphOne',
    'MorphMany',
    'MorphTo',
  ];

  static const Map<String, dynamic> _timestamp = <String, dynamic>{
    'type': <String>['string', 'null'],
    'format': 'date-time',
  };

  /// True when [element] has `@DoxModel()`.
  bool isModel(Element element) {
    return annotations.has(element, 'DoxModel');
  }

  /// The object schema of [model].
  Future<Map<String, dynamic>> of(
    ClassElement model,
    JsonSchemaReader types,
  ) async {
    DartObject? options = annotations.first(model, 'DoxModel');
    String primaryKey =
        options?.getField('primaryKey')?.toStringValue() ?? 'id';
    DartType? primaryKeyType = options
        ?.getField('primaryKeyType')
        ?.toTypeValue();
    Map<String, dynamic> properties = <String, dynamic>{
      primaryKey: primaryKeyType == null
          ? <String, dynamic>{'type': 'integer'}
          : await types.of(primaryKeyType) ??
                <String, dynamic>{'type': 'integer'},
    };
    for (FieldElement field in model.fields) {
      if (field.isStatic || !field.isOriginDeclaration) continue;
      DartObject? column = annotations.first(field, 'Column');
      bool relation = _isRelation(field);
      if (column == null && !relation) continue;
      // a name given in the code is used as it is, like the model builder
      String key = relation
          ? toSnakeCase(field.displayName)
          : column?.getField('name')?.toStringValue() ??
                toSnakeCase(field.displayName);
      properties[key] =
          (relation
              ? await types.of(field.type)
              : await _column(field, column!, types)) ??
          <String, dynamic>{};
    }
    bool timestamps = options?.getField('timestamps')?.toBoolValue() ?? true;
    for (String name in <String>['createdAt', 'updatedAt']) {
      String? key = timestamps
          ? options?.getField(name)?.toStringValue()
          : null;
      if (key != null) properties[key] = _timestamp;
    }
    for (GetterElement getter in model.getters) {
      DartObject? computed = annotations.first(getter, 'Computed');
      if (getter.isStatic || computed == null) continue;
      String key =
          computed.getField('name')?.toStringValue() ??
          toSnakeCase(getter.displayName);
      properties[key] =
          await types.of(getter.returnType) ?? <String, dynamic>{};
    }

    /// `visibleFields` of dox_orm keeps only its keys in toJson()
    List<String> only = await _strings(model, types, 'visibleFields');
    if (only.isNotEmpty) {
      for (String key in properties.keys.toList()) {
        if (!only.contains(key)) properties.remove(key);
      }
    }
    for (String hidden in await _strings(model, types, 'hidden')) {
      properties.remove(hidden);
    }
    String? doc = types.docText(model.documentationComment);
    return <String, dynamic>{
      'type': 'object',
      'description': ?doc,
      'properties': properties,
    };
  }

  /// What `toJson()` gives for a column, or null when it is not known. A
  /// `cast` or a `beforeSave` can make any other value of the field.
  Future<Map<String, dynamic>?> _column(
    FieldElement field,
    DartObject column,
    JsonSchemaReader types,
  ) async {
    if (_isSet(column, 'beforeSave')) return null;
    // the model builder does not use the cast with a `beforeGet`
    if (_isSet(column, 'beforeGet')) return types.of(field.type);
    DartObject? cast = column.getField('cast');
    if (cast == null || cast.isNull) {
      // an enum column gets an `EnumCast`, which gives the name
      return types.of(field.type, toJson: field.type.element is! EnumElement);
    }
    Element? kind = cast.type?.element;
    if (!'${kind?.library?.uri}'.startsWith('package:dox_orm/')) return null;
    switch (kind?.displayName) {
      case 'JsonCast' || 'ListCast' || 'BoolCast':
        // these give the value of the field as it is
        return types.of(field.type);
      case 'EnumCast':
        if (cast.getField('byIndex')?.toBoolValue() ?? true) {
          Map<String, dynamic> index = <String, dynamic>{'type': 'integer'};
          return field.type.nullabilitySuffix == NullabilitySuffix.question
              ? types.orNull(index)
              : index;
        }
        return types.of(field.type, toJson: false);
    }
    return null;
  }

  bool _isSet(DartObject column, String name) {
    DartObject? value = column.getField(name);
    return value != null && !value.isNull;
  }

  /// The members of a model that change its JSON.
  static const List<String> _jsonMembers = <String>[
    'toJson',
    'toMap',
    'columnsToMap',
    'convertToMap',
    'setComputedValues',
    'writeJson',
  ];

  /// true when the code of the app, and not the generated code or dox_orm,
  /// has a member of [model] that changes its JSON: [only] this one, or
  /// any.
  bool changesJson(InterfaceElement model, [String? only]) {
    for (String name in only == null ? _jsonMembers : <String>[only]) {
      Element? owner = model.thisType
          .lookUpMethod(name, model.library)
          ?.enclosingElement;
      if (owner == null) continue;
      bool made =
          '${owner.library?.uri}'.startsWith('package:dox_orm/') ||
          '${owner.firstFragment.libraryFragment?.source.uri}'.endsWith(
            '.g.dart',
          );
      if (!made) return true;
    }
    return false;
  }

  bool _isRelation(FieldElement field) {
    for (String name in _relations) {
      if (annotations.has(field, name)) return true;
    }
    return false;
  }

  /// the strings of the [name] getter or field of the model, like
  /// `hidden`
  Future<List<String>> _strings(
    ClassElement model,
    JsonSchemaReader types,
    String name,
  ) async {
    for (GetterElement getter in model.getters) {
      if (getter.displayName != name || getter.isStatic) continue;
      Element source = getter.isOriginDeclaration ? getter : getter.variable;
      return StringListCollector.of(await types.ast.of(source));
    }
    return const <String>[];
  }
}
