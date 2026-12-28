import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// One `Route.get('path', controller.method)` call.
class RouteCall {
  const RouteCall(this.method, this.path, this.controller, this.action);

  /// HTTP method in upper case.
  final String method;

  /// The path, or null when it is not a constant string.
  final String? path;

  /// The class of the handler method.
  final ClassElement controller;

  /// The handler method name.
  final String action;
}

/// Finds `Route.<method>(path, handler)` and `Route.resource(path, c)`
/// calls in a library, and the controller method each one points to.
///
/// The path has the prefixes of `Route.group('/users', ...)` and of the
/// `prefix` getter of a `Router` class, when they are plain strings,
/// the same way the router joins them at runtime. So two `'/'` routes in
/// two groups get two full paths.
///
/// The group callback can be a closure or a method or function of the
/// same file, like `Route.group('/auth', registerAuth)`. A method used
/// this way is read at the group, with the prefix, and not on its own.
class RouteScanner extends RecursiveAstVisitor<void> {
  final List<RouteCall> calls = <RouteCall>[];

  /// the prefix of the current router class and groups, or null when one
  /// of them is not a constant string
  String? _prefix = '';

  /// methods and functions of the current file, by element
  final Map<Element, FunctionBody> _bodies = <Element, FunctionBody>{};

  /// methods and functions of the current file used as a group callback
  final Set<Element> _groupCallbacks = <Element>{};

  /// group callbacks being read now, so a callback that groups itself
  /// does not loop
  final Set<Element> _reading = <Element>{};

  @override
  void visitCompilationUnit(CompilationUnit node) {
    _bodies.clear();
    _groupCallbacks.clear();
    for (CompilationUnitMember member in node.declarations) {
      if (member is FunctionDeclaration) {
        _addBody(
          member.declaredFragment?.element,
          member.functionExpression.body,
        );
      } else if (member is ClassDeclaration) {
        for (ClassMember inner in member.body.members) {
          if (inner is MethodDeclaration) {
            _addBody(inner.declaredFragment?.element, inner.body);
          }
        }
      }
    }
    node.accept(_GroupCallbackFinder(this));
    super.visitCompilationUnit(node);
  }

  void _addBody(Element? element, FunctionBody body) {
    if (element != null) _bodies[element] = body;
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    // ponytail: a group callback that is also called on its own is only
    // read with the group prefix. Rare in route files.
    if (_groupCallbacks.contains(node.declaredFragment?.element)) return;
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (_groupCallbacks.contains(node.declaredFragment?.element)) return;
    super.visitFunctionDeclaration(node);
  }

  /// the method or function a group callback points to, when it is in
  /// this file
  Element? _groupCallback(MethodInvocation node) {
    List<Expression> args = <Expression>[
      for (Argument arg in node.argumentList.arguments)
        if (arg is! NamedArgument) arg.argumentExpression,
    ];
    if (args.length < 2) return null;
    Element? element = _element(args[1].unParenthesized);
    return _bodies.containsKey(element) ? element : null;
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    String? old = _prefix;
    _prefix = _routerPrefix(node);
    super.visitClassDeclaration(node);
    _prefix = old;
  }

  /// `String get prefix => 'api';` of a Router: `api/`, like
  /// `Route.prefix()` does at runtime
  String? _routerPrefix(ClassDeclaration node) {
    for (ClassMember member in node.body.members) {
      if (member is! MethodDeclaration || !member.isGetter) continue;
      if (member.name.lexeme != 'prefix') continue;
      FunctionBody body = member.body;
      Expression? value;
      if (body is ExpressionFunctionBody) value = body.expression;
      if (body is BlockFunctionBody) {
        for (Statement statement in body.block.statements) {
          if (statement is ReturnStatement) value = statement.expression;
        }
      }
      String? text = value == null ? null : _path(value);
      return text == null ? null : '$text/';
    }
    return '';
  }

  static const Set<String> _methods = <String>{
    'get',
    'post',
    'put',
    'patch',
    'delete',
    'options',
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

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (_isGroup(node)) {
      String? old = _prefix;
      Expression first = node.argumentList.arguments.first.argumentExpression;
      String? group = _path(first);
      _prefix = old == null || group == null ? null : '$old/$group';
      super.visitMethodInvocation(node);
      Element? callback = _groupCallback(node);
      if (callback != null && _reading.add(callback)) {
        _bodies[callback]!.accept(this);
        _reading.remove(callback);
      }
      _prefix = old;
      return;
    }
    super.visitMethodInvocation(node);
    if (!_isRoute(node.target)) return;
    List<Expression> args = <Expression>[
      for (Argument arg in node.argumentList.arguments)
        if (arg is! NamedArgument) arg.argumentExpression,
    ];
    if (args.length < 2) return;
    String name = node.methodName.name;
    String? written = _path(args[0]);
    String? prefix = _prefix;
    String? path = written == null || prefix == null || prefix.isEmpty
        ? written
        : '$prefix/$written'.replaceAll(RegExp('/+'), '/');
    if (name == 'resource') {
      _addResource(path, args[1]);
    } else if (_methods.contains(name)) {
      _addRoute(name.toUpperCase(), path, args[1], _typeArgument(node));
    }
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
    String method,
    String? path,
    Expression handler,
    ClassElement? typed,
  ) {
    Expression plain = handler.unParenthesized;
    if (plain is ListLiteral && plain.elements.isNotEmpty) {
      CollectionElement last = plain.elements.last;
      if (last is! Expression) return;
      plain = last.unParenthesized;
    }
    // `(UserController c) => c.index`: the method it picks
    if (plain is FunctionExpression) {
      FunctionBody body = plain.body;
      if (body is! ExpressionFunctionBody) return;
      plain = body.expression.unParenthesized;
    }
    Element? element = _element(plain);
    if (element is! MethodElement && typed != null) {
      String? name = _memberName(plain);
      element = name == null ? null : typed.getMethod(name);
    }
    if (element is! MethodElement || element.isStatic) return;
    Element? owner = element.enclosingElement;
    if (owner is! ClassElement) return;
    calls.add(RouteCall(method, path, owner, element.displayName));
  }

  void _addResource(String? path, Expression controller) {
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
        calls.add(
          RouteCall(
            route[0],
            path == null ? null : '$path${route[1]}',
            element,
            method.displayName,
          ),
        );
      }
    }
  }

  bool _isGroup(MethodInvocation node) {
    return _isRoute(node.target) &&
        node.methodName.name == 'group' &&
        node.argumentList.arguments.isNotEmpty;
  }

  /// true for `Route` and `dox.Route`: the `Route` class of dox_core
  bool _isRoute(Expression? target) {
    Element? element = target is SimpleIdentifier
        ? target.element
        : target is PrefixedIdentifier
        ? target.identifier.element
        : null;
    return element is ClassElement &&
        element.name == 'Route' &&
        element.library.uri.toString().startsWith('package:dox_core/');
  }

  Element? _element(Expression node) {
    if (node is SimpleIdentifier) return node.element;
    if (node is PrefixedIdentifier) return node.identifier.element;
    if (node is PropertyAccess) return node.propertyName.element;
    return null;
  }

  String? _memberName(Expression node) {
    if (node is PrefixedIdentifier) return node.identifier.name;
    if (node is PropertyAccess) return node.propertyName.name;
    return null;
  }

  /// The text of a plain string, of a constant, or of a string with only
  /// constants in it. Null for each other expression.
  String? _path(Expression node) {
    Expression plain = node.unParenthesized;
    if (plain is StringInterpolation) return _interpolation(plain);
    if (plain is StringLiteral) return plain.stringValue;
    Element? element = _element(plain);
    if (element is PropertyAccessorElement) element = element.variable;
    if (element is! VariableElement || !element.isConst) return null;
    return element.computeConstantValue()?.toStringValue();
  }

  String? _interpolation(StringInterpolation node) {
    StringBuffer text = StringBuffer();
    for (InterpolationElement part in node.elements) {
      String? value = part is InterpolationExpression
          ? _path(part.expression)
          : (part as InterpolationString).value;
      if (value == null) return null;
      text.write(value);
    }
    return text.toString();
  }
}

/// Finds the group callbacks of a file before the routes are read, so a
/// method above its `Route.group` call is also read with the prefix.
class _GroupCallbackFinder extends RecursiveAstVisitor<void> {
  _GroupCallbackFinder(this.scanner);

  final RouteScanner scanner;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (scanner._isGroup(node)) {
      Element? callback = scanner._groupCallback(node);
      if (callback != null) scanner._groupCallbacks.add(callback);
    }
    super.visitMethodInvocation(node);
  }
}
