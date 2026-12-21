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

  /// true while the code is still being read
  bool _open = true;

  /// the function body that declares the variable
  FunctionBody? _home;

  /// each variable is read once: variables can hold each other
  static final Expando<LocalUses> _read = Expando<LocalUses>();

  /// The uses of the variable that [name] reads.
  static LocalUses of(SimpleIdentifier name) {
    return _of(name.element!, name);
  }

  /// The uses of [variable] in the function around [node].
  static LocalUses _of(Element variable, AstNode node) {
    LocalUses? known = _read[variable];
    if (known != null) return known;
    LocalUses uses = _read[variable] = LocalUses._(variable);
    AstNode? body;
    for (AstNode? part = node; part != null; part = part.parent) {
      if (part is FunctionBody) body = part;
    }
    body?.accept(uses);
    if (uses.values.isEmpty) uses.known = false;
    uses._open = false;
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
      _home = node.thisOrAncestorOfType<FunctionBody>();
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
    } else {
      known = known && _isSafe(node);
    }
  }

  /// true when no code can change the variable through [start], which is
  /// the variable or a value of it. It follows the value up to where it
  /// ends: a `return`, a `response(...)`, or another variable that is
  /// only read.
  bool _isSafe(AstNode start) {
    AstNode node = start;
    // false when it is inside a new map or list
    bool same = true;
    while (true) {
      AstNode? parent = node.parent;
      switch (parent) {
        case ParenthesizedExpression() ||
            AsExpression() ||
            AwaitExpression() ||
            ConditionalExpression() ||
            NamedArgument():
          node = parent!;
        case PostfixExpression() when parent.operator.type == TokenType.BANG:
          node = parent;
        case BinaryExpression():
          TokenType operator = parent.operator.type;
          // `==` and the like give a new value
          if (operator != TokenType.QUESTION_QUESTION &&
              operator != TokenType.PLUS) {
            return true;
          }
          node = parent;
        case MapLiteralEntry() ||
            SetOrMapLiteral() ||
            ListLiteral() ||
            SpreadElement() ||
            IfElement() ||
            ForElement() ||
            NullAwareElement():
          same = false;
          node = parent!;
        case IsExpression() ||
            InterpolationExpression() ||
            ExpressionStatement():
          return true;
        case ReturnStatement() || ExpressionFunctionBody():
          FunctionBody? body = node.thisOrAncestorOfType<FunctionBody>();
          if (body == _home) return true;
          // a closure: its values go to the list of `map()`
          AstNode? list = body?.parent?.parent;
          AstNode? call = list?.parent;
          if (list is! ArgumentList ||
              call is! MethodInvocation ||
              call.methodName.name != 'map' ||
              call.methodName.element?.library?.isInSdk != true) {
            return false;
          }
          same = false;
          node = call;
        case MethodInvocation()
            when parent.target == node &&
                (parent.methodName.name == 'toList' ||
                    parent.methodName.name == 'toSet'):
          same = false;
          node = parent;
        case ArgumentList():
          if (_isSent(parent)) return true;
          AstNode? call = parent.parent;
          if (call is! Expression || !_takesObject(parent, node)) return false;
          // what the call gives can hold the value
          if (call.staticType is VoidType || _isPlain(call.staticType)) {
            return true;
          }
          same = false;
          node = call;
        case VariableDeclaration():
          return _keeps(parent.declaredFragment?.element, parent, same);
        case AssignmentExpression()
            when parent.rightHandSide == node &&
                parent.operator.type == TokenType.EQ &&
                parent.leftHandSide is SimpleIdentifier:
          return _keeps(parent.writeElement, parent, same);
        default:
          return false;
      }
    }
  }

  /// true when the variable [other] gets the value and does not change it.
  /// When it is the [same] map or list, nothing may be written into it.
  bool _keeps(Element? other, AstNode node, bool same) {
    if (other is! LocalVariableElement) return false;
    LocalUses uses = _of(other, node);
    return !uses._open && uses.known && (!same || uses.writes.isEmpty);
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
            _isSafe(value));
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

  /// true when the function with the arguments [list] only makes JSON or
  /// an answer: the JSON functions of the SDK, and `response(...)`
  bool _isSent(ArgumentList list) {
    AstNode? call = list.parent;
    Element? target = switch (call) {
      MethodInvocation() => call.methodName.element,
      InstanceCreationExpression() => call.constructorName.element,
      _ => null,
    };
    String library = '${target?.library?.uri}';
    return library == 'dart:convert' ||
        (library.startsWith('package:dox_core/') &&
            (target?.displayName == 'response' ||
                target?.enclosingElement?.displayName == 'DoxResponse'));
  }

  /// true when the parameter for [node] has the type `Object`, which has
  /// no way to write a key
  bool _takesObject(ArgumentList list, AstNode node) {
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
