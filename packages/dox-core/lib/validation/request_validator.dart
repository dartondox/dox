import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/form_input.dart';
import 'package:dox_core/http/request/http_request_body.dart';

/// Finds a DTO schema by its type or class name.
///
/// It is made from `AppConfig(dtos: dtos)` (the list in `lib/generated/dtos.g.dart`).
/// Dox does not use `dart:mirrors`, so this list is how it knows the DTOs.
class DtoRegistry {
  DtoRegistry(List<DtoSchema<Object>> dtos) {
    for (DtoSchema<Object> dto in dtos) {
      _byType[dto.type] = dto;
      _byName[dto.name] = dto;
    }
  }

  final Map<Type, DtoSchema<Object>> _byType = <Type, DtoSchema<Object>>{};
  final Map<String, DtoSchema<Object>> _byName = <String, DtoSchema<Object>>{};

  /// The DTO of [type], or null.
  DtoSchema<Object>? ofType(Type type) {
    return _byType[type];
  }

  /// The DTO with the class [name], or null.
  DtoSchema<Object>? ofName(String name) {
    return _byName[name];
  }
}

/// Checks request input with a DTO or a fluent schema.
///
/// A failed check throws the dox-core [ValidationException] (HTTP 422)
/// with `{"path": "message"}`.
class RequestValidator {
  const RequestValidator({this.forms = const FormInput()});

  final FormInput forms;

  /// Check the input of [req] with [schema] and give the object.
  /// [source] wins over the `source` of the DTO.
  Future<Object> validateDto(
    DoxRequest req,
    DtoSchema<Object> schema, {
    Source? source,
  }) async {
    Source from = source ?? schema.source;
    if (from == Source.auto) {
      String method = req.method;
      from = method == 'GET' || method == 'HEAD' || method == 'DELETE'
          ? Source.query
          : Source.body;
    }
    Object? input;
    bool text = true;
    if (from == Source.query) {
      input = forms.query(req.uri);
    } else {
      RequestBody body = req.requestBody;
      Uint8List? bytes = unreadJson(body);
      if (bytes != null && schema is JsonObjectReader) {
        JsonBodyReader reader = JsonBodyReader(
          bytes,
          maxDepth: Dox().config.maxJsonDepth,
        );
        DtoState state = _UnreadState(
          body,
          resolver: Dox().messages,
          params: req.pathParams,
          locale: req.locale,
        );
        Object? dto;
        try {
          dto = reader.read(schema as JsonObjectReader, state);
        } catch (_) {
          // a rule or a constructor of the app threw
          if (reader.isDone) rethrow;
        }
        // else something is not right: the map path tells what
        if (reader.isDone) return _finish(schema, dto, state);
      }
      switch (body.kind) {
        case BodyKind.json:
          input = body.json;
          text = false;
        case BodyKind.none:
          input = <String, dynamic>{};
          text = false;
        case BodyKind.invalidJson:
          throw BadRequestException(message: 'The body is not valid JSON');
        case BodyKind.urlEncoded:
          input = forms.parse(forms.pairs(body.text ?? ''));
        case BodyKind.multipart:
          input = forms.parse(body.parts ?? const <MapEntry<String, Object>>[]);
        case BodyKind.other:
          throw UnsupportedMediaTypeException();
      }
    }
    DtoState state = DtoState(
      root: input,
      resolver: Dox().messages,
      params: req.pathParams,
      locale: req.locale,
      text: text,
    );
    ParseResult<Object> result = await schema.run(input, state);
    if (!result.success) {
      throw ValidationException(message: result.errors, issues: result.issues);
    }
    return result.value as Object;
  }

  /// The steps of `DtoSchema.run()` after `convert()`.
  Future<Object> _finish(
    DtoSchema<Object> schema,
    Object? dto,
    DtoState state,
  ) async {
    if (state.issues.isEmpty && schema.hasChecks) {
      await schema.crossCheck(dto!, state, const <Object>[]);
    }
    if (state.issues.isEmpty && schema.isAsync) {
      await schema.checkAsync(dto!, state, const <Object>[]);
    }
    if (state.issues.isEmpty) return dto!;
    ParseResult<Object> result = ParseResult<Object>.failure(state.issues);
    throw ValidationException(message: result.errors, issues: result.issues);
  }

  /// Check [data] with any schema and give its typed output.
  Future<O> validateSchema<O>(Schema<O> schema, Object? data) async {
    ParseResult<O> result = schema.isAsync
        ? await schema.safeParseAsync(data, messages: Dox().messages)
        : schema.safeParse(data, messages: Dox().messages);
    if (!result.success) {
      throw ValidationException(message: result.errors, issues: result.issues);
    }
    return result.value as O;
  }
}

/// The state of a DTO that is read from the bytes of [_body]. Only a rule
/// that reads other input ([root]) makes the map.
class _UnreadState extends DtoState {
  _UnreadState(this._body, {super.resolver, super.params, super.locale})
    : super(root: null, keepValues: false);

  final RequestBody _body;

  @override
  Object? get root => _body.json;
}
