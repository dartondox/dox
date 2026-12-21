import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// One `name['key'] = value` or `name.add(value)` of a local variable.
class LocalWrite {
  const LocalWrite(this.node, this.key, this.value);

  final AstNode node;

  /// the key expression, or null for a list item
  final Expression? key;
  final Expression value;
}

/// How one function uses a local variable: the values it gets, and the
/// keys and items that are written into it.
///
/// [known] is false when the code does something with the variable that
/// can change it in a way that is not read here, like giving the map to
/// another function. Then nothing may be said about its value.
class LocalUses extends RecursiveAstVisitor<void> {
  LocalUses._(this.variable);

  final Element variable;
  final List<Expression> values = <Expression>[];
  final List<LocalWrite> writes = <LocalWrite>[];
  bool known = true;

  /// true when the variable can be read before it gets a value
  bool startsNull = false;

  /// The uses of the variable that [name] reads.
  static LocalUses of(SimpleIdentifier name) {
    LocalUses uses = LocalUses._(name.element!);
    AstNode? body;
    for (AstNode? node = name; node != null; node = node.parent) {
      if (node is FunctionBody) body = node;
    }
    body?.accept(uses);
    if (uses.values.isEmpty) uses.known = false;
    return uses;
  }

  static const Set<String> _readGetters = <String>{
    'length',
    'isEmpty',
    'isNotEmpty',
    'keys',
  };

  static const Set<String> _readMethods = <String>{
    'containsKey',
    'contains',
    'toString',
    'toJson',
  };

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.declaredFragment?.element == variable) {
      Expression? value = node.initializer;
      if (value != null) {
        values.add(value);
      } else {
        startsNull = !node.isLate;
      }
    }
    super.visitVariableDeclaration(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.element == variable || _assigns(node)) _use(node);
  }

  /// `name = value`: the name itself has no element there
  bool _assigns(SimpleIdentifier node) {
    AstNode? parent = node.parent;
    return parent is AssignmentExpression &&
        parent.leftHandSide == node &&
        parent.writeElement == variable;
  }

  void _use(SimpleIdentifier name) {
    AstNode node = _outside(name);
    AstNode? parent = node.parent;
    if (parent is AssignmentExpression && parent.leftHandSide == node) {
      if (parent.operator.type == TokenType.EQ) {
        values.add(parent.rightHandSide);
      } else {
        known = false;
      }
    } else if (parent is IndexExpression && parent.target == node) {
      _index(parent);
    } else if (parent is MethodInvocation && parent.target == node) {
      _call(parent);
    } else if (parent is PropertyAccess || parent is PrefixedIdentifier) {
      String getter = parent is PropertyAccess
          ? parent.propertyName.name
          : (parent as PrefixedIdentifier).identifier.name;
      known = known && _readGetters.contains(getter);
    } else if (parent is ArgumentList) {
      known = known && _onlyReads(parent, node);
    } else if (parent is! ReturnStatement &&
        parent is! ExpressionFunctionBody &&
        parent is! AwaitExpression &&
        parent is! MapLiteralEntry &&
        parent is! ListLiteral &&
        parent is! SpreadElement &&
        parent is! IfElement &&
        parent is! ConditionalExpression &&
        parent is! BinaryExpression &&
        parent is! IsExpression &&
        parent is! InterpolationExpression) {
      known = false;
    }
  }

  /// [node] with the `(...)` and `!` around it
  AstNode _outside(AstNode node) {
    AstNode result = node;
    AstNode? parent = node.parent;
    while (parent is ParenthesizedExpression ||
        (parent is PostfixExpression &&
            parent.operator.type == TokenType.BANG)) {
      result = parent!;
      parent = result.parent;
    }
    return result;
  }

  /// `name['key'] = value` is a write. A read is fine only when the value
  /// that comes out can not be changed there.
  void _index(IndexExpression node) {
    AstNode value = _outside(node);
    AstNode? parent = value.parent;
    if (parent is AssignmentExpression && parent.leftHandSide == value) {
      if (parent.operator.type == TokenType.EQ) {
        writes.add(LocalWrite(parent, node.index, parent.rightHandSide));
      } else {
        known = false;
      }
      return;
    }
    known =
        known &&
        (_isPlain(node.staticType) ||
            (parent is AsExpression && _isPlain(parent.staticType)) ||
            parent is InterpolationExpression ||
            parent is BinaryExpression ||
            parent is IsExpression);
  }

  /// text, a number or a bool: it can not be changed
  bool _isPlain(DartType? type) {
    return type != null &&
        (type.isDartCoreString ||
            type.isDartCoreInt ||
            type.isDartCoreDouble ||
            type.isDartCoreNum ||
            type.isDartCoreBool);
  }

  void _call(MethodInvocation node) {
    String name = node.methodName.name;
    List<Argument> args = node.argumentList.arguments;
    if (name == 'add' && args.length == 1) {
      writes.add(LocalWrite(node, null, args.first.argumentExpression));
    } else if (!_readMethods.contains(name)) {
      known = false;
    }
  }

  /// true when the function that gets the variable can not change it: the
  /// JSON functions of the SDK, `response(...)`, or a parameter of the
  /// type `Object`, which has no way to write a key.
  bool _onlyReads(ArgumentList list, AstNode node) {
    AstNode? call = list.parent;
    Element? target = switch (call) {
      MethodInvocation() => call.methodName.element,
      InstanceCreationExpression() => call.constructorName.element,
      _ => null,
    };
    String library = '${target?.library?.uri}';
    if (library == 'dart:convert') return true;
    if (library.startsWith('package:dox_core/') &&
        (target?.displayName == 'response' ||
            target?.enclosingElement?.displayName == 'DoxResponse')) {
      return true;
    }
    for (Argument argument in list.arguments) {
      if (argument != node) continue;
      return argument.correspondingParameter?.type.isDartCoreObject ?? false;
    }
    return false;
  }

  /// True when [write] always runs before [read]: it is a statement of a
  /// block around [read], above it, and the variable gets its value once.
  bool always(LocalWrite write, AstNode read) {
    if (values.length != 1 || startsNull) return false;
    AstNode? statement = write.node.parent;
    AstNode? block = statement?.parent;
    if (statement is! ExpressionStatement || block is! Block) return false;
    if (statement.end > read.offset) return false;
    for (AstNode? node = read; node != null; node = node.parent) {
      if (node == block) return true;
    }
    return false;
  }
}
