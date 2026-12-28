import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart';
import 'package:dox_core/openapi/binary_response_doc.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_openapi/dox_openapi.dart';

/// Turns one live route into a [RouteDoc].
///
/// It joins what the route knows at runtime (method, path, middleware)
/// with what `dox_builder` found in the code ([OpenApiRegistry]).
class OpenApiRouteReader {
  /// [routes] are all routes of the app. [namesReadable] is for tests: false reads the routes as if the
  /// compiler does not give the names of functions.
  OpenApiRouteReader(
    this.config, {
    this.routes = const <RouteData>[],
    bool? namesReadable,
  }) : _namesReadable = namesReadable ?? _probeNames(),
       _adapter = DoxRouteAdapter(
         securityByMiddleware: config.securityByMiddleware,
       );

  final OpenApiConfig config;

  final Iterable<RouteData> routes;

  /// The routes with one HTTP method and one path, for example on two
  /// domains. The path does not tell which method such a route calls.
  late final Set<String> _samePath = _findSamePath();

  Set<String> _findSamePath() {
    Set<String> seen = <String>{};
    return <String>{
      for (RouteData route in routes)
        if (!seen.add(_key(route))) _key(route),
    };
  }

  static String _key(RouteData route) {
    return '${route.method} '
        '${PathConverter.path(route.path, colonParams: false)}';
  }

  final DoxRouteAdapter _adapter;

  /// name of the schema for the 422 answer
  static const String validationError = 'ValidationError';

  /// name of the default login scheme
  static const String bearerAuth = 'bearerAuth';

  static final RegExp _functionName = RegExp(r"from Function '([^']+)'");

  /// True when [Function.toString] gives the method name.
  ///
  /// The Dart language does not promise that text. Another compiler or an
  /// obfuscated build can print something else. So the reader looks at the
  /// text of a method that it knows. If the name is not there, the routes
  /// find their docs by HTTP method and path.
  final bool _namesReadable;

  static bool _probeNames() {
    Function known = const _NameProbe().doxNameProbe;
    return _nameOf(known) == 'doxNameProbe';
  }

  static String? _nameOf(Object handler) {
    return _functionName.firstMatch(handler.toString())?.group(1);
  }

  static const Set<String> _bodyMethods = <String>{'post', 'put', 'patch'};

  /// true when a route needs the [validationError] schema
  bool usesValidationError = false;

  /// login schemes the routes use, from `@Security` and the
  /// `...AuthMiddleware` name rule
  final Map<String, SecurityScheme> usedSchemes = <String, SecurityScheme>{};

  /// [bearerAuth] of the name rule. It says nothing about the token
  /// format, because the middleware may not use JWT.
  static const SecurityScheme _plainBearer = SecurityScheme.raw(
    <String, dynamic>{'type': 'http', 'scheme': 'bearer'},
  );

  /// Error answers of known middleware, by class name. `Can` and
  /// `GuestMiddleware` are in dox_auth, so only the name can be checked.
  static const Map<String, List<int>> _statusByMiddleware = <String, List<int>>{
    'Can': <int>[401, 403],
    'GuestMiddleware': <int>[403],
    'ValidateSignature': <int>[403],
  };

  /// the `{code, message}` body of an error answer
  static const Map<String, dynamic> _errorSchema = <String, dynamic>{
    'type': 'object',
    'properties': <String, dynamic>{
      'code': <String, dynamic>{'type': 'string'},
      'message': <String, dynamic>{'type': 'string'},
    },
  };

  static const Map<int, ResponseDoc> _errorDocs = <int, ResponseDoc>{
    401: ResponseDoc(description: 'Not logged in', schema: _errorSchema),
    403: ResponseDoc(description: 'Not allowed', schema: _errorSchema),
  };

  static const String _validationErrorRef =
      '${OpenApiConstants.schemaRefPrefix}$validationError';

  static const ResponseDoc _validationFailed = ResponseDoc(
    description: 'Validation failed',
    schema: <String, dynamic>{r'$ref': _validationErrorRef},
  );

  final Set<String> _operationIds = <String>{};

  /// docs for [route], or null when it has `@ApiIgnore()`
  RouteDoc? read(RouteData route) {
    Object? handler = _handler(route);
    OpenApiOperation? op = handler == null ? null : _find(route, handler);
    if (op != null && op.ignore) return null;
    String method = PathConverter.method(route.method);
    // a `:` in a Dox route path is a literal char, not a param
    String path = PathConverter.path(route.path, colonParams: false);
    List<String> middleware = _adapter.middlewareNames(
      route.controllers,
      preMiddleware: route.preMiddleware,
    );
    List<Map<String, List<String>>>? security = _security(middleware);
    Object? request = _request(route, op);
    bool inQuery = _inQuery(method, op, request);
    Object? schema = _schema(request);
    if (inQuery) {
      request = schema is Map && schema['properties'] is Map ? schema : null;
    }
    return RouteDoc(
      method: method,
      // the raw path: RouteDoc converts it itself, and needs the `?` of an
      // optional param like `{name?}` to also add the path without it
      path: route.path,
      colonParams: false,
      summary: op?.summary ?? '${method.toUpperCase()} $path',
      description: op?.description,
      operationId: _operationId(op, method, path),
      tags: op?.tags ?? const <String>[],
      deprecated: op?.deprecated ?? false,
      params: _params(route, op),
      query: inQuery ? request : null,
      body: inQuery ? null : request,
      bodyMediaType: !inQuery && schema is Map<String, dynamic>
          ? RouteDoc.mediaTypeFor(schema)
          : null,
      responses: _responses(op, request != null, security != null, middleware),
      // only paths that still have a param can miss a record, so the short
      // path of `/greet/{name?}` gets no 404
      paramResponses: path.contains('{')
          ? const <int, ResponseDoc>{404: ResponseDoc(description: 'Not found')}
          : const <int, ResponseDoc>{},
      security: security,
    );
  }

  /// the controller of the route: the last function, or the controller
  /// method of a typed route
  Object? _handler(RouteData route) {
    return route.action;
  }

  OpenApiOperation? _find(RouteData route, Object handler) {
    if (config.registry.operations.isEmpty) return null;
    String? name = _namesReadable ? _nameOf(handler) : null;
    // the names are readable and this one has none: a closure
    if (_namesReadable && name == null) return null;
    if (name == null && _samePath.contains(_key(route))) return null;
    List<String> types;
    try {
      types = ControllerTypes.parameters(handler as Function, route.path);
    } catch (_) {
      types = const <String>[];
    }
    return config.registry.find(
      route.method,
      route.path,
      name,
      types,
      controller: _controller(route, handler),
    );
  }

  /// The class name of the controller, when the route tells it:
  /// `Route.get<C>(...)` or `(C c) => c.index`. Null for a plain method
  /// like `users.index`, because a Dart function does not know its class.
  String? _controller(RouteData route, Object handler) {
    Object? list = route.controllers;
    Object? last = list is List<dynamic> && list.isNotEmpty ? list.last : null;
    if (last is ControllerAction) return last.controller.toString();
    if (last is! Function || identical(last, handler)) return null;
    try {
      List<String> types = ControllerTypes.parameters(last, route.path);
      return types.length == 1 ? types.first : null;
    } catch (_) {
      return null;
    }
  }

  String _operationId(OpenApiOperation? op, String method, String path) {
    String id = op?.id ?? PathConverter.operationId(method, path);
    if (!_operationIds.add(id)) {
      /// `Route.resource` sends PUT and PATCH to the same method
      id = '${id}_$method';
      _operationIds.add(id);
    }
    return id;
  }

  /// path param schemas by name. `dox_builder` gives one schema for each
  /// path argument of the controller, with the type of a class argument.
  /// The arguments find their params like in [ControllerPlan.of]. A file of
  /// an older builder has no types, so its schemas match by position.
  Map<String, Object> _params(RouteData route, OpenApiOperation? op) {
    if (op == null || op.params.isEmpty) return const <String, Object>{};
    List<String> names = route.paramNames;
    Map<String, RouteBinding> bindings = Route().bindings;
    List<String> types = <String>[
      for (Map<String, dynamic> param in op.params)
        param[_argType] as String? ?? '',
    ];
    Set<String> models = <String>{
      for (Map<String, dynamic> param in op.params)
        if (param[_argModel] == true) param[_argType] as String,
    };
    Map<int, String> byName = ControllerPlan.paramsByName(
      types,
      names,
      bound: <String, String>{
        for (MapEntry<String, RouteBinding> binding in bindings.entries)
          binding.key: binding.value.type,
      },
      isModel: (int i, String type) => models.contains(type),
    );
    Iterator<String> rest = <String>[
      for (String name in names)
        if (!byName.containsValue(name)) name,
    ].iterator;
    Map<String, Object> params = <String, Object>{};
    for (int i = 0; i < op.params.length; i++) {
      String type = types[i];
      String? name = byName[i];
      if (name == null) {
        // the server gives a param to a class only with `Route.bind` or a
        // model. It injects every other class. The container is not asked:
        // `dox describe` runs no provider, so it can miss a class
        if (type.isNotEmpty && !models.contains(type)) continue;
        if (!rest.moveNext()) continue;
        name = rest.current;
      }
      // `Route.bind` gets the text of the URL, whatever the class is
      params[name] = type.isNotEmpty && bindings.containsKey(name)
          ? <String, dynamic>{'type': 'string'}
          : <String, dynamic>{
              for (MapEntry<String, dynamic> entry in op.params[i].entries)
                if (entry.key != _argType && entry.key != _argModel)
                  entry.key: entry.value,
            };
    }
    return params;
  }

  /// keys of a path param schema that `dox_builder` adds
  static const String _argType = 'x-dox-arg';
  static const String _argModel = 'x-dox-model';

  /// request schema: the route `body:`, else the generated schema
  /// (a `@Dto` class)
  Object? _request(RouteData route, OpenApiOperation? op) {
    return route.body ?? op?.schema;
  }

  /// GET and DELETE send the fields in the query, POST, PUT and PATCH
  /// in the body. `@Body` and `@Query` choose by hand.
  bool _inQuery(String method, OpenApiOperation? op, Object? request) {
    if (request == null) return false;
    String? where = op?.requestIn;
    if (where != null) return where == 'query';
    return !_bodyMethods.contains(method);
  }

  /// the schema of [request]. a `$ref` to a `@Dto` is replaced by its
  /// schema: a query needs its properties, and a body needs to know
  /// if it has a file field.
  Object? _schema(Object? request) {
    Object? schema = request;
    if (schema is Map<String, dynamic>) {
      Object? ref = schema[r'$ref'];
      if (ref is String && ref.startsWith(OpenApiConstants.schemaRefPrefix)) {
        String name = ref.substring(OpenApiConstants.schemaRefPrefix.length);
        schema = config.registry.schemas[name];
      }
    } else if (schema != null) {
      schema = const SchemaResolver().resolve(schema);
    }
    return schema;
  }

  /// security of the route, from its middleware classes. First
  /// [OpenApiConfig.securityByMiddleware], then `@Security` on the class,
  /// then a class name that ends with `AuthMiddleware` gets [bearerAuth].
  List<Map<String, List<String>>>? _security(List<String> middleware) {
    List<Map<String, List<String>>> list = <Map<String, List<String>>>[];
    for (String name in middleware) {
      List<Map<String, List<String>>>? custom =
          config.securityByMiddleware[name];
      OpenApiSecurity? annotated = config.registry.security[name];
      if (custom != null) {
        list.addAll(custom);
      } else if (annotated != null) {
        usedSchemes[annotated.name] = SecurityScheme.raw(annotated.scheme);
        list.add(<String, List<String>>{annotated.name: <String>[]});
      } else if (name.endsWith('AuthMiddleware')) {
        usedSchemes[bearerAuth] = _plainBearer;
        list.add(<String, List<String>>{bearerAuth: <String>[]});
      }
    }
    return list.isEmpty ? null : list;
  }

  /// responses from the code, plus the common error answers
  Map<int, ResponseDoc> _responses(
    OpenApiOperation? op,
    bool validates,
    bool secured,
    List<String> middleware,
  ) {
    Map<int, ResponseDoc> responses = <int, ResponseDoc>{
      for (MapEntry<int, ResponseDoc> entry
          in op?.responses.entries ?? const <MapEntry<int, ResponseDoc>>[])
        entry.key: BinaryResponseDoc.of(entry.value),
    };
    if (responses.isEmpty) {
      responses[200] = const ResponseDoc(
        description: OpenApiConstants.defaultResponseDescription,
      );
    }
    if (secured) _add(responses, 401, _errorDocs[401]!);
    for (String name in middleware) {
      for (int status in _statusByMiddleware[name] ?? const <int>[]) {
        _add(responses, status, _errorDocs[status]!);
      }
    }
    if (validates) {
      usesValidationError = true;
      _add(responses, 422, _validationFailed);
    }
    // the 422 can also come from the registry (`req.validateSchema`)
    Object? invalid = responses[422]?.schema;
    if (invalid is Map && invalid[r'$ref'] == _validationErrorRef) {
      usesValidationError = true;
    }
    _add(responses, 500, const ResponseDoc(description: 'Server error'));
    return responses;
  }

  /// adds [doc] when the code did not give one for [status]
  void _add(Map<int, ResponseDoc> responses, int status, ResponseDoc doc) {
    if (!responses.containsKey(status)) responses[status] = doc;
  }
}

/// A class with one method, whose name [OpenApiRouteReader] knows.
class _NameProbe {
  const _NameProbe();

  void doxNameProbe() {}
}
