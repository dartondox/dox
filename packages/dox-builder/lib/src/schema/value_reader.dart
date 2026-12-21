import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';

import '../openapi/ast_finders.dart';
import 'json_schema_reader.dart';
import 'json_shape.dart';
import 'local_reader.dart';

/// Finds the JSON Schema of a value from the code that makes it.
///
/// The static type is used when it tells enough. A type like
/// `Map<String, dynamic>` does not, so the code is read: map and list
/// literals, local variables, and the body of the method that is called.
///
/// It only tells what is sure. Everything else gives null, and the caller
/// uses the static type.
class ValueReader {
  ValueReader(this.types, {this.extended = const <String>{}});

  final JsonSchemaReader types;

  /// Names of the classes that another class extends or implements. The
  /// container can give the other class at runtime, so the body of a
  /// method of these is not used.
  final Set<String> extended;

  /// how many calls are followed, one inside the other
  static const int _maxDepth = 6;

  final List<Element> _calls = <Element>[];

  /// what the type parameters are in the code that is read now, like
  /// `T` = `Post` inside `Pagination<Post>.toJson()`
  Map<TypeParameterElement, DartType> _bound =
      <TypeParameterElement, DartType>{};
  final List<Map<TypeParameterElement, DartType>> _outer =
      <Map<TypeParameterElement, DartType>>[];

  /// [type], or the real type when it is a known type parameter.
  DartType bound(DartType type) {
    return type is TypeParameterType ? _bound[type.element] ?? type : type;
  }

  /// true when [type] can be null
  bool isNullable(DartType? type) {
    if (type == null) return true;
    DartType value = types.valueType(type);
    return value is DynamicType ||
        value.nullabilitySuffix == NullabilitySuffix.question ||
        bound(value).nullabilitySuffix == NullabilitySuffix.question;
  }

  /// true for a `Map` or a `List` that is not nullable. Dart checks it, so
  /// a `null` in the code can not get out.
  bool isNeverNull(DartType? type) {
    if (type == null || isNullable(type)) return false;
    DartType value = types.valueType(type);
    return value.isDartCoreMap || value.isDartCoreList;
  }

  /// The schema of the value of [node], or null when it is not known.
  Future<Map<String, dynamic>?> of(Expression node) async {
    Expression value = node.unParenthesized;
    if (value is AwaitExpression) return of(value.expression);
    if (value is NullLiteral) return JsonShape.nullType;
    if (value is PostfixExpression && value.operator.type == TokenType.BANG) {
      Map<String, dynamic>? schema = await of(value.operand);
      return schema == null ? null : JsonShape.withoutNull(schema);
    }
    if (value is SetOrMapLiteral && value.isMap && value.elements.isNotEmpty) {
      Map<String, dynamic> schema = (await shape(value)).toSchema();
      if (!JsonShape.isWeak(schema)) return schema;
    }
    Map<String, dynamic>? made = await _serializer(value);
    if (made != null) return made;
    DartType? type = value.staticType;
    if (type == null) return null;
    Map<String, dynamic>? plain = await types.of(type);
    if (!JsonShape.isWeak(plain)) return plain;
    Map<String, dynamic>? read = await _read(value);
    if (read == null) return plain;
    // a `Map?` that the code always sets is still a `Map?`
    return isNullable(type) && types.valueType(type) is! DynamicType
        ? JsonShape.orNull(read)
        : read;
  }

  /// One schema for the values of [nodes], or null when one is not known.
  /// A `throw` gives no value.
  Future<Map<String, dynamic>?> ofAll(Iterable<Expression> nodes) async {
    List<Map<String, dynamic>> found = <Map<String, dynamic>>[];
    for (Expression node in nodes) {
      if (node.unParenthesized is ThrowExpression) continue;
      Map<String, dynamic>? schema = await of(node);
      if (schema == null) return null;
      found.add(schema);
    }
    return found.isEmpty ? null : JsonShape.union(found);
  }

  /// The keys of the map literal [node].
  Future<JsonShape> shape(SetOrMapLiteral node) async {
    JsonShape shape = JsonShape();
    for (CollectionElement item in node.elements) {
      await _entry(shape, item, true);
    }
    return shape;
  }

  Future<void> _entry(
    JsonShape shape,
    CollectionElement item,
    bool certain,
  ) async {
    if (item is MapLiteralEntry) {
      String? key = constantText(item.key);
      Map<String, dynamic> schema = await of(item.value) ?? <String, dynamic>{};
      // `'key': ?value` leaves the key out when the value is null
      bool skipsNull = item.valueQuestion != null;
      if (key == null) {
        shape.writeUnknown();
      } else {
        shape.write(
          key,
          skipsNull ? JsonShape.withoutNull(schema) : schema,
          certain: certain && !skipsNull,
        );
      }
    } else if (item is IfElement) {
      await _entry(shape, item.thenElement, false);
      CollectionElement? other = item.elseElement;
      if (other != null) await _entry(shape, other, false);
    } else if (item is SpreadElement) {
      Map<String, dynamic>? given = await of(item.expression);
      Map<String, dynamic>? plain = given == null
          ? null
          : JsonShape.withoutNull(given);
      Map<String, dynamic>? schema = plain == null
          ? null
          : types.resolve(plain);
      // a model can have more keys than its schema, like a `pivot`
      if (schema == null ||
          schema['properties'] == null ||
          JsonShape.isOpen(schema) ||
          !identical(schema, plain)) {
        shape.writeUnknown();
      }
      if (schema != null) {
        shape.merge(schema, certain: certain && identical(plain, given));
      }
    } else {
      shape.writeUnknown();
    }
  }

  /// The text of [node] when it is a plain string or a string constant.
  String? constantText(Expression node) {
    Expression value = node.unParenthesized;
    if (value is StringLiteral) return value.stringValue;
    return constant(value)?.toStringValue();
  }

  /// The value of the constant that [node] names, like
  /// `HttpStatus.created`, or null.
  DartObject? constant(Expression node) {
    Element? element = switch (node) {
      Identifier() => node.element,
      PropertyAccess() => node.propertyName.element,
      _ => null,
    };
    if (element is GetterElement) element = element.variable;
    if (element is! VariableElement || !element.isConst) return null;
    return element.computeConstantValue();
  }

  /// A serializer that is made here: its argument tells if the answer is
  /// one object or a list.
  Future<Map<String, dynamic>?> _serializer(Expression node) async {
    DartType? type = node.staticType;
    if (node is! InstanceCreationExpression ||
        type is! InterfaceType ||
        types.serializedType(type) == null) {
      return null;
    }
    Map<String, dynamic>? item = await types.of(type);
    List<Argument> args = node.argumentList.arguments;
    DartType? data = args.isEmpty
        ? null
        : args.first.argumentExpression.staticType;
    if (item == null || data == null) return item;
    if (data.isDartCoreList) {
      item = <String, dynamic>{'type': 'array', 'items': item};
    }
    return isNullable(data) && data is! DynamicType
        ? JsonShape.orNull(item)
        : item;
  }

  /// reads the code of [node], when its type does not tell enough
  Future<Map<String, dynamic>?> _read(Expression node) async {
    switch (node) {
      case ConditionalExpression():
        return ofAll(<Expression>[node.thenExpression, node.elseExpression]);
      case SwitchExpression():
        return ofAll(<Expression>[
          for (SwitchExpressionCase item in node.cases) item.expression,
        ]);
      case BinaryExpression()
          when node.operator.type == TokenType.QUESTION_QUESTION:
        Map<String, dynamic>? left = await of(node.leftOperand);
        if (left == null) return null;
        left = JsonShape.withoutNull(left);
        if (node.rightOperand.unParenthesized is ThrowExpression) return left;
        Map<String, dynamic>? right = await of(node.rightOperand);
        return right == null
            ? null
            : JsonShape.union(<Map<String, dynamic>>[left, right]);
      case AsExpression():
        return of(node.expression);
      case ListLiteral():
        return _list(node);
      case MethodInvocation():
        return await _mapped(node) ?? await _called(node);
      case SimpleIdentifier() when node.element is LocalVariableElement:
        return _local(node);
      case SimpleIdentifier() || PrefixedIdentifier() || PropertyAccess():
        return _called(node);
      default:
        return null;
    }
  }

  Future<Map<String, dynamic>?> _list(ListLiteral node) async {
    List<Map<String, dynamic>> items = <Map<String, dynamic>>[];
    for (CollectionElement item in node.elements) {
      if (!await _item(items, item)) return null;
    }
    return items.isEmpty ? null : _array(JsonShape.union(items));
  }

  /// adds the schema of a list element. false when it is not known.
  Future<bool> _item(
    List<Map<String, dynamic>> items,
    CollectionElement item,
  ) async {
    if (item is ForElement) return _item(items, item.body);
    if (item is IfElement) {
      CollectionElement? other = item.elseElement;
      return await _item(items, item.thenElement) &&
          (other == null || await _item(items, other));
    }
    Map<String, dynamic>? schema;
    if (item is Expression) schema = await of(item);
    if (item is SpreadElement) {
      Map<String, dynamic>? list = await of(item.expression);
      schema = list == null
          ? null
          : JsonShape.withoutNull(list)['items'] as Map<String, dynamic>?;
    }
    if (schema == null) return false;
    items.add(schema);
    return true;
  }

  Map<String, dynamic> _array(Map<String, dynamic> items) {
    return <String, dynamic>{'type': 'array', 'items': items};
  }

  /// `list.map(...).toList()`: a list of what the function gives
  Future<Map<String, dynamic>?> _mapped(MethodInvocation node) async {
    String name = node.methodName.name;
    Expression? target = node.realTarget?.unParenthesized;
    if (node.methodName.element?.library?.isInSdk != true) return null;
    if ((name == 'toList' || name == 'toSet') && target is MethodInvocation) {
      return _mapped(target);
    }
    List<Argument> args = node.argumentList.arguments;
    if (name != 'map' || args.length != 1) return null;
    if (target?.staticType?.isDartCoreMap ?? true) return null;
    Expression function = args.first.argumentExpression.unParenthesized;
    Map<String, dynamic>? item;
    if (function is FunctionExpression) {
      if (function.body.isGenerator || function.body.isAsynchronous) {
        return null;
      }
      item = await ofAll(ReturnCollector.of(function.body));
    } else if (function is Identifier) {
      Element? element = function.element;
      if (element is ExecutableElement) item = await returns(element);
    }
    return item == null ? null : _array(item);
  }

  /// A local variable: the value it gets, and the keys or items that are
  /// written into it later.
  Future<Map<String, dynamic>?> _local(SimpleIdentifier name) async {
    LocalUses uses = LocalUses.of(name);
    Element variable = name.element!;
    if (!uses.known || !_enter(variable)) return null;
    try {
      if (uses.writes.isEmpty) {
        Map<String, dynamic>? schema = await ofAll(uses.values);
        return schema == null || !uses.startsNull
            ? schema
            : JsonShape.orNull(schema);
      }
      return name.staticType?.isDartCoreMap ?? false
          ? await _writtenMap(name, uses)
          : await _writtenList(uses);
    } finally {
      leave();
    }
  }

  Future<Map<String, dynamic>?> _writtenMap(
    SimpleIdentifier name,
    LocalUses uses,
  ) async {
    List<Map<String, dynamic>> found = <Map<String, dynamic>>[];
    for (Expression value in uses.values) {
      Map<String, dynamic> start =
          await _start(value) ?? <String, dynamic>{'type': 'object'};
      // keys can not be added to a `$ref` or to one of many shapes
      if (start['type'] != 'object') return null;
      JsonShape shape = JsonShape.of(start);
      Map<String, int> count = <String, int>{};
      for (LocalWrite write in uses.writes) {
        String? key = write.key == null ? null : constantText(write.key!);
        if (key == null) {
          shape.writeUnknown();
          return shape.toSchema();
        }
        count[key] = (count[key] ?? 0) + 1;
      }
      for (LocalWrite write in uses.writes) {
        String key = constantText(write.key!)!;
        bool always = uses.always(write, name);
        shape.write(
          key,
          await of(write.value) ?? <String, dynamic>{},
          certain: always && count[key] == 1,
        );
        if (always) shape.required.add(key);
      }
      found.add(shape.toSchema());
    }
    return JsonShape.union(found);
  }

  /// the value a map variable starts with. An empty `{}` has no keys.
  Future<Map<String, dynamic>?> _start(Expression value) async {
    Expression node = value.unParenthesized;
    if (node is SetOrMapLiteral && node.isMap) {
      return (await shape(node)).toSchema();
    }
    Map<String, dynamic>? schema = await of(node);
    return schema == null ? null : JsonShape.withoutNull(schema);
  }

  Future<Map<String, dynamic>?> _writtenList(LocalUses uses) async {
    List<Map<String, dynamic>> items = <Map<String, dynamic>>[];
    for (Expression value in uses.values) {
      Expression node = value.unParenthesized;
      if (node is ListLiteral && node.elements.isEmpty) continue;
      Map<String, dynamic>? list = await of(node);
      Object? item = list == null ? null : JsonShape.withoutNull(list)['items'];
      if (item is! Map<String, dynamic>) return null;
      items.add(item);
    }
    for (LocalWrite write in uses.writes) {
      if (write.key != null) return null;
      Map<String, dynamic>? item = await of(write.value);
      if (item == null) return null;
      items.add(item);
    }
    return _array(JsonShape.union(items));
  }

  /// what the method or getter that [node] calls gives
  Future<Map<String, dynamic>?> _called(Expression node) async {
    if (node is MethodInvocation && node.methodName.name == 'toJson') {
      DartType? type = node.realTarget?.staticType;
      Map<String, dynamic>? schema = type == null ? null : await types.of(type);
      if (!JsonShape.isWeak(schema)) return schema;
    }
    FunctionBody? body = await enter(node);
    if (body == null) return null;
    try {
      return await _returned(body, node.staticType);
    } finally {
      leave();
    }
  }

  /// The schema of the JSON of an app class: what its `toJson()` gives.
  Future<Map<String, dynamic>?> toJson(InterfaceType type) async {
    MethodElement? method = type.lookUpMethod('toJson', type.element.library);
    return method == null ? null : returns(method, receiver: type);
  }

  /// The schema of what [element] returns, called on a [receiver].
  Future<Map<String, dynamic>?> returns(
    ExecutableElement element, {
    InterfaceType? receiver,
    bool exact = false,
  }) async {
    Map<String, dynamic>? plain = await types.of(element.returnType);
    if (!JsonShape.isWeak(plain)) return plain;
    FunctionBody? body = await _open(element, receiver, exact: exact);
    if (body == null) return plain;
    try {
      return await _returned(body, element.returnType) ?? plain;
    } finally {
      leave();
    }
  }

  /// the schema of the `return` values of [body]
  Future<Map<String, dynamic>?> _returned(
    FunctionBody body,
    DartType? type,
  ) async {
    Map<String, dynamic>? schema = await ofAll(<Expression>[
      for (Expression value in ReturnCollector.of(body))
        if (!isError(value.staticType)) value,
    ]);
    if (schema == null) return null;
    if (isNeverNull(type)) return JsonShape.withoutNull(schema);
    return mayEnd(body, type) ? JsonShape.orNull(schema) : schema;
  }

  /// true when [body] can end with no `return`, so it gives null
  bool mayEnd(FunctionBody body, DartType? type) {
    if (body is! BlockFunctionBody || !isNullable(type)) return false;
    Statement? last = body.block.statements.lastOrNull;
    if (last is ReturnStatement) return false;
    return last is! ExpressionStatement || last.expression is! ThrowExpression;
  }

  /// true for an exception. Dox sends it as an error answer.
  bool isError(DartType? type) {
    if (type is! InterfaceType) return false;
    for (InterfaceType parent in <InterfaceType>[type, ...type.allSupertypes]) {
      String name = parent.element.displayName;
      if (name == 'Exception' || name == 'Error' || name == 'IHttpException') {
        return true;
      }
    }
    return false;
  }

  /// The body of the method, function or getter that [node] calls, or
  /// null when it must not or can not be read. Call [leave] after it.
  Future<FunctionBody?> enter(Expression node) async {
    Element? element;
    Expression? target;
    List<DartType> typeArgs = const <DartType>[];
    if (node is MethodInvocation) {
      element = node.methodName.element;
      target = node.realTarget;
      typeArgs = node.typeArgumentTypes ?? const <DartType>[];
    } else if (node is PrefixedIdentifier) {
      element = node.identifier.element;
      target = node.prefix;
    } else if (node is PropertyAccess) {
      element = node.propertyName.element;
      target = node.realTarget;
    } else if (node is SimpleIdentifier) {
      element = node.element;
    }
    if (element is! ExecutableElement) return null;
    DartType? receiver = target?.staticType;
    return _open(
      element,
      receiver is InterfaceType ? receiver : null,
      typeArgs: typeArgs,
      exact: target is SuperExpression,
    );
  }

  Future<FunctionBody?> _open(
    ExecutableElement element,
    InterfaceType? receiver, {
    List<DartType> typeArgs = const <DartType>[],
    bool exact = false,
  }) async {
    ExecutableElement base = element.baseElement;
    if (base.library.isInSdk) return null;
    if (!exact && _canChange(base, receiver)) return null;
    AstNode? node = await types.ast.of(base);
    FunctionBody? body = switch (node) {
      MethodDeclaration() => node.body,
      FunctionDeclaration() => node.functionExpression.body,
      _ => null,
    };
    if (body == null || body.isGenerator) return null;
    if (body is! BlockFunctionBody && body is! ExpressionFunctionBody) {
      return null;
    }
    if (!_enter(base)) return null;
    Element? owner = base.enclosingElement;
    InterfaceType? self = owner is InterfaceElement
        ? receiver?.asInstanceOf(owner)
        : null;
    if (self != null) {
      _bind(self.element.typeParameters, self.typeArguments);
    }
    _bind(base.typeParameters, typeArgs);
    return body;
  }

  /// true when another class can give its own version of [element]
  bool _canChange(ExecutableElement element, InterfaceType? receiver) {
    Element? owner = element.enclosingElement;
    if (element.isStatic || owner is! InterfaceElement) return false;
    return extended.contains(owner.displayName) ||
        extended.contains(receiver?.element.displayName);
  }

  void _bind(List<TypeParameterElement> names, List<DartType> values) {
    for (int i = 0; i < names.length && i < values.length; i++) {
      DartType value = values[i];
      if (value is TypeParameterType) {
        DartType? known = _outer.last[value.element];
        if (known == null) {
          _bound.remove(names[i]);
          continue;
        }
        value = known;
      }
      _bound[names[i]] = value;
    }
  }

  bool _enter(Element element) {
    if (_calls.length >= _maxDepth || _calls.contains(element)) return false;
    _calls.add(element);
    _outer.add(_bound);
    _bound = Map<TypeParameterElement, DartType>.of(_bound);
    return true;
  }

  /// Ends what [enter] started.
  void leave() {
    _calls.removeLast();
    _bound = _outer.removeLast();
  }
}
