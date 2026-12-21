import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/type_system.dart';

import '../openapi/ast_finders.dart';
import 'json_schema_reader.dart';
import 'json_shape.dart';
import 'local_reader.dart';
import 'subclass_index.dart';

/// Finds the JSON Schema of a value from the code that makes it.
///
/// The static type is used when it tells enough. A type like
/// `Map<String, dynamic>` does not, so the code is read: map and list
/// literals, local variables, and the body of the method that is called.
///
/// It only tells what is sure. Everything else gives null, and the caller
/// uses the static type. A method is read once for the same type
/// arguments, so the work grows with the code and not with the calls.
class ValueReader {
  ValueReader(this.types, {this.extended = const <String>{}, this.subclasses});

  final JsonSchemaReader types;

  /// Names of the classes that another class extends or implements. The
  /// container can give the other class at runtime, so the body of a
  /// method of these is not used.
  final Set<String> extended;

  /// The same for the classes of packages.
  final SubclassIndex? subclasses;

  /// how many local variables are followed, one inside the other
  static const int _maxDepth = 6;

  /// How many values one build reads: about one second of work. An app
  /// with 800 routes reads 8,000. After that nothing more is known, so a
  /// build always ends.
  static const int _maxSteps = 100000;

  /// how often one method is read inside itself, with other type
  /// arguments each time, like `Box<Box<Post>>`
  static const int _maxNested = 5;

  int _steps = 0;

  List<Element> _calls = <Element>[];

  /// what each method gives, for each set of type arguments
  final Map<Element, List<ReadResult>> _results = <Element, List<ReadResult>>{};

  /// how often each method is being read now
  final Map<Element, int> _running = <Element, int>{};

  int _reading = 0;

  /// true when a type is found in code, not in a declaration
  bool get isReading => _reading > 0;

  /// what the type parameters are in the code that is read now, like
  /// `T` = `Post` inside `Pagination<Post>.toJson()`
  Map<TypeParameterElement, DartType> _bound =
      <TypeParameterElement, DartType>{};
  final List<Map<TypeParameterElement, DartType>> _outer =
      <Map<TypeParameterElement, DartType>>[];

  /// [type] with the real types in place of the type parameters. One that
  /// is not known is `dynamic`.
  DartType real(DartType type) {
    if (type is TypeParameterType) {
      DartType value =
          _bound[type.element] ??
          type.element.library!.typeProvider.dynamicType;
      return type.nullabilitySuffix == NullabilitySuffix.question
          ? _orNull(value)
          : value;
    }
    if (type is! InterfaceType || type.typeArguments.isEmpty) return type;
    return type.element.instantiate(
      typeArguments: <DartType>[
        for (DartType argument in type.typeArguments) real(argument),
      ],
      nullabilitySuffix: type.nullabilitySuffix,
    );
  }

  DartType _orNull(DartType type) {
    if (type is! InterfaceType) return type;
    return type.element.instantiate(
      typeArguments: type.typeArguments,
      nullabilitySuffix: NullabilitySuffix.question,
    );
  }

  /// true when [type] can be null
  bool isNullable(DartType? type) {
    if (type == null) return true;
    DartType value = types.valueType(real(type));
    return value is DynamicType ||
        value.nullabilitySuffix == NullabilitySuffix.question;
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
    if (++_steps > _maxSteps) return null;
    _reading++;
    try {
      return await _value(node);
    } finally {
      _reading--;
    }
  }

  Future<Map<String, dynamic>?> _value(Expression node) async {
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
    if (value is InstanceCreationExpression) {
      Map<String, dynamic>? made = await _serializer(value);
      if (made != null) return made;
    }
    DartType? type = value.staticType;
    if (type == null) return null;
    Map<String, dynamic>? plain = await types.of(type);
    if (!types.isVague(type) && !JsonShape.isWeak(plain)) return plain;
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
      Map<String, dynamic>? some = given == null
          ? null
          : JsonShape.withoutNull(given);
      Map<String, dynamic>? plain = some == null ? null : types.complete(some);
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
        shape.merge(schema, certain: certain && identical(some, given));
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

  /// A serializer that is made here: the value that it gets tells if it
  /// gives one object, a list or null. Null when that is not known.
  Future<Map<String, dynamic>?> _serializer(
    InstanceCreationExpression node,
  ) async {
    DartType? type = node.staticType;
    if (type is! InterfaceType) return null;
    DartType? item = types.serializedType(real(type) as InterfaceType);
    ConstructorElement? maker = node.constructorName.element;
    if (item == null || maker == null) return null;
    DartType? given = await _dataType(maker, node.argumentList);
    if (given == null) return null;
    DartType data = real(given);
    if (data is DynamicType) return null;
    // the same checks as the constructor of `Serializer`
    TypeSystem system = type.element.library.typeSystem;
    if (system.isSubtypeOf(data, item)) {
      return types.serialized(type, exact: true);
    }
    if (data.isDartCoreNull) return JsonShape.nullType;
    DartType value = system.promoteToNonNull(data);
    bool one = system.isSubtypeOf(value, item);
    bool many =
        value is InterfaceType &&
        value.isDartCoreList &&
        system.isSubtypeOf(value.typeArguments.first, item);
    if (!one && !many) return null;
    Map<String, dynamic> schema = await types.serialized(type, exact: true);
    if (!one) schema = _array(schema);
    return isNullable(data) ? JsonShape.orNull(schema) : schema;
  }

  /// The type of the value that `Serializer(data)` gets when [maker] is
  /// called with [args], or null when it is not known.
  Future<DartType?> _dataType(
    ConstructorElement maker,
    ArgumentList args,
  ) async {
    Object? source = await _dataSource(maker.baseElement);
    if (source is Expression) return source.staticType;
    for (Argument argument in args.arguments) {
      if (source != null &&
          argument.correspondingParameter?.baseElement == source) {
        return argument.argumentExpression.staticType;
      }
    }
    return null;
  }

  /// Where the `data` of the `Serializer` constructor comes from: a
  /// parameter of [maker], or an expression in it. Null when not known.
  Future<Object?> _dataSource(ConstructorElement maker) async {
    if (maker.isFactory) return null;
    if (maker.enclosingElement.displayName == 'Serializer') {
      return maker.formalParameters.firstOrNull;
    }
    AstNode? node = await types.ast.of(maker);
    if (node is! ConstructorDeclaration) return null;
    SuperConstructorInvocation? call;
    for (ConstructorInitializer item in node.initializers) {
      if (item is RedirectingConstructorInvocation) return null;
      if (item is SuperConstructorInvocation) call = item;
    }
    ConstructorElement? parent = call?.element ?? maker.superConstructor;
    if (parent == null) return null;
    Object? source = await _dataSource(parent.baseElement);
    if (source is! FormalParameterElement) return source;
    for (FormalParameterElement param in maker.formalParameters) {
      if (param is SuperFormalParameterElement &&
          param.superConstructorParameter?.baseElement == source) {
        return param;
      }
    }
    for (Argument argument in call?.argumentList.arguments ?? <Argument>[]) {
      if (argument.correspondingParameter?.baseElement != source) continue;
      Expression value = argument.argumentExpression.unParenthesized;
      Element? element = value is SimpleIdentifier ? value.element : null;
      return element is FormalParameterElement ? element : value;
    }
    return null;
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
    // a `Map` or a `Stream` has a `map()` too
    if (node.staticType?.isDartCoreIterable != true) return null;
    Expression function = args.first.argumentExpression.unParenthesized;
    Map<String, dynamic>? item;
    if (function is FunctionExpression) {
      if (function.body.isGenerator || function.body.isAsynchronous) {
        return null;
      }
      DartType? type = function.staticType;
      item = await _returned(
        function.body,
        type is FunctionType ? type.returnType : null,
      );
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
    if (!uses.known || !_enter(variable, _bound)) return null;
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
      // keys can not be added to a model or to one of many shapes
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
    return schema == null
        ? null
        : types.complete(JsonShape.withoutNull(schema));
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
    Map<String, dynamic>? schema = await _calledJson(node);
    if (schema == null) {
      CallTarget? call = _target(node);
      if (call != null) schema = await _result(call);
    }
    return schema != null && _canStop(node) ? JsonShape.orNull(schema) : schema;
  }

  /// `value.toJson()`: the JSON of the value
  Future<Map<String, dynamic>?> _calledJson(Expression node) async {
    if (node is! MethodInvocation || node.methodName.name != 'toJson') {
      return null;
    }
    Expression? target = node.realTarget;
    DartType? type = target?.staticType;
    if (type == null || target is SuperExpression) return null;
    Map<String, dynamic>? schema = types.isVague(type)
        ? await of(target!)
        : await types.of(type);
    return JsonShape.isWeak(schema) ? null : schema;
  }

  /// true when a `?.` in [node] can end it early with null. The type tells
  /// that too, but not when it is `dynamic`.
  bool _canStop(Expression node) {
    Expression? part = node;
    while (part != null) {
      bool stops = switch (part) {
        MethodInvocation() => part.isNullAware,
        PropertyAccess() => part.isNullAware,
        IndexExpression() => part.isNullAware,
        _ => false,
      };
      if (stops) return true;
      part = switch (part) {
        MethodInvocation() => part.realTarget,
        PropertyAccess() => part.realTarget,
        IndexExpression() => part.realTarget,
        PostfixExpression() => part.operand,
        _ => null,
      };
    }
    return false;
  }

  /// The schema of what the `toJson()` of [type] gives.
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
    _reading++;
    try {
      DartType type = element.returnType;
      Map<String, dynamic>? plain = await types.of(type);
      if (!types.isVague(type) && !JsonShape.isWeak(plain)) return plain;
      CallTarget call = CallTarget(
        element.baseElement,
        receiver: receiver,
        exact: exact,
      );
      return await _result(call) ?? plain;
    } finally {
      _reading--;
    }
  }

  /// What the code of [call] gives. It is read once, away from the code
  /// that calls it, so the result does not depend on the caller.
  Future<Map<String, dynamic>?> _result(CallTarget call) async {
    ExecutableElement element = call.element;
    if (element.library.isInSdk || _canChange(call)) return null;
    Map<TypeParameterElement, DartType> bound = _bindings(call);
    List<ReadResult> known = _results[element] ??= <ReadResult>[];
    for (ReadResult result in known) {
      if (result.isFor(bound)) return result.schema;
    }
    int running = _running[element] ?? 0;
    if (running >= _maxNested) return null;
    _running[element] = running + 1;
    // it has no schema yet, so a loop of calls ends here
    ReadResult result = ReadResult(bound);
    known.add(result);
    List<Element> calls = _calls;
    Map<TypeParameterElement, DartType> before = _bound;
    _calls = <Element>[];
    _bound = bound;
    try {
      FunctionBody? body = await _body(element);
      Map<String, dynamic>? schema = body == null
          ? null
          : await _returned(body, element.returnType);
      if (schema != null && JsonShape.isBig(schema)) schema = null;
      return result.schema = schema;
    } finally {
      _calls = calls;
      _bound = before;
      _running[element] = running;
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

  /// true when [body] can end with no value, so it gives null: at a
  /// `return;`, or at its end
  bool mayEnd(FunctionBody body, DartType? type) {
    if (body is! BlockFunctionBody || !isNullable(type)) return false;
    if (ReturnCollector.read(body).bare) return true;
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
    CallTarget? call = _target(node);
    if (call == null || call.element.library.isInSdk || _canChange(call)) {
      return null;
    }
    FunctionBody? body = await _body(call.element);
    if (body == null) return null;
    Map<TypeParameterElement, DartType> bound = _bindings(call);
    return _enter(call.element, bound) ? body : null;
  }

  /// The method, function or getter that [node] calls, or null.
  CallTarget? _target(Expression node) {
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
    // a method with no call is the method itself, not what it gives
    if (node is! MethodInvocation && element is! GetterElement) return null;
    DartType? type = target?.staticType;
    DartType? receiver = type == null ? null : real(type);
    return CallTarget(
      element.baseElement,
      receiver: receiver is InterfaceType ? receiver : null,
      typeArgs: typeArgs,
      isOwn: target == null,
      exact: target is SuperExpression,
    );
  }

  /// the code of [element], or null when there is none to read
  Future<FunctionBody?> _body(ExecutableElement element) async {
    if (++_steps > _maxSteps) return null;
    AstNode? node = await types.ast.of(element);
    FunctionBody? body = switch (node) {
      MethodDeclaration() => node.body,
      FunctionDeclaration() => node.functionExpression.body,
      _ => null,
    };
    if (body == null || body.isGenerator) return null;
    return body is BlockFunctionBody || body is ExpressionFunctionBody
        ? body
        : null;
  }

  /// true when another class can give its own version of the method
  bool _canChange(CallTarget call) {
    Element? owner = call.element.enclosingElement;
    if (call.exact || call.element.isStatic || owner is! InterfaceElement) {
      return false;
    }
    return _isExtended(owner) || _isExtended(call.receiver?.element);
  }

  bool _isExtended(InterfaceElement? element) {
    if (element == null) return false;
    return extended.contains(element.displayName) ||
        (subclasses?.hasSubclass(element) ?? false);
  }

  /// what the type parameters are in the code of [call]
  Map<TypeParameterElement, DartType> _bindings(CallTarget call) {
    Map<TypeParameterElement, DartType> bound =
        <TypeParameterElement, DartType>{};
    Element? owner = call.element.enclosingElement;
    if (owner is InterfaceElement) {
      List<DartType>? given = call.receiver?.asInstanceOf(owner)?.typeArguments;
      for (int i = 0; i < owner.typeParameters.length; i++) {
        TypeParameterElement name = owner.typeParameters[i];
        DartType? value = given == null
            ? (call.isOwn ? _bound[name] : null)
            : real(given[i]);
        if (value != null) bound[name] = value;
      }
    } else if (owner is ExecutableElement) {
      // a function inside a function sees its type parameters
      bound.addAll(_bound);
    }
    List<TypeParameterElement> names = call.element.typeParameters;
    for (int i = 0; i < names.length && i < call.typeArgs.length; i++) {
      bound[names[i]] = real(call.typeArgs[i]);
    }
    return bound;
  }

  bool _enter(Element element, Map<TypeParameterElement, DartType> bound) {
    if (_calls.length >= _maxDepth || _calls.contains(element)) return false;
    _calls.add(element);
    _outer.add(_bound);
    _bound = bound;
    return true;
  }

  /// Ends what [enter] started.
  void leave() {
    _calls.removeLast();
    _bound = _outer.removeLast();
  }
}

/// One call of a method, a function or a getter.
class CallTarget {
  const CallTarget(
    this.element, {
    this.receiver,
    this.typeArgs = const <DartType>[],
    this.isOwn = false,
    this.exact = false,
  });

  final ExecutableElement element;

  /// the type of the object, with no type parameters in it
  final InterfaceType? receiver;
  final List<DartType> typeArgs;

  /// true for a call with no object: `name()` in the class itself
  final bool isOwn;

  /// true when it is surely this method, and not one of a class below
  final bool exact;
}

/// What one method gives for one set of type arguments.
class ReadResult {
  ReadResult(this.bound);

  final Map<TypeParameterElement, DartType> bound;
  Map<String, dynamic>? schema;

  bool isFor(Map<TypeParameterElement, DartType> other) {
    if (other.length != bound.length) return false;
    for (MapEntry<TypeParameterElement, DartType> entry in bound.entries) {
      if (other[entry.key] != entry.value) return false;
    }
    return true;
  }
}
