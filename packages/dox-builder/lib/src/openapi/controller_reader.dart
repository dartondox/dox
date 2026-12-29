import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../schema/json_schema_reader.dart';
import '../schema/json_shape.dart';
import 'annotation_reader.dart';
import 'answer_reader.dart';
import 'ast_finders.dart';
import 'request_reader.dart';

/// One response of an operation.
class ResponseData {
  const ResponseData(this.description, this.schema);

  final String description;
  final Map<String, dynamic>? schema;
}

/// The docs of one controller method, ready to be written as code.
class OperationData {
  OperationData(this.controller, this.method);

  final String controller;
  final String method;
  List<String> argumentTypes = <String>[];
  String? summary;
  String? description;
  List<String> tags = <String>[];
  bool deprecated = false;

  /// `@ApiIgnore()`: only the names are written, so the route is left out
  bool ignore = false;
  List<Map<String, dynamic>> params = <Map<String, dynamic>>[];
  RequestData? request;
  Map<int, ResponseData> responses = <int, ResponseData>{};

  String get id => '$controller.$method';
}

/// Reads the docs of each public method of a controller class:
/// the doc comment, the arguments, the request and the return type.
/// Annotations like `@Summary` and `@Response` change the result.
class ControllerReader {
  ControllerReader(
    this.types, {
    this.annotations = const AnnotationReader(),
    RequestReader? requests,
  }) : requests = requests ?? RequestReader(types);

  final JsonSchemaReader types;
  final AnnotationReader annotations;
  final RequestReader requests;
  late final AnswerReader answers = AnswerReader(types);

  static const String _ok = 'Successful response';

  static const Set<String> _errorCalls = <String>{
    'authorize',
    'validate',
    'validateSchema',
  };

  /// The `{code, message}` body of a 401 and 403 answer. dox_core
  /// writes the same for an auth middleware.
  static const Map<String, dynamic> _errorSchema = <String, dynamic>{
    'type': 'object',
    'properties': <String, dynamic>{
      'code': <String, dynamic>{'type': 'string'},
      'message': <String, dynamic>{'type': 'string'},
    },
  };

  /// The 422 body. dox_core adds this schema to the docs
  /// (`OpenApiRouteReader.validationError`). The builder can not
  /// import dox_core, so the name is repeated here.
  static const String _validationErrorRef =
      '#/components/schemas/ValidationError';

  /// The docs of all public methods of [controller]. With
  /// `@ApiIgnore()` on the class or method, the method is marked
  /// `ignore`, so its routes are left out.
  Future<List<OperationData>> read(ClassElement controller) async {
    List<OperationData> list = <OperationData>[];
    bool ignoreAll = annotations.has(controller, 'ApiIgnore');
    for (MethodElement method in controller.methods) {
      if (_skip(method)) continue;
      if (ignoreAll || annotations.has(method, 'ApiIgnore')) {
        list.add(
          OperationData(controller.displayName, method.displayName)
            ..argumentTypes = _argumentTypes(method)
            ..ignore = true,
        );
      } else {
        list.add(await _operation(controller, method));
      }
    }
    return list;
  }

  bool _skip(MethodElement method) {
    return method.isStatic || method.isPrivate || method.isOperator;
  }

  Future<OperationData> _operation(
    ClassElement controller,
    MethodElement method,
  ) async {
    OperationData op = OperationData(
      controller.displayName,
      method.displayName,
    );
    AstNode? node = await types.ast.of(method);
    FunctionBody? body = node is MethodDeclaration ? node.body : null;
    op.argumentTypes = _argumentTypes(method);
    _texts(op, method);
    op.tags = _tags(controller, method);
    op.deprecated =
        method.metadata.hasDeprecated ||
        annotations.has(method, 'ApiDeprecated') ||
        annotations.has(controller, 'ApiDeprecated');
    op.params = await _params(method);
    op.request = await requests.read(method, body);
    op.responses = await _responses(method, body);
    if (_isBatch(method)) _oneAnswerEach(op, method);
    _errors(op, body);
    return op;
  }

  /// True for the controller of a `Route.batch()` route: it takes a list of
  /// a `@Dto` class.
  bool _isBatch(MethodElement method) {
    for (FormalParameterElement param in method.formalParameters) {
      if (requests.batchItem(param.type) != null) return true;
    }
    return false;
  }

  /// A batch controller gives a list, and each request gets one item of it.
  /// A `@Response` with a type already tells the answer of one request.
  void _oneAnswerEach(OperationData op, MethodElement method) {
    Set<int?> told = <int?>{
      for (DartObject annotation in annotations.all(method, 'Response'))
        if (annotation.getField('type')?.toTypeValue() != null)
          annotation.getField('status')?.toIntValue(),
    };
    for (int status in op.responses.keys.toList()) {
      if (status >= 300 || told.contains(status)) continue;
      ResponseData answer = op.responses[status]!;
      Map<String, dynamic>? schema = answer.schema;
      Object? items = schema?['items'];
      if (schema?['type'] != 'array' || items is! Map<String, dynamic>) {
        continue;
      }
      op.responses[status] = ResponseData(answer.description, items);
    }
  }

  List<String> _argumentTypes(MethodElement method) {
    return <String>[
      for (FormalParameterElement param in method.formalParameters)
        param.type.getDisplayString(),
    ];
  }

  /// summary: the first line of the doc comment, description: the rest.
  void _texts(OperationData op, MethodElement method) {
    String? doc = types.docText(method.documentationComment);
    if (doc != null) {
      int end = doc.indexOf('\n');
      op.summary = end < 0 ? doc : doc.substring(0, end).trim();
      String rest = end < 0 ? '' : doc.substring(end + 1).trim();
      op.description = rest.isEmpty ? null : rest;
    }
    op.summary = _text(method, 'Summary') ?? op.summary;
    op.description = _text(method, 'Description') ?? op.description;
  }

  String? _text(Element element, String annotation) {
    return annotations
        .first(element, annotation)
        ?.getField('text')
        ?.toStringValue();
  }

  List<String> _tags(ClassElement controller, MethodElement method) {
    List<String>? tags = _tagList(method) ?? _tagList(controller);
    if (tags != null) return tags;
    String? tag = annotations
        .first(controller, 'DoxController')
        ?.getField('tag')
        ?.toStringValue();
    if (tag != null) return <String>[tag];
    String name = controller.displayName;
    String short = name.endsWith('Controller')
        ? name.substring(0, name.length - 'Controller'.length)
        : name;
    return <String>[short.isEmpty ? name : short];
  }

  List<String>? _tagList(Element element) {
    List<DartObject>? names = annotations
        .first(element, 'Tags')
        ?.getField('names')
        ?.toListValue();
    if (names == null) return null;
    return <String>[for (DartObject name in names) ?name.toStringValue()];
  }

  /// schemas of the path params: the positional arguments that are not
  /// the request, not a `@Dto` and not a class of the container, in order.
  /// A class argument also has its type name in `x-dox-arg` (and
  /// `x-dox-model` for a `@DoxModel`): dox_core finds its param with it.
  Future<List<Map<String, dynamic>>> _params(MethodElement method) async {
    List<Map<String, dynamic>> params = <Map<String, dynamic>>[];
    List<FormalParameterElement> args = method.formalParameters;
    for (int i = 0; i < args.length; i++) {
      Element? element = args[i].type.element;
      String type = element?.displayName ?? '';
      if (!args[i].isPositional ||
          requests.isDto(args[i].type) ||
          requests.batchItem(args[i].type) != null ||
          type == 'DoxRequest' ||
          type == 'IDoxRequest' ||
          (element != null && _isInjected(element)) ||
          (i == 0 && args[i].type is DynamicType)) {
        continue;
      }
      params.add(await _param(args[i].type));
    }
    return params;
  }

  /// The classes that `dox_builder` puts in the container: `@Inject`,
  /// routers and providers. A class that the app registers by hand is not
  /// known here: it has a schema, and dox_core leaves it out because it is
  /// no model and has no `Route.bind`.
  bool _isInjected(Element element) {
    if (annotations.has(element, 'Inject')) return true;
    if (element is! InterfaceElement) return false;
    return element.allSupertypes.any(
      (InterfaceType type) =>
          (type.element.name == 'Router' ||
              type.element.name == 'DoxProvider') &&
          (type.element.library.uri.toString().startsWith('package:dox_')),
    );
  }

  /// A path param is text in the URL. A `@DoxModel` argument is the key
  /// of the model, and a class of `Route.bind` can be any text.
  Future<Map<String, dynamic>> _param(DartType type) async {
    Element? element = type.element;
    DartType? value = type;
    Map<String, dynamic> marks = <String, dynamic>{};
    if (element is InterfaceElement && !element.library.isDartCore) {
      marks['x-dox-arg'] = element.displayName;
      DartObject? model = annotations.first(element, 'DoxModel');
      if (model != null) {
        marks['x-dox-model'] = true;
        value = model.getField('primaryKeyType')?.toTypeValue();
      } else if (element is ClassElement) {
        value = null;
      }
    }
    Map<String, dynamic>? schema = value == null
        ? null
        : await types.of(value, nullable: false, toJson: false);
    return <String, dynamic>{
      ...schema ?? <String, dynamic>{'type': 'string'},
      ...marks,
    };
  }

  /// `@Response` annotations, else the return type, else what the code
  /// returns when the return type does not tell enough (`dynamic`,
  /// `DoxResponse`, `Map<String, dynamic>`). A `@Response` with such a
  /// type gets the schema that the code gives for its status.
  Future<Map<int, ResponseData>> _responses(
    MethodElement method,
    FunctionBody? body,
  ) async {
    Map<int, ResponseData> responses = <int, ResponseData>{};
    bool success = false;
    Map<int, Map<String, dynamic>?>? returned = await _returned(method, body);
    for (DartObject annotation in annotations.all(method, 'Response')) {
      int? status = annotation.getField('status')?.toIntValue();
      if (status == null) continue;
      DartType? type = annotation.getField('type')?.toTypeValue();
      String? text = annotation.getField('description')?.toStringValue();
      success = success || (status >= 200 && status < 300);
      Map<String, dynamic>? schema =
          type == null || !AnswerReader.hasBody(status)
          ? null
          : await types.of(type, nullable: false);
      if (type != null && (types.isVague(type) || JsonShape.isWeak(schema))) {
        schema = returned?[status] ?? schema;
      }
      responses[status] = ResponseData(
        text ?? (status < 300 ? _ok : 'Response'),
        schema,
      );
    }
    if (success) return responses;
    if (returned == null) {
      responses[200] = ResponseData(
        _ok,
        await answers.ofType(method.returnType),
      );
      return responses;
    }
    for (MapEntry<int, Map<String, dynamic>?> entry in returned.entries) {
      responses[entry.key] ??= ResponseData(
        entry.key < 300 ? _ok : 'Response',
        entry.value,
      );
    }
    return responses;
  }

  /// What the code returns, by status. The return type is used when it
  /// tells enough. Null when nothing is known.
  Future<Map<int, Map<String, dynamic>?>?> _returned(
    MethodElement method,
    FunctionBody? body,
  ) async {
    DartType type = method.returnType;
    Map<String, dynamic>? declared = await answers.ofType(type);
    if (!JsonShape.isWeak(declared) && !types.isVague(type)) {
      return <int, Map<String, dynamic>?>{200: declared};
    }
    Map<int, Map<String, dynamic>?>? read = await answers.read(body, type);
    if (read != null && read.containsKey(200)) read[200] ??= declared;
    return read;
  }

  /// Error answers of calls on the request in the method body:
  /// `req.authorize(...)` gives 401 and 403. `req.validateSchema(...)`,
  /// or `req.validate()` with no request class found, gives 422.
  /// The static `Gate.authorize(user, ...)` gives 403 only.
  /// A `@Response` for the same status wins.
  void _errors(OperationData op, FunctionBody? body) {
    for (MethodInvocation call in CallCollector.of(body, _errorCalls)) {
      if (_onGate(call)) op.responses.putIfAbsent(403, _notAllowed);
      if (!_onRequest(call)) continue;
      if (call.methodName.name == 'authorize') {
        op.responses.putIfAbsent(401, _notLoggedIn);
        op.responses.putIfAbsent(403, _notAllowed);
      } else if (op.request == null) {
        op.responses.putIfAbsent(422, _validationFailed);
      }
    }
  }

  /// true for `req.name(...)`. Other classes also have methods named
  /// `authorize` or `validate`, like a payment client.
  bool _onRequest(MethodInvocation call) {
    String? type = call.realTarget?.staticType?.element?.displayName;
    return type == 'DoxRequest' || type == 'IDoxRequest';
  }

  /// true for the static `Gate.authorize(...)` of dox_auth
  bool _onGate(MethodInvocation call) {
    Expression? target = call.realTarget;
    if (call.methodName.name != 'authorize' || target is! Identifier) {
      return false;
    }
    Element? element = target.element;
    return element is ClassElement &&
        element.displayName == 'Gate' &&
        '${element.library.uri}'.startsWith('package:dox_auth/');
  }

  ResponseData _notLoggedIn() {
    return const ResponseData('Not logged in', _errorSchema);
  }

  ResponseData _notAllowed() {
    return const ResponseData('Not allowed', _errorSchema);
  }

  ResponseData _validationFailed() {
    return const ResponseData('Validation failed', <String, dynamic>{
      r'$ref': _validationErrorRef,
    });
  }
}
