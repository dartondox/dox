import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../util.dart';

/// One `Route.get('path', controller.method)` call.
class RouteCall {
  const RouteCall(
    this.method,
    this.path,
    this.controller,
    this.action, {
    this.fullPath = false,
  });

  /// HTTP method in upper case.
  final String method;

  /// The path, or null when it is not a constant string.
  final String? path;

  /// The class of the handler method.
  final ClassElement controller;

  /// The handler method name.
  final String action;

  /// True when [path] is all of the path. False when the scanner does not
  /// know if a prefix comes before it.
  final bool fullPath;

  /// `Class.method`
  String get id => '${controller.displayName}.$action';
}

/// A function, method or initial value that can have route calls.
class _Code {
  _Code(this.node, this.element, this.owner);

  final AstNode node;
  final Element? element;

  /// the class that the code is in
  final InterfaceElement? owner;
}

/// Finds `Route.<method>(path, handler)` and `Route.resource(path, c)`
/// calls, and the controller method each one points to.
///
/// It follows the code as the app runs it: from `register()` of each
/// `Router`, into the groups and into the functions and methods that it
/// calls, also in other files. So each path has the prefix of the router
/// and of all groups, and [RouteCall.fullPath] is true.
///
/// Then it reads the route calls that no router reaches, for example in a
/// function that `main()` calls. A prefix can be missing there, so
/// [RouteCall.fullPath] is false.
///
/// Use [add] for each file, then [scan].
class RouteScanner {
  final List<RouteCall> calls = <RouteCall>[];

  final List<_Code> _codes = <_Code>[];
  final Map<Element, _Code> _byElement = <Element, _Code>{};

  /// first values of fields
  final Map<Element, Expression> _values = <Element, Expression>{};
  final List<InterfaceElement> _classes = <InterfaceElement>[];

  /// names of functions with a route call, or that call such a function
  final Set<String> _routing = <String>{};

  /// routes with a handler that has no name, like a closure
  final Set<String> _unnamed = <String>{};

  static String _key(String method, String path) {
    String plain = path.split('/').where(_isPart).join('/');
    return '$method /$plain';
  }

  static bool _isPart(String part) => part.isNotEmpty;

  /// a `Route.prefix(...)` call in the app changes the paths of the calls
  /// after it: then no path is sure
  bool _movesPrefix = false;

  /// reads the functions of a file
  void add(AstNode unit) {
    unit.accept(_CodeFinder(this));
  }

  /// finds the route calls of all files
  void scan() {
    List<_Code> routing = _findRouting();
    Set<_Code> read = <_Code>{};
    for (InterfaceElement type in _classes) {
      if (!_isRouter(type)) continue;
      _Code? register = _method(type, 'register');
      if (register == null || !routing.contains(register)) continue;
      String? prefix = _routerPrefix(type);
      _RouteReader(
        this,
        read,
        type,
        prefix ?? '',
        fullPath: prefix != null && !_movesPrefix,
      ).follow(register);
    }
    // the rest: first the code that no other code names, because it can
    // call the others inside a group
    Set<Element> named = <Element>{};
    for (_Code code in routing) {
      _References references = _References();
      code.node.accept(references);
      named.addAll(references.elements);
    }
    for (bool leaf in <bool>[false, true]) {
      for (_Code code in routing) {
        if (read.contains(code) || named.contains(code.element) != leaf) {
          continue;
        }
        InterfaceElement? owner = code.owner;
        _RouteReader(
          this,
          read,
          owner,
          owner == null ? '' : _routerPrefix(owner) ?? '',
          fullPath: false,
        ).follow(code);
      }
    }
    // a closure on the same path: the path does not tell which one is live
    for (int i = 0; i < calls.length; i++) {
      RouteCall call = calls[i];
      if (call.fullPath && _unnamed.contains(_key(call.method, call.path!))) {
        calls[i] = RouteCall(
          call.method,
          call.path,
          call.controller,
          call.action,
        );
      }
    }
  }

  void _addCall(RouteCall call) {
    for (RouteCall other in calls) {
      if (other.method == call.method &&
          other.path == call.path &&
          other.id == call.id &&
          other.fullPath == call.fullPath) {
        return;
      }
    }
    calls.add(call);
  }

  /// the code with route calls, and the code that leads to it
  List<_Code> _findRouting() {
    Map<_Code, Set<String>> names = <_Code, Set<String>>{};
    Set<_Code> found = <_Code>{};
    for (_Code code in _codes) {
      _References references = _References();
      code.node.accept(references);
      names[code] = references.names;
      if (references.movesPrefix) _movesPrefix = true;
      if (references.hasRoute) _mark(code, found);
    }
    int before;
    do {
      before = found.length;
      for (_Code code in _codes) {
        if (!found.contains(code) && names[code]!.any(_routing.contains)) {
          _mark(code, found);
        }
      }
    } while (found.length > before);
    return <_Code>[
      for (_Code code in _codes)
        if (found.contains(code)) code,
    ];
  }

  void _mark(_Code code, Set<_Code> found) {
    found.add(code);
    String? name = code.element?.name;
    if (name != null) _routing.add(name);
  }

  /// the method that runs for `name()` on an object of [type]
  _Code? _method(InterfaceElement type, String name) {
    MethodElement? method = type.thisType.lookUpMethod(
      name,
      type.library,
      concrete: true,
    );
    return _byElement[method?.baseElement];
  }

  static bool _isRouter(InterfaceElement type) {
    if (type is! ClassElement || type.isAbstract) return false;
    for (InterfaceType parent in type.allSupertypes) {
      if (parent.element.name == 'Router' &&
          isDoxCore(parent.element.library)) {
        return true;
      }
    }
    return false;
  }

  /// `String get prefix => 'api';` of a Router, or of its parent: `api/`,
  /// like `Route.prefix()` does at runtime. Null when it is not a constant.
  String? _routerPrefix(InterfaceElement type) {
    PropertyAccessorElement? getter = type.thisType
        .lookUpGetter('prefix', type.library, concrete: true)
        ?.baseElement;
    if (getter == null || isDoxCore(getter.library)) return '';
    AstNode? body = _byElement[getter]?.node;
    Expression? value;
    if (body is ExpressionFunctionBody) {
      value = body.expression;
    } else if (body is BlockFunctionBody) {
      List<Statement> statements = body.block.statements;
      Statement? only = statements.length == 1 ? statements.first : null;
      if (only is ReturnStatement) value = only.expression;
    } else if (getter.variable.isFinal || getter.variable.isConst) {
      value = _values[getter.variable];
    }
    String? text = value == null ? null : ConstantText.of(value);
    return text == null ? null : '$text/';
  }
}

/// Collects the functions, methods and first values of a file.
class _CodeFinder extends RecursiveAstVisitor<void> {
  _CodeFinder(this.scanner);

  final RouteScanner scanner;
  InterfaceElement? _owner;

  void _add(AstNode node, Element? element) {
    _Code code = _Code(node, element, _owner);
    scanner._codes.add(code);
    if (element != null) scanner._byElement[element] = code;
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    _owner = node.declaredFragment?.element;
    if (_owner != null) scanner._classes.add(_owner!);
    super.visitClassDeclaration(node);
    _owner = null;
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _add(node.body, node.declaredFragment?.element);
    super.visitMethodDeclaration(node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    _add(node.body, node.declaredFragment?.element);
    super.visitConstructorDeclaration(node);
  }

  /// also a function inside a function
  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _add(node.functionExpression.body, node.declaredFragment?.element);
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    Element? element = node.declaredFragment?.element;
    Expression? value = node.initializer;
    if (element is PropertyInducingElement && value != null) {
      scanner._values[element] = value;
      _add(value, null);
    }
    super.visitVariableDeclaration(node);
  }
}

/// The names and functions that a piece of code uses.
class _References extends RecursiveAstVisitor<void> {
  final Set<String> names = <String>{};
  final Set<Element> elements = <Element>{};
  bool hasRoute = false;
  bool movesPrefix = false;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    Element? element = node.element;
    if (element is! ExecutableElement) return;
    names.add(node.name);
    elements.add(element.baseElement);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (_RouteReader._isRoute(node.target)) {
      hasRoute = true;
      if (node.methodName.name == 'prefix') movesPrefix = true;
    }
    super.visitMethodInvocation(node);
  }

  /// it has its own [_Code]
  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {}
}

/// Reads the route calls of one router, with the prefix of the place
/// where the app runs each call.
class _RouteReader extends RecursiveAstVisitor<void> {
  _RouteReader(
    this.scanner,
    this.read,
    this.self,
    this.prefix, {
    required this.fullPath,
  });

  final RouteScanner scanner;

  /// all code that a reader went through
  final Set<_Code> read;

  /// the class of `this`
  InterfaceElement? self;

  /// the prefix of the router and the groups. After one that is not a
  /// constant string, only the part behind it, and [fullPath] is false.
  String prefix;

  /// see [RouteCall.fullPath]
  bool fullPath;

  /// the code being read now, so a function that calls itself does not loop
  final Set<_Code> _open = <_Code>{};

  /// what was read before with the same prefix: reading it again gives the
  /// same routes. Without this, helpers that call each other take a time
  /// that doubles with each level.
  final Set<(_Code, InterfaceElement?, String, bool)> _done =
      <(_Code, InterfaceElement?, String, bool)>{};

  static const Set<String> _methods = <String>{
    'get',
    'post',
    'put',
    'patch',
    'delete',
    'options',
  };

  /// the methods of `Route.any`
  static const List<String> _anyMethods = <String>[
    'GET',
    'POST',
    'PUT',
    'PATCH',
    'DELETE',
  ];

  /// `Route` methods that run a callback at once
  static const Set<String> _scopes = <String>{
    'group',
    'domain',
    'middleware',
    'enabledCors',
    'disabledCors',
  };

  /// The methods of `Route.resource` and their routes, by method name.
  static const Map<String, List<List<String>>> _resource =
      <String, List<List<String>>>{
        'index': <List<String>>[
          <String>['GET', ''],
        ],
        'create': <List<String>>[
          <String>['GET', '/create'],
        ],
        'store': <List<String>>[
          <String>['POST', ''],
        ],
        'show': <List<String>>[
          <String>['GET', '/{id}'],
        ],
        'edit': <List<String>>[
          <String>['GET', '/{id}/edit'],
        ],
        'update': <List<String>>[
          <String>['PUT', '/{id}'],
          <String>['PATCH', '/{id}'],
        ],
        'destroy': <List<String>>[
          <String>['DELETE', '/{id}'],
        ],
      };

  void follow(_Code code) {
    if (_open.contains(code)) return;
    if (!_done.add((code, self, prefix, fullPath))) return;
    _open.add(code);
    read.add(code);
    code.node.accept(this);
    _open.remove(code);
  }

  /// a function that is used, but not called here: nobody knows which
  /// prefix it runs with
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    Element? element = node.element;
    if (element is! ExecutableElement) return;
    _Code? code = scanner._byElement[element.baseElement];
    if (code == null || !scanner._routing.contains(element.name)) return;
    String before = prefix;
    bool beforeFull = fullPath;
    prefix = '';
    fullPath = false;
    follow(code);
    prefix = before;
    fullPath = beforeFull;
  }

  /// goes on in the function [element], called on [target]
  void _call(Element? element, Expression? target) {
    if (element is! ExecutableElement) return;
    InterfaceElement? before = self;
    _Code? code = scanner._byElement[element.baseElement];
    if (element is MethodElement && !element.isStatic) {
      DartType? type = target?.staticType;
      if (target != null && target is! ThisExpression) {
        if (target is! SuperExpression) {
          self = type is InterfaceType ? type.element : null;
        }
      }
      if (target is! SuperExpression && self != null) {
        code = scanner._method(self!, element.displayName);
      }
    }
    if (code != null && scanner._routing.contains(code.element?.name)) {
      follow(code);
    }
    self = before;
  }

  /// it is read where it is called
  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {}

  /// a closure that is not run by `Route` or by `dart:core`: nobody
  /// knows when it runs, so a prefix can be missing
  @override
  void visitFunctionExpression(FunctionExpression node) {
    bool before = fullPath;
    fullPath = false;
    super.visitFunctionExpression(node);
    fullPath = before;
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (_isRoute(node.target)) {
      if (_scopes.contains(node.methodName.name)) {
        _readScope(node);
      } else {
        _readRoute(node);
      }
      return;
    }
    Element? element = node.methodName.element;
    node.target?.accept(this);
    for (Argument argument in node.argumentList.arguments) {
      Expression value = argument.argumentExpression.unParenthesized;
      if (value is FunctionExpression &&
          element?.library?.uri.toString() == 'dart:core') {
        // like `guards.forEach((String guard) { ... })`
        value.body.accept(this);
      } else {
        value.accept(this);
      }
    }
    _call(element, node.realTarget);
  }

  void _readScope(MethodInvocation node) {
    List<Expression> args = _positional(node);
    if (args.isEmpty) return;
    String before = prefix;
    bool beforeFull = fullPath;
    if (node.methodName.name == 'group') {
      String? group = ConstantText.of(args.first);
      prefix = group == null ? '' : '$before/$group';
      if (group == null) fullPath = false;
    }
    Expression callback = args.last.unParenthesized;
    Element? named = _element(callback);
    if (callback is FunctionExpression) {
      callback.body.accept(this);
    } else if (named is ExecutableElement) {
      _call(named, _target(callback));
    } else {
      // like `withLog(() { ... })`
      callback.accept(this);
    }
    prefix = before;
    fullPath = beforeFull;
  }

  /// `users` of `users.register`. Null for `register`.
  static Expression? _target(Expression node) {
    if (node is PropertyAccess) return node.realTarget;
    if (node is PrefixedIdentifier && node.prefix.element is! PrefixElement) {
      return node.prefix;
    }
    return null;
  }

  static List<Expression> _positional(MethodInvocation node) {
    return <Expression>[
      for (Argument arg in node.argumentList.arguments)
        if (arg is! NamedArgument) arg.argumentExpression,
    ];
  }

  void _readRoute(MethodInvocation node) {
    List<Expression> args = _positional(node);
    String name = node.methodName.name;
    if (name == 'match') {
      if (args.length < 3) return;
      List<String>? methods = _matchMethods(args[0]);
      if (methods == null) return;
      _addRoute(methods, _path(args[1]), args[2], _typeArgument(node));
      return;
    }
    if (args.length < 2) return;
    String? path = _path(args[0]);
    if (name == 'resource') {
      _addResource(path, args[1], _parameter(node));
    } else if (name == 'any') {
      _addRoute(_anyMethods, path, args[1], _typeArgument(node));
    } else if (_methods.contains(name)) {
      List<String> methods = <String>[name.toUpperCase()];
      _addRoute(methods, path, args[1], _typeArgument(node));
    }
  }

  /// the path [node] with the prefix in front
  String? _path(Expression node) {
    String? written = ConstantText.of(node);
    if (written == null || prefix.isEmpty) return written;
    return '$prefix/$written'.replaceAll(RegExp('/+'), '/');
  }

  static List<String>? _matchMethods(Expression node) {
    List<String> methods = <String>[];
    if (node is! ListLiteral) {
      List<DartObject>? items = ConstantText._constant(node)?.toListValue();
      if (items == null) return null;
      for (DartObject item in items) {
        String? text = item.toStringValue();
        if (text == null) return null;
        methods.add(text.toUpperCase());
      }
      return methods;
    }
    for (CollectionElement item in node.elements) {
      String? text = item is Expression ? ConstantText.of(item) : null;
      if (text == null) return null;
      methods.add(text.toUpperCase());
    }
    return methods;
  }

  /// `parameter:` of `Route.resource`, null when it is not a constant
  static String? _parameter(MethodInvocation node) {
    for (Argument arg in node.argumentList.arguments) {
      if (arg is NamedArgument && arg.name.lexeme == 'parameter') {
        return ConstantText.of(arg.argumentExpression);
      }
    }
    return 'id';
  }

  /// `C` of `Route.get<C>(...)`, or null
  ClassElement? _typeArgument(MethodInvocation node) {
    NodeList<TypeAnnotation>? types = node.typeArguments?.arguments;
    if (types == null || types.length != 1) return null;
    DartType? type = types.first.type;
    if (type is! InterfaceType) return null;
    InterfaceElement element = type.element;
    return element is ClassElement ? element : null;
  }

  void _addRoute(
    List<String> methods,
    String? path,
    Expression handler,
    ClassElement? typed,
  ) {
    MethodElement? element = _controllerMethod(handler, typed);
    Element? owner = element?.enclosingElement;
    for (String method in methods) {
      if (element != null && owner is ClassElement) {
        _add(method, path, owner, element.displayName);
      } else if (path != null && fullPath) {
        scanner._unnamed.add(RouteScanner._key(method, path));
      }
    }
  }

  /// the controller method of [handler], or null for a closure
  static MethodElement? _controllerMethod(
    Expression handler,
    ClassElement? typed,
  ) {
    Expression plain = handler.unParenthesized;
    if (plain is ListLiteral && plain.elements.isNotEmpty) {
      CollectionElement last = plain.elements.last;
      if (last is! Expression) return null;
      plain = last.unParenthesized;
    }
    // `(UserController c) => c.index`: the method it picks
    if (plain is FunctionExpression) {
      FunctionBody body = plain.body;
      if (body is! ExpressionFunctionBody) return null;
      plain = body.expression.unParenthesized;
    }
    Element? element = _element(plain);
    if (element is! MethodElement && typed != null) {
      String? name = _memberName(plain);
      element = name == null ? null : typed.getMethod(name);
    }
    return element is MethodElement && !element.isStatic ? element : null;
  }

  void _add(String method, String? path, ClassElement owner, String action) {
    scanner._addCall(
      RouteCall(
        method,
        path,
        owner,
        action,
        fullPath: fullPath && path != null,
      ),
    );
  }

  void _addResource(String? path, Expression controller, String? parameter) {
    // `Route.resource('blogs', BlogController)`: a class from the container
    Element? literal = controller is TypeLiteral
        ? controller.type.element
        : _element(controller);
    InterfaceElement? element;
    if (literal is ClassElement) {
      element = literal;
    } else {
      DartType? type = controller.staticType;
      if (type is! InterfaceType) return;
      element = type.element;
    }
    if (element is! ClassElement) return;
    for (MethodElement method in element.methods) {
      List<List<String>>? routes = _resource[method.displayName];
      if (routes == null || method.isStatic) continue;
      for (List<String> route in routes) {
        bool known = parameter != null || !route[1].contains('{id}');
        String end = route[1].replaceFirst('{id}', '{$parameter}');
        _add(
          route[0],
          path == null || !known ? null : '$path$end',
          element,
          method.displayName,
        );
      }
    }
  }

  /// true for `Route` and `dox.Route`: the `Route` class of dox_core
  static bool _isRoute(Expression? target) {
    Element? element = target is SimpleIdentifier
        ? target.element
        : target is PrefixedIdentifier
        ? target.identifier.element
        : null;
    return element is ClassElement &&
        element.name == 'Route' &&
        isDoxCore(element.library);
  }

  static Element? _element(Expression node) {
    if (node is SimpleIdentifier) return node.element;
    if (node is PrefixedIdentifier) return node.identifier.element;
    if (node is PropertyAccess) return node.propertyName.element;
    return null;
  }

  static String? _memberName(Expression node) {
    if (node is PrefixedIdentifier) return node.identifier.name;
    if (node is PropertyAccess) return node.propertyName.name;
    return null;
  }
}

/// Reads constant strings from code.
class ConstantText {
  const ConstantText._();

  /// The text of a plain string, of a constant, or of a string with only
  /// constants in it. Null for each other expression.
  static String? of(Expression node) {
    Expression plain = node.unParenthesized;
    if (plain is SimpleStringLiteral) return plain.value;
    if (plain is AdjacentStrings) return _join(plain.strings);
    if (plain is StringInterpolation) return _interpolation(plain);
    if (plain is BinaryExpression) {
      if (plain.operator.lexeme != '+') return null;
      return _join(<Expression>[plain.leftOperand, plain.rightOperand]);
    }
    return _constant(plain)?.toStringValue();
  }

  /// true for a constant that comes from `String.fromEnvironment`: the app
  /// can be compiled with another value than the build sees
  static bool _fromEnvironment(VariableElement element) {
    _EnvironmentFinder finder = _EnvironmentFinder();
    element.constantInitializer?.accept(finder);
    return finder.found;
  }

  static DartObject? _constant(Expression node) {
    Element? element = _RouteReader._element(node);
    if (element is PropertyAccessorElement) element = element.variable;
    if (element is! VariableElement || !element.isConst) return null;
    DartObject? value = element.computeConstantValue();
    return value == null || _fromEnvironment(element) ? null : value;
  }

  static String? _join(List<Expression> parts) {
    StringBuffer text = StringBuffer();
    for (Expression part in parts) {
      String? value = of(part);
      if (value == null) return null;
      text.write(value);
    }
    return text.toString();
  }

  static String? _interpolation(StringInterpolation node) {
    StringBuffer text = StringBuffer();
    for (InterpolationElement part in node.elements) {
      if (part is InterpolationString) {
        text.write(part.value);
      } else if (part is InterpolationExpression) {
        Object? value =
            of(part.expression) ?? _constant(part.expression)?.toIntValue();
        if (value == null) return null;
        text.write(value);
      }
    }
    return text.toString();
  }
}

/// Looks for `fromEnvironment` in a constant, and in the constants that
/// it uses.
class _EnvironmentFinder extends RecursiveAstVisitor<void> {
  bool found = false;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    Element? element = node.element;
    if (element is PropertyAccessorElement) element = element.variable;
    if (element is VariableElement && element.isConst) {
      element.constantInitializer?.accept(this);
    }
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (node.constructorName.name?.name == 'fromEnvironment') found = true;
    super.visitInstanceCreationExpression(node);
  }
}
