import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../schema/json_schema_reader.dart';
import '../schema/json_shape.dart';
import '../schema/local_reader.dart';
import '../schema/value_reader.dart';
import 'ast_finders.dart';

/// One answer that a controller method can give.
class Answer {
  const Answer(this.status, this.schema);

  final int status;

  /// null when the body is not known or empty
  final Map<String, dynamic>? schema;
}

/// Reads the `return` values of a controller method, with the status of
/// `response(post).statusCode(201)`.
class AnswerReader {
  AnswerReader(this.types);

  final JsonSchemaReader types;

  ValueReader get _values => types.values;

  static const Map<String, dynamic> _binary = <String, dynamic>{
    'type': 'string',
    'format': 'binary',
  };

  /// methods of `DoxResponse` that keep the body and the status
  static const Set<String> _keeps = <String>{
    'header',
    'withHeaders',
    'cookie',
    'cache',
    'contentType',
  };

  /// The schema of each status that [body] answers with, or null when the
  /// status of one answer is not known. A status has no schema when one
  /// of its bodies is not known. [type] is the return type.
  Future<Map<int, Map<String, dynamic>?>?> read(
    FunctionBody? body,
    DartType type,
  ) async {
    List<Answer>? answers = await _returned(body, type);
    if (answers == null || answers.isEmpty) return null;
    Map<int, List<Map<String, dynamic>>> found =
        <int, List<Map<String, dynamic>>>{};
    Set<int> unknown = <int>{};
    for (Answer answer in answers) {
      Map<String, dynamic>? schema = answer.schema;
      List<Map<String, dynamic>> list = found[answer.status] ??=
          <Map<String, dynamic>>[];
      if (schema == null) {
        unknown.add(answer.status);
      } else {
        list.add(schema);
      }
    }
    Map<int, Map<String, dynamic>?> result = <int, Map<String, dynamic>?>{};
    for (int status in found.keys) {
      Map<String, dynamic> schema = JsonShape.union(found[status]!);
      if (_values.isNeverNull(type)) schema = JsonShape.withoutNull(schema);
      bool known =
          !unknown.contains(status) &&
          hasBody(status) &&
          !JsonShape.isNull(schema) &&
          !JsonShape.isBig(schema);
      result[status] = known ? schema : null;
    }
    return result;
  }

  /// false for a status that never has a body, whatever the code gives
  static bool hasBody(int status) {
    return status != 204 && status != 304;
  }

  /// The answer when the controller returns a value of [type], or null
  /// when the type does not tell.
  Future<Map<String, dynamic>?> ofType(DartType type) async {
    return isBinary(type) ? _binary : await types.of(type);
  }

  Future<List<Answer>?> _returned(FunctionBody? body, DartType? type) async {
    if (body == null || body.isGenerator) return null;
    List<Answer> answers = <Answer>[];
    for (Expression value in ReturnCollector.of(body)) {
      List<Answer>? found = await _of(value);
      if (found == null) return null;
      answers.addAll(found);
    }
    if (answers.isNotEmpty && _values.mayEnd(body, type)) {
      answers.add(const Answer(200, JsonShape.nullType));
    }
    return answers;
  }

  /// the answers of the value [node], or null when the status is not known
  Future<List<Answer>?> _of(Expression node) async {
    Expression value = node.unParenthesized;
    if (value is AwaitExpression) return _of(value.expression);
    if (value is ThrowExpression) return <Answer>[];
    if (value is ConditionalExpression) {
      return _all(<Expression>[value.thenExpression, value.elseExpression]);
    }
    if (value is SwitchExpression) {
      return _all(<Expression>[
        for (SwitchExpressionCase item in value.cases) item.expression,
      ]);
    }
    DartType? type = value.staticType;
    if (type == null) return null;
    type = types.valueType(type);
    if (_values.isError(type)) return <Answer>[];
    if (_isResponse(type)) return _response(value);
    if (isBinary(type)) return const <Answer>[Answer(200, _binary)];
    Map<String, dynamic>? schema = await _values.of(value);
    if (schema == null && (type is DynamicType || type.isDartCoreObject)) {
      // it can be a `DoxResponse` with any status
      return _followed(value);
    }
    return <Answer>[Answer(200, schema)];
  }

  Future<List<Answer>?> _all(List<Expression> nodes) async {
    List<Answer> answers = <Answer>[];
    for (Expression node in nodes) {
      List<Answer>? found = await _of(node);
      if (found == null) return null;
      answers.addAll(found);
    }
    return answers;
  }

  /// the answers of the method that [node] calls
  Future<List<Answer>?> _followed(Expression node) async {
    FunctionBody? body = await _values.enter(node);
    if (body == null) return null;
    try {
      return await _returned(body, node.staticType);
    } finally {
      _values.leave();
    }
  }

  /// `response(...)`, `DoxResponse(...)` and the calls after it
  Future<List<Answer>?> _response(Expression node) async {
    if (node is InstanceCreationExpression) return _made(node.argumentList);
    if (node is SimpleIdentifier && node.element is LocalVariableElement) {
      LocalUses uses = LocalUses.of(node);
      return uses.known && uses.writes.isEmpty && !uses.startsNull
          ? _all(uses.values)
          : null;
    }
    if (node is! MethodInvocation) return null;
    String name = node.methodName.name;
    List<Argument> args = node.argumentList.arguments;
    Element? element = node.methodName.element;
    bool dox = '${element?.library?.uri}'.startsWith('package:dox_core/');
    if (!dox) return _followed(node);
    Expression? target = node.realTarget;
    if (target == null) {
      if (name == 'response') return _made(node.argumentList);
      if (name == 'back') return const <Answer>[Answer(302, null)];
      if (name != 'redirect') return null;
      for (Argument argument in args) {
        if (argument is! NamedArgument) continue;
        int? status = _status(argument.argumentExpression);
        return status == null ? null : <Answer>[Answer(status, null)];
      }
      return const <Answer>[Answer(302, null)];
    }
    List<Answer>? before = await _of(target);
    if (before == null || _keeps.contains(name)) return before;
    if (args.length != 1) return null;
    Expression argument = args.first.argumentExpression;
    if (name == 'statusCode') {
      int? status = _status(argument);
      if (status == null) return null;
      return <Answer>[
        for (Answer answer in before) Answer(status, answer.schema),
      ];
    }
    if (name != 'content' && name != 'stream') return null;
    Map<String, dynamic>? schema = await _body(argument);
    return <Answer>[
      for (Answer answer in before) Answer(answer.status, schema),
    ];
  }

  Future<List<Answer>?> _made(ArgumentList list) async {
    if (list.arguments.isEmpty) return const <Answer>[Answer(200, null)];
    Expression content = list.arguments.first.argumentExpression;
    // the status of an exception comes from the exception
    if (_values.isError(content.staticType)) return null;
    return <Answer>[Answer(200, await _body(content))];
  }

  Future<Map<String, dynamic>?> _body(Expression content) async {
    DartType? type = content.staticType;
    if (type != null && isBinary(type)) return _binary;
    return _values.of(content);
  }

  int? _status(Expression node) {
    Expression value = node.unParenthesized;
    if (value is IntegerLiteral) return value.value;
    return _values.constant(value)?.toIntValue();
  }

  bool _isResponse(DartType type) {
    return type.element?.displayName == 'DoxResponse';
  }

  /// true for a file or a byte stream: Dox sends the bytes as they are.
  bool isBinary(DartType type) {
    DartType value = types.valueType(type);
    if (value is! InterfaceType) return false;
    String name = value.element.displayName;
    if (value.element.library.isInSdk) {
      return name == 'File' ||
          (name == 'Stream' && value.typeArguments.first.isDartCoreList);
    }
    return (name == 'StreamFile' || name == 'DownloadableFile') &&
        '${value.element.library.uri}'.startsWith('package:dox_core/');
  }
}
