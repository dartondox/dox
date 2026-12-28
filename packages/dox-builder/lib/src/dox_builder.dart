import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:build/build.dart';
import 'package:dox_annotation/dox_annotation.dart';
import 'package:dox_builder/src/model_visitor.dart';
import 'package:dox_builder/src/openapi/dart_literal.dart';
import 'package:dox_builder/src/util.dart';
import 'package:source_gen/source_gen.dart';

class DoxModelBuilder extends GeneratorForAnnotation<DoxModel> {
  @override
  Future<String> generateForAnnotatedElement(
    Element element,
    ConstantReader annotation,
    BuildStep buildStep,
  ) async {
    String? tableName = annotation.objectValue
        .getField('table')
        ?.toStringValue();
    if (element is! ClassElement) {
      throw InvalidGenerationSourceError(
        '@DoxModel can only be used on a class.',
        element: element,
      );
    }
    String primaryKeySnakeCase =
        annotation.objectValue.getField('primaryKey')?.toStringValue() ?? 'id';
    String primaryKey = toCamelCase(primaryKeySnakeCase);
    DartType? keyType = annotation.objectValue
        .getField('primaryKeyType')
        ?.toTypeValue();
    String primaryKeyType = keyType == null
        ? 'int'
        : typeCode(keyType, element.library).replaceFirst('?', '');
    String? createdAt = annotation.objectValue
        .getField('createdAt')
        ?.toStringValue();
    String? updatedAt = annotation.objectValue
        .getField('updatedAt')
        ?.toStringValue();
    bool softDelete =
        annotation.objectValue.getField('softDelete')?.toBoolValue() ?? false;
    if (annotation.objectValue.getField('timestamps')?.toBoolValue() == false) {
      createdAt = null;
      updatedAt = null;
    }

    final visitor = ModelVisitor();

    visitor.columns.addAll({
      primaryKey: {
        'type': '$primaryKeyType?',
        'jsonKey': primaryKeySnakeCase,
        'beforeSave': null,
        'beforeGet': null,
      },
    });

    visitor.castSources = await _castSources(element, buildStep.resolver);
    visitor.visitClass(element);

    if (createdAt != null) {
      visitor.columns.addAll({
        'createdAt': {
          'type': 'DateTime?',
          'jsonKey': createdAt,
          'beforeSave': null,
          'beforeGet': null,
        },
      });
    }
    if (updatedAt != null) {
      visitor.columns.addAll({
        'updatedAt': {
          'type': 'DateTime?',
          'jsonKey': updatedAt,
          'beforeSave': null,
          'beforeGet': null,
        },
      });
    }
    String className = visitor.className;
    String createdColumn = createdAt != null ? _str(createdAt) : 'null';
    String updatedColumn = updatedAt != null ? _str(updatedAt) : 'null';

    var r = _getRelationsCode(visitor, _belongsToHasRelation(element));
    var map = _getCodeForToMap(visitor);
    bool decimals = _modelHasDecimalColumns(element);
    String columnValue = _modelHasColumnValue(element)
        ? _getCodeForColumnValue(visitor)
        : '';

    String computedCode = _getCodeForComputedAndHooks(visitor);
    ({String text, String vector})? embed = _embedOf(visitor);

    String softDeleteString = softDelete ? 'with SoftDeletes<$className>' : '';
    String writeJson = _getCodeForWriteJson(visitor, element);
    String readJson = writeJson.isEmpty
        ? ''
        : _getCodeForReadJson(visitor, element);
    if (writeJson.isNotEmpty) {
      softDeleteString += readJson.isEmpty
          ? ' implements JsonWritable'
          : ' implements JsonWritable, JsonReadable';
    }

    return """
    // ignore_for_file: always_specify_types

    class ${className}Generator extends Model<$className> $softDeleteString {
      @override
      String get primaryKey => ${_str(primaryKeySnakeCase)};

      @override
      Map<String, dynamic> get timestampsColumn => const <String, dynamic>{
        'created_at': $createdColumn,
        'updated_at': $updatedColumn,
      };

      ${_getTableNameSetter(tableName)}

      ${_primaryKeySetterAndGetter(primaryKey, primaryKeyType)}

      $className query() => $className();

      ${visitor.columns.values.any((c) => c['beforeGet'] != null) ? '' : '''
      @override
      bool get readsRowDates => true;
      '''}

      @override
      List<String> get tableColumns => const <String>[${map['tableColumns'].join(',')}];

      @override
      List<String> get preloadList => const <String>[
        ${r['eagerLoad']}
      ];

      @override
      Map<String, Function> get relationsResultMatcher => const <String, Function>{
          ${r['mapResultContent']}
      };

      @override
      Map<String, Function> get relationsQueryMatcher => const <String, Function>{
          ${r['mapQueryContent']}
      };

      ${r['content']}
      ${_getCodeForCasts(visitor)}
      ${_getCodeForGlobalScopes(visitor)}
      ${embed == null ? '' : _getCodeForEmbed(embed)}

      @override
      $className fromMap(Map<String, dynamic> m) => $className()
        ${_getCodeForFromMap(visitor, decimals)}
      @override
      Map<String, dynamic> columnsToMap() {
        $className instance = this as $className;
        Map<String, dynamic> map = <String, dynamic>{
          ${map['jsonMapper']}
        };
        ${map['parseContent']}
        return map;
      }
      $columnValue

      @override
      Map<String, dynamic> convertToMap(dynamic i) {
        $className instance = i as $className;
        Map<String, dynamic> map = instance.columnsToMap();
        ${map['relationContent']}
        return map;
      }

      ${decimals ? _getCodeForDecimalColumns(visitor) : ''}
      ${_getCodeForSetColumnValue(visitor, decimals)}
      ${_getCodeForCopyColumns(visitor)}
      $computedCode
      $writeJson
      $readJson
    }
    ${_getCodeForScopeExtension(visitor, embed?.vector)}
    """;
  }

  /// [text] as a Dart string literal, with `\`, `'` and `$` escaped
  String _str(String text) => const DartLiteral().string(text);

  /// field name => source of the `cast:` argument of its @Column, read
  /// from the AST of the field, so the generated code can make the same
  /// cast. This also works for a model in a `part` file.
  Future<Map<String, String>> _castSources(
    ClassElement element,
    Resolver resolver,
  ) async {
    Map<String, String> casts = {};
    for (FieldElement field in element.fields) {
      if (!field.isOriginDeclaration || field.isStatic) continue;
      AstNode? node = await resolver.astNodeFor(field.firstFragment);
      FieldDeclaration? member = node?.thisOrAncestorOfType<FieldDeclaration>();
      if (member == null) continue;
      for (Annotation a in member.metadata) {
        if (a.name.name != 'Column') continue;
        for (Argument arg in a.arguments?.arguments ?? <Argument>[]) {
          if (arg is NamedArgument && arg.name.lexeme == 'cast') {
            casts[field.displayName] = arg.argumentExpression.toSource();
          }
        }
      }
    }
    return casts;
  }

  /// one static const cast object for each column with a cast
  String _getCodeForCasts(ModelVisitor visitor) {
    String content = '';
    visitor.columns.forEach((field, values) {
      if (values['cast'] != null && values['beforeGet'] == null) {
        content += "static const _${field}Cast = ${values['cast']};\n";
      }
    });
    return content;
  }

  String _getCodeForGlobalScopes(ModelVisitor visitor) {
    String className = visitor.className;
    String content = '';
    visitor.scopes.forEach((name, scope) {
      if (scope.$1) content += "'$name': $className.$name,";
    });
    if (content.isEmpty) return '';
    return '''
      @override
      Map<String, QueryBuilder<$className> Function(QueryBuilder<$className>)>
          get globalScopes => const {$content};
    ''';
  }

  /// the text column and the vector column of the `@Embed()` field, or null.
  /// It stops the build for a field that the ORM can not embed: the ORM reads
  /// the text from the table, with no model, so the column must have the
  /// same text as the field.
  ({String text, String vector})? _embedOf(ModelVisitor visitor) {
    if (visitor.embeds.isEmpty) return null;
    var MapEntry(key: field, value: vector) = visitor.embeds.entries.last;
    Map<String, dynamic>? column = visitor.columns[field.displayName];
    String? problem = visitor.embeds.length > 1
        ? 'A model can have only one @Embed() field.'
        : column == null
        ? '@Embed() needs @Column() on the same field.'
        : !field.type.isDartCoreString
        ? '@Embed() can only be used on a String field.'
        : column['cast'] != null ||
              column['beforeSave'] != null ||
              column['beforeGet'] != null
        ? '@Embed() can not be used on a column with cast, beforeSave or '
              'beforeGet.'
        : visitor.scopes.containsKey('search')
        ? '@Embed() adds search() to the model, so a @Scope() can not have '
              'this name.'
        : null;
    if (problem != null) {
      throw InvalidGenerationSourceError(problem, element: field);
    }
    String text = column!['jsonKey'];
    return (text: text, vector: vector ?? '${text}_vector');
  }

  /// what the ORM needs to make the vector of the `@Embed()` field
  String _getCodeForEmbed(({String text, String vector}) embed) {
    return '''
      @override
      ({String text, String vector})? get \$embed =>
          const (text: ${_str(embed.text)}, vector: ${_str(embed.vector)});

      /// makes the vector of each row that has a text and no vector yet, and
      /// returns how many rows got one
      Future<int> embedMissing() => \$embedMissing();
    ''';
  }

  /// the local scopes as methods on the query of the model, and `search()`
  /// when the model has an `@Embed()` field with the column [vector]
  String _getCodeForScopeExtension(ModelVisitor visitor, String? vector) {
    String className = visitor.className;
    String content = vector == null
        ? ''
        : '''
      /// the rows with the nearest meaning to [text] first. Add a limit().
      QueryBuilder<$className> search(String text) =>
          \$search(${_str(vector)}, text);
    ''';
    visitor.scopes.forEach((name, scope) {
      if (scope.$1) return;
      MethodElement method = scope.$2;
      List<String> required = [];
      List<String> optional = [];
      List<String> named = [];
      List<String> args = ['this'];
      for (FormalParameterElement p in method.formalParameters.skip(1)) {
        String type = typeCode(p.type, method.library);
        String pName = p.displayName;
        String value = p.defaultValueCode != null
            ? ' = ${p.defaultValueCode}'
            : '';
        if (p.isNamed) {
          String req = p.isRequiredNamed ? 'required ' : '';
          named.add('$req$type $pName$value');
          args.add('$pName: $pName');
        } else if (p.isOptionalPositional) {
          optional.add('$type $pName$value');
          args.add(pName);
        } else {
          required.add('$type $pName');
          args.add(pName);
        }
      }
      List<String> params = [
        ...required,
        if (optional.isNotEmpty) '[${optional.join(', ')}]',
        if (named.isNotEmpty) '{${named.join(', ')}}',
      ];
      content +=
          '${typeCode(method.returnType, method.library)} '
          '$name(${params.join(', ')})'
          ' => $className.$name(${args.join(', ')});\n';
    });
    if (content.isEmpty) return '';
    return '''
    extension ${className}Scopes on QueryBuilder<$className> {
      $content
    }
    ''';
  }

  /// only models with @Computed getters get setComputedValues(), and only
  /// models with hooks get hasModelHooks. Other models do no extra work.
  String _getCodeForComputedAndHooks(ModelVisitor visitor) {
    String hooks = visitor.hasHooks
        ? '''
      @override
      bool get hasModelHooks => true;
    '''
        : '';
    if (visitor.computed.isEmpty) return hooks;
    String className = visitor.className;
    String content = '';
    visitor.computed.forEach((getter, jsonKey) {
      content += "map[${_str(jsonKey)}] = instance.$getter;\n";
    });
    return """
      $hooks
      @override
      void setComputedValues(Map<String, dynamic> map) {
        $className instance = this as $className;
        $content
      }
    """;
  }

  /// `true` when the `Model` the model sees has `$columnValue()` (a
  /// newer dox_orm), and the model does not change columnsToMap(). An
  /// older dox_orm does not get it, so the code still compiles.
  bool _modelHasColumnValue(ClassElement element) {
    if (element.getMethod('columnsToMap') != null) return false;
    Element? model = element.firstFragment.libraryFragment.scope
        .lookup('Model')
        .getter;
    return model is ClassElement && model.getMethod(r'$columnValue') != null;
  }

  /// `$columnValue()` gives one value of columnsToMap() by its column
  /// name, without making the map. A column with beforeSave is not in
  /// the switch: its value needs the whole map.
  String _getCodeForColumnValue(ModelVisitor visitor) {
    String className = visitor.className;
    String content = '';
    visitor.columns.forEach((fieldName, values) {
      if (values['beforeSave'] != null) return;
      content +=
          "case ${_str(values['jsonKey'])}: "
          "return ${_toMapValue(fieldName, values)};\n";
    });
    return '''
      @override
      dynamic \$columnValue(String column) {
        $className instance = this as $className;
        switch (column) {
          $content
        }
        return super.\$columnValue(column);
      }
    ''';
  }

  /// the value of a column in columnsToMap()
  String _toMapValue(String fieldName, Map<String, dynamic> values) {
    if (values['cast'] != null && values['beforeGet'] == null) {
      return "_${fieldName}Cast.set(instance.$fieldName)";
    }
    if (values['type'] == 'DateTime?') {
      return "instance.$fieldName?.toIso8601String()";
    }
    return "instance.$fieldName";
  }

  /// relations that hold one model, not a list
  static const List<String> _singleRelations = <String>[
    'HasOne',
    'HasOneThrough',
    'BelongsTo',
    'MorphOne',
    'MorphTo',
  ];

  /// `true` when the `belongsTo` the model sees has a `relation:`
  /// parameter (a newer dox_orm). An older dox_orm does not get it, so the
  /// code still compiles.
  bool _belongsToHasRelation(ClassElement element) {
    Element? function = element.firstFragment.libraryFragment.scope
        .lookup('belongsTo')
        .getter;
    if (function is! ExecutableElement) return false;
    for (FormalParameterElement p in function.formalParameters) {
      if (p.name == 'relation') return true;
    }
    return false;
  }

  Map<String, String> _getRelationsCode(
    ModelVisitor visitor,
    bool belongsToRelation,
  ) {
    String content = '';
    String mapResultContent = '';
    String mapQueryContent = '';
    String eagerLoad = '';
    visitor.relations.forEach((key, value) {
      String getFunctionName = 'get${ucFirst(key.toString())}';
      String queryFunctionName = 'query${ucFirst(key.toString())}';

      String onQuery = value['onQuery'] != null
          ? ", onQuery: ${visitor.className}.${value['onQuery']}"
          : '';

      /// the relation name, for OrmFlags.belongsToKeyFromRelation
      String relation =
          belongsToRelation && value['relationType'] == 'BelongsTo'
          ? ', relation: ${_str(key.toString())}'
          : '';

      mapResultContent += "'$key': $getFunctionName,";
      mapQueryContent += "'$key': $queryFunctionName,";

      eagerLoad += value['eager'] == true ? "'$key'," : "";

      /// with no related rows, reload() and preload give an empty list
      /// for a list relation and null for a nullable one-row relation,
      /// so the old value is not kept. A non nullable one-row field keeps
      /// the old guard.
      String result = 'result[i.tempIdValue.toString()]';
      bool single = _singleRelations.contains(value['relationType']);
      String setValue = !single
          ? "i.$key = $result ?? <${value['model']}>[];"
          : value['dataType'].toString().endsWith('?')
          ? "i.$key = $result;"
          : """if ($result != null) {
            i.$key = $result!;
          }""";

      content +=
          """
      static Future<void> $getFunctionName(List<Model<${visitor.className}>> list) async {
        var result = await get${value['relationType']}<${visitor.className}, ${value['model']}>($queryFunctionName(list), list);
        for (dynamic i in list) {
          $setValue
        }
      }

      static ${value['model']}? $queryFunctionName(List<Model<${visitor.className}>> list) {
        return ${lcFirst(value['relationType'])}<${visitor.className}, ${value['model']}>(list
          ${value['morphTo'] == true ? '' : ", () => ${value['model']}()"}
          ${value['through'] == null ? '' : ", through: () => ${value['through']}()"}
          ${_getParamKeyValue(value, 'name')}
          ${_getParamKeyValue(value, 'typeColumn')}
          ${_getParamKeyValue(value, 'idColumn')}
          ${_getParamKeyValue(value, 'ownerKey')}
          ${_getParamKeyValue(value, 'foreignKey')}
          ${_getParamKeyValue(value, 'localKey')}
          ${_getParamKeyValue(value, 'relatedKey')}
          ${_getParamKeyValue(value, 'pivotForeignKey')}
          ${_getParamKeyValue(value, 'pivotRelatedForeignKey')}
          ${_getParamKeyValue(value, 'pivotTable')}
          ${_getParamKeyValue(value, 'throughForeignKey')}
          ${_getParamKeyValue(value, 'throughLocalKey')}
          ${_getPivotParams(value)}
          $relation
          $onQuery,
        );
      }
      """;
    });

    return {
      'mapResultContent': mapResultContent,
      'mapQueryContent': mapQueryContent,
      'content': content,
      'eagerLoad': eagerLoad,
    };
  }

  /// `withPivot:` and `withTimestamps:` of a many to many relation
  String _getPivotParams(Map<String, dynamic> value) {
    List<String>? columns = value['withPivot'];
    String code = columns == null || columns.isEmpty
        ? ''
        : ', withPivot: const <String>[${columns.map(_str).join(', ')}]';
    if (value['withTimestamps'] == true) code += ', withTimestamps: true';
    return code;
  }

  String _getParamKeyValue(Map<String, dynamic> value, String key) {
    return value[key] != null ? ', $key: ${_str(value[key])}' : '';
  }

  String _getTableNameSetter(String? tableName) {
    return tableName != null
        ? """
      @override
      String get tableName => ${_str(tableName)};
    """
        : '';
  }

  String _primaryKeySetterAndGetter(String primaryKey, String type) {
    return """
      $type? get $primaryKey => tempIdValue as $type?;

      set $primaryKey($type? val) => tempIdValue = val;
    """;
  }

  String _getCodeForFromMap(ModelVisitor visitor, bool decimals) {
    String content = '';
    String className = visitor.className;

    visitor.columns.forEach((filedName, values) {
      String key = _str(values['jsonKey']);
      String? beforeGet = values['beforeGet'];
      String setValue = '';

      if (beforeGet != null) {
        setValue = "$className.$beforeGet(m)";
      } else if (values['cast'] != null) {
        String as = values['nullable'] == false ? " as ${values['type']}" : '';
        setValue = "_${filedName}Cast.get(m[$key])$as";
      } else if (values['type'] == 'DateTime?') {
        /// one map read: a DateTime or null is used as it is
        setValue = """switch (m[$key]) {
              DateTime? v => v,
              Object? v => DateTime.parse(v as String),
            }
          """;
      } else {
        setValue = decimals
            ? _readValue('m[$key]', values['type'])
            : "m[$key] as ${values['type']}";
      }
      content += "..$filedName = $setValue\n";
    });
    return content += ';';
  }

  /// `true` when the `Model` the model sees has `$decimalColumns` (a newer
  /// dox_orm). With an older one, save() would write a rounded double over
  /// the exact digits of a Postgres decimal. So the model gets no
  /// conversion then, and works as before.
  bool _modelHasDecimalColumns(ClassElement element) {
    Element? model = element.firstFragment.libraryFragment.scope
        .lookup('Model')
        .getter;
    return model is ClassElement && model.getGetter(r'$decimalColumns') != null;
  }

  /// the type of the field of a column that [_readValue] converts, with no
  /// `?`. null for a column of another type, with a cast or a beforeGet.
  String? _decimalType(Map<String, dynamic> values) {
    if (values['beforeGet'] != null || values['cast'] != null) return null;
    String type = values['type'].replaceFirst('?', '');
    return const <String>['double', 'num', 'String'].contains(type)
        ? type
        : null;
  }

  /// `$decimalColumns`: save() compares these columns as fromMap() reads
  /// them. When two fields have one column, columnsToMap() has the value
  /// of the last one, so its type counts here.
  String _getCodeForDecimalColumns(ModelVisitor visitor) {
    Map<String, String?> types = <String, String?>{
      for (Map<String, dynamic> values in visitor.columns.values)
        values['jsonKey']: _decimalType(values),
    };
    String content = '';
    types.forEach((column, type) {
      if (type != null) content += '${_str(column)}: $type,';
    });
    if (content.isEmpty) return '';
    return '''
      @override
      Map<String, Type> get \$decimalColumns =>
          const <String, Type>{$content};
    ''';
  }

  /// the code that reads a column value into a field of [type].
  ///
  /// A decimal column is a String on Postgres (it keeps all the digits),
  /// a double on MySQL, and an int or a double on SQLite. So a `double`,
  /// `num` or `String` field also takes the other forms. The first case is
  /// the type of the field, and null has its own case: this order is as
  /// fast as a cast, and one `String?` case is slower. The last case throws
  /// the same TypeError as a cast.
  String _readValue(String value, String type) {
    String base = type.replaceFirst('?', '');
    String? cases = switch (base) {
      'double' => 'num v => v.toDouble(), String v => double.parse(v),',
      'num' => 'String v => num.parse(v),',
      'String' => r"num v => '$v',",
      _ => null,
    };
    if (cases == null) return '$value as $type';
    String none = type == base ? '' : 'null => null,';
    return 'switch ($value) '
        '{ $base v => v, $none $cases Object? v => v as $type, }';
  }

  /// setColumnValue() sets a field by its column name. increment() and
  /// decrement() on a model use it. A value that is not of the field type
  /// is not set, and it returns false. With [decimals], a number and a
  /// text become the type of the field, as in fromMap().
  String _getCodeForSetColumnValue(ModelVisitor visitor, bool decimals) {
    String className = visitor.className;
    String content = '';
    visitor.columns.forEach((fieldName, values) {
      String key = _str(values['jsonKey']);
      // each value is a dynamic or an Object?, so a check is dead code
      String check = values['type'] == 'dynamic' || values['type'] == 'Object?'
          ? ''
          : "if (value is! ${values['type']}) return false;";
      String convert = switch (decimals ? _decimalType(values) : null) {
        'double' =>
          'if (value is String) { value = double.tryParse(value) ?? value; } '
              'else if (value is num) { value = value.toDouble(); }',
        'num' => 'if (value is String) value = num.tryParse(value) ?? value;',
        'String' => r"if (value is num) value = '$value';",
        _ => '',
      };
      content +=
          """
        case $key:
          $convert
          $check
          instance.$fieldName = value;
          return true;
      """;
    });
    return """
      @override
      bool setColumnValue(String column, dynamic value) {
        $className instance = this as $className;
        switch (column) {
          $content
        }
        return false;
      }
    """;
  }

  /// `$copyColumnsFrom()` sets every column field to the field of another
  /// model of the same class. refresh() uses it, so a column with a cast
  /// or a beforeGet gets its value from the row too.
  String _getCodeForCopyColumns(ModelVisitor visitor) {
    String className = visitor.className;
    String content = '';
    for (String fieldName in visitor.columns.keys) {
      content += "..$fieldName = o.$fieldName\n";
    }
    return """
      @override
      bool \$copyColumnsFrom(Model<$className> other) {
        $className o = other as $className;
        (this as $className)
          $content;
        return true;
      }
    """;
  }

  /// members of `Model` that change what toJson() or writeJson() gives.
  /// A model with its own one, or one from a class or mixin above it that
  /// is not `Model`, gets no writeJson(), so that member is still used.
  /// `$jsonHidden` is the getter that writeJson() asks for the hidden
  /// fields; toJson() does not read it.
  static const List<String> _jsonMethods = <String>[
    'toJson',
    'toMap',
    'columnsToMap',
    'convertToMap',
    'setComputedValues',
    'writeJson',
    r'$jsonHidden',
  ];

  /// `true` when the generator can write a `writeJson()` that gives the
  /// same JSON as toJson() of the model.
  ///
  /// The dox_orm and the dox_annotation that the model sees must have the
  /// parts it uses. With an older one it is not made, so the code still
  /// compiles.
  bool _canWriteJson(ModelVisitor visitor, ClassElement element) {
    LibraryFragment library = element.firstFragment.libraryFragment;
    Element? model = library.scope.lookup('Model').getter;
    if (model is! ClassElement || model.getGetter(r'$jsonHidden') == null) {
      return false;
    }
    if (!seesAnnotationClass(library, 'JsonWriter') ||
        !seesAnnotationClass(library, 'JsonWritable')) {
      return false;
    }

    /// its own member, or one from a class or a mixin above it. The
    /// members of `Model` itself (and of the classes above `Model`) are
    /// what writeJson() copies, so they do not count: a mixin `on Model`
    /// that adds only other members (like `HasRoles`) keeps writeJson().
    for (String name in _jsonMethods) {
      if (declaresAboveBase(element, name, model)) return false;
    }

    /// the value of a column with beforeSave needs the whole map
    if (visitor.columns.values.any((c) => c['beforeSave'] != null)) {
      return false;
    }

    /// a map keeps one value for a key that is there two times.
    /// writeJson() would write the key two times.
    List<String> keys = <String>[
      for (Map<String, dynamic> c in visitor.columns.values) c['jsonKey'],
      for (String relation in visitor.relations.keys) toSnakeCase(relation),
      ...visitor.computed.values,
    ];
    return keys.toSet().length == keys.length;
  }

  /// `writeJson()` writes the JSON of the model with no map in between.
  /// The JSON encoder of dox_core calls it, and not toJson().
  ///
  /// The keys have the order of toJson(): the columns, the eager
  /// relations, the preloaded relations, then the computed values. When
  /// the JSON of a row needs more than that (see `Model.$jsonHidden`), or
  /// the row is of a class that extends the model, it writes the map of
  /// toJson().
  String _getCodeForWriteJson(ModelVisitor visitor, ClassElement element) {
    if (!_canWriteJson(visitor, element)) return '';
    String className = visitor.className;

    /// one field: its key and its value, when the key is not hidden
    String field(String key, String write, {String? when}) {
      String shown = 'all || !hide.contains(${_str(key)})';
      if (when != null) shown = '$when && ($shown)';
      return 'if ($shown) { w.key(${_str(key)}); $write; }\n';
    }

    String content = '';
    visitor.columns.forEach((fieldName, values) {
      String value = _toMapValue(fieldName, values);
      bool cast = values['cast'] != null && values['beforeGet'] == null;
      String type = values['type'].toString().replaceFirst('?', '');
      String write = cast
          ? 'w.value($value)'
          : type == 'DateTime'
          ? 'w.dateTime(instance.$fieldName)'
          : type == 'int'
          ? 'w.integer($value)'
          : type == 'String'
          ? 'w.string($value)'
          : 'w.value($value)';
      content += field(values['jsonKey'], write);
    });

    String preloaded = '';
    visitor.relations.forEach((key, value) {
      String write = 'w.value(instance.$key)';
      if (value['eager'] == true) {
        content += field(toSnakeCase(key), write);
      } else {
        preloaded += field(
          toSnakeCase(key),
          write,
          when: 'preload.contains(${_str(key)})',
        );
      }
    });
    if (preloaded.isNotEmpty) {
      content += 'List<String> preload = getPreload();\n$preloaded';
    }
    visitor.computed.forEach((getter, jsonKey) {
      content += field(jsonKey, 'w.value(instance.$getter)');
    });

    return """
      @override
      void writeJson(JsonWriter w) {
        List<String>? hide = \$jsonHidden;
        // a class that extends the model can have its own toJson()
        if (hide == null || runtimeType != $className) {
          w.value(toJson());
          return;
        }
        bool all = hide.isEmpty;
        $className instance = this as $className;
        w.startObject();
        ${content.trimRight()}
        w.endObject();
      }
    """;
  }

  /// `readJson()` gives one column key of toJson(), with no map. The
  /// template engine of dox_view calls it for `{{ post.title }}`. It is
  /// made only with [writeJson], so the same checks of [_canWriteJson]
  /// apply, and only when the dox_annotation of the model has
  /// `JsonReadable`.
  ///
  /// Each value is the value of toJson(): the same expression as in
  /// columnsToMap(). Relations and computed values are not in the switch:
  /// they give [missing], so the engine reads them from the toJson() map
  /// that it keeps for the render. Thus a relation map is made, and a
  /// computed getter runs, one time for each render, as before. It also
  /// gives [missing] when toJson() does not have the key, or when the
  /// JSON of this row needs more (see `Model.$jsonHidden`).
  String _getCodeForReadJson(ModelVisitor visitor, ClassElement element) {
    LibraryFragment library = element.firstFragment.libraryFragment;
    if (!seesAnnotationClass(library, 'JsonReadable')) return '';
    String className = visitor.className;
    String content = '';
    visitor.columns.forEach((fieldName, values) {
      content +=
          'case ${_str(values['jsonKey'])}: '
          'return ${_toMapValue(fieldName, values)};\n';
    });
    return """
      @override
      Object? readJson(String key, Object? missing) {
        List<String>? hide = \$jsonHidden;
        // a class that extends the model can have its own toJson()
        if (hide == null || runtimeType != $className || hide.contains(key)) {
          return missing;
        }
        $className instance = this as $className;
        switch (key) {
          ${content.trimRight()}
        }
        return missing;
      }
    """;
  }

  Map<String, dynamic> _getCodeForToMap(ModelVisitor visitor) {
    String jsonMapper = '';
    String parseContent = '';
    String relationContent = '';
    List<String> tableColumns = [];
    String className = visitor.className;
    visitor.columns.forEach((filedName, values) {
      String? beforeSave = values['beforeSave'];
      String key = _str(values['jsonKey']);
      String setValue = _toMapValue(filedName, values);

      if (beforeSave != null) {
        parseContent += "map[$key] = $className.$beforeSave(map);\n";
      }
      jsonMapper += "$key : $setValue,\n";
      tableColumns.add(key);
    });

    String toMapRelation = "\nList<String> preload = getPreload();\n";
    List<String> preloadRelations = [];

    visitor.relations.forEach((key, value) {
      if (value['eager'] == true) {
        relationContent +=
            "map[${_str(toSnakeCase(key))}] = toMap(instance.$key);\n";
      } else {
        preloadRelations.add(key);
        toMapRelation +=
            """
        if (preload.contains(${_str(key)})) {
          map[${_str(toSnakeCase(key))}] = toMap(instance.$key);
        }
        """;
      }
    });

    if (preloadRelations.isNotEmpty) {
      relationContent += toMapRelation;
    }

    return {
      'jsonMapper': jsonMapper,
      'parseContent': parseContent,
      'relationContent': relationContent,
      'tableColumns': tableColumns,
    };
  }
}
