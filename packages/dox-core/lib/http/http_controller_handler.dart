import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_error_handler.dart';
import 'package:dox_core/middleware/server_timing.dart';
import 'package:dox_core/middleware/webhook.dart' show WebhookReceiver;
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/utils/strict_mode.dart';

/// Run middleware and controllers. It stays sync while every step gives
/// a plain value, so a simple route needs no Future. At the first Future
/// it waits, then goes on with the next item.
FutureOr<dynamic> runMiddlewareAndController(DoxRequest doxReq) {
  /// strict mode off: one bool check, nothing more
  if (StrictMode.enabled) return _timed(doxReq);
  return _runAll(doxReq);
}

FutureOr<dynamic> _runAll(DoxRequest doxReq) {
  /// a route with a `next` middleware takes the slower async chain.
  /// other routes never pay for it.
  if (doxReq.route.usesNext) return _chain(doxReq, 0);
  return _runFrom(doxReq, 0, null);
}

/// [_runAll], and warn when its sync part (until the first `await`)
/// blocked the isolate too long. see `AppConfig.strict`.
FutureOr<dynamic> _timed(DoxRequest doxReq) {
  Stopwatch watch = Stopwatch()..start();
  try {
    return _runAll(doxReq);
  } finally {
    StrictMode.checkHandler(doxReq.route, watch.elapsed);
  }
}

FutureOr<dynamic> _runFrom(DoxRequest doxReq, int start, dynamic result) {
  RouteData route = doxReq.route;
  List<dynamic> controllers = route.controllers;
  int last = controllers.length - 1;

  for (int i = start; i <= last; i++) {
    dynamic fn = controllers[i];
    if (fn is Function || fn is ControllerAction) {
      /// the last function is the controller
      if (i == last) return route.handler!.call(doxReq);

      /// a function before it is a middleware, which gives the request
      /// (to go on) or a response
      result = fn(doxReq);
    } else if (fn is IDoxMiddleware) {
      /// DoxMiddleware class with handle function
      result = fn.handle(doxReq);
    } else {
      /// eg. a terminate-only middleware: nothing to run now
      continue;
    }

    if (result is Future<dynamic>) return _resume(result, i + 1, fn, route);

    /// a request from a middleware goes on to the next item,
    /// anything else is the response
    if (result is DoxRequest) {
      doxReq = result;
    } else {
      if (result == null) warnNullMiddleware(fn, route);
      return result;
    }
  }
  return null;
}

/// wait for a middleware Future, then go on from item [next]
Future<dynamic> _resume(
  Future<dynamic> pending,
  int next,
  Object middleware,
  RouteData route,
) async {
  dynamic result = await pending;
  if (result is DoxRequest) return await _runFrom(result, next, result);
  if (result == null) warnNullMiddleware(middleware, route);
  return result;
}

/// the middleware already warned about, so the log is not flooded
final Set<Object> _warnedNull = <Object>{};

/// `APP_ENV` is read on the first null, not on every one
bool? _warnNullOn;

bool _isDevelopment() {
  String env = Env.appEnv;
  return env == 'development' || env == 'local';
}

/// only for tests. Do not call it in app code. Read `APP_ENV` again on the next null
void resetNullMiddlewareWarning() {
  _warnNullOn = null;
}

/// in development (`APP_ENV` is `development` or `local`), write a warning
/// once per middleware that gives null. null ends the request with an
/// empty 200, and the controller never runs. Most of the time the
/// middleware forgot `return req`. Nothing else changes.
void warnNullMiddleware(Object middleware, RouteData route) {
  if (!(_warnNullOn ??= _isDevelopment())) return;
  if (!_warnedNull.add(middleware)) return;
  String name = middleware is Function
      ? 'A middleware function'
      : '${middleware.runtimeType}';
  // stderr, not Logger: the logger is off by default
  stderr.writeln(
    '[request] $name on ${route.method} ${route.path} returned null, '
    'so the request ended with an empty 200 and the controller did not '
    'run. Return the request (return req) to go on, or return a response.',
  );
}

/// Run the items from [start] for a route with a `next` middleware
/// ([IDoxNextMiddleware] or a [NextMiddlewareFunction]). Before-only
/// middleware run like in [_runFrom]. A next middleware gets a [Next]
/// that runs the items after it. The result is always a [DoxResponse],
/// so the middleware can change its status and headers. An error is
/// turned into its response here, so the middleware sees that too.
Future<DoxResponse> _chain(DoxRequest req, int start) async {
  try {
    RouteData route = req.route;
    List<dynamic> items = route.controllers;
    int last = items.length - 1;
    for (int i = start; i <= last; i++) {
      dynamic fn = items[i];
      int after = i + 1;
      dynamic result;
      if (fn is IDoxNextMiddleware) {
        DoxRequest current = req;
        result = await fn.handle(req, () => _chain(current, after));
        return asResponse(result);
      }
      if (i < last && fn is NextMiddlewareFunction) {
        DoxRequest current = req;
        result = await fn(req, () => _chain(current, after));
        return asResponse(result);
      }
      if (fn is Function || fn is ControllerAction) {
        if (i == last) {
          /// only times the controller when `ServerTiming` is on
          if (!serverTimingOn()) {
            return asResponse(await route.handler!.call(req));
          }
          return asResponse(await timeHandler(() => route.handler!.call(req)));
        }
        result = fn(req);
      } else if (fn is IDoxMiddleware) {
        result = fn.handle(req);
      } else {
        continue;
      }
      if (result is Future<dynamic>) result = await result;
      if (result is! DoxRequest) {
        if (result == null) warnNullMiddleware(fn as Object, route);
        return asResponse(result);
      }
      req = result;
    }
    return asResponse(null);
  } catch (error, stackTrace) {
    DoxResponse res = asResponse(
      renderError(req.httpRequest, error, stackTrace),
    );
    markErrorAnswer(res);
    return res;
  }
}

/// the answers that [_chain] made from an error
final Expando<bool> _errorAnswers = Expando<bool>();

/// True when a [Next] gave [res] because the rest of the route threw. An
/// app can render an error with any status, so the status does not tell.
bool isErrorAnswer(DoxResponse res) => _errorAnswers[res] ?? false;

/// Make [isErrorAnswer] true for [res], eg. for a copy of an error answer.
void markErrorAnswer(DoxResponse res) => _errorAnswers[res] = true;

/// [value] as a [DoxResponse]. An http exception becomes its JSON body
/// with its status, so a middleware can still change the status.
DoxResponse asResponse(dynamic value) {
  if (value is DoxResponse) return value;
  if (value is IHttpException) {
    DoxResponse res = DoxResponse(value.toResponse()).statusCode(value.code);

    /// keep the headers of `abort(503, msg, {'retry-after': '60'})`
    if (value is HttpStatusException) value.headers.forEach(res.header);
    return res;
  }
  return DoxResponse(value);
}

/// What Dox gives to one parameter of a controller.
enum ArgKind { request, dto, path, bound, inject, batch }

/// The type of a path param parameter.
enum PathType { string, integer, decimal, number, boolean }

/// One parameter of a controller.
class ControllerArg {
  const ControllerArg(
    this.kind, {
    this.dto,
    this.pathType = PathType.string,
    this.nullable = false,
    this.param = '',
    this.value,
    this.type,
  });

  final ArgKind kind;

  /// the DTO, for [ArgKind.dto]
  final DtoSchema<Object>? dto;

  /// the type of a path param
  final PathType pathType;

  /// `int?`: the param may be missing (`{id?}`)
  final bool nullable;

  /// the name of the path param, also for [ArgKind.bound]
  final String param;

  /// [ArgKind.inject]: the instance from the container, made at start.
  /// null for a `singleton: false` class: then [type] is made each time.
  final Object? value;

  /// [ArgKind.inject]: the container type
  final Type? type;
}

/// One route param that a binder turns into a value before the
/// controller runs.
class RouteParamBinder {
  const RouteParamBinder(this.param, this.resolve);

  final String param;
  final RouteBinder<Object> resolve;
}

/// How to call one controller: what goes in each parameter.
///
/// It is made once per route, at start. Dox reads the parameter types
/// from the function type (no `dart:mirrors`), and finds DTOs in
/// `AppConfig(dtos: dtos)`. Each request only fills the list and calls
/// the function.
class ControllerPlan {
  ControllerPlan(
    this.fn,
    this.args, [
    this.binders = const <RouteParamBinder>[],
  ]);

  final Function fn;
  final List<ControllerArg> args;

  /// route params with a binder (`Route.bind`, or a `@DoxModel` from the
  /// container). resolved before [fn] runs.
  final List<RouteParamBinder> binders;

  /// the names of the params in [binders]
  List<String> get bindings {
    return <String>[for (RouteParamBinder b in binders) b.param];
  }

  static const Map<String, PathType> _pathTypes = <String, PathType>{
    'String': PathType.string,
    'int': PathType.integer,
    'double': PathType.decimal,
    'num': PathType.number,
    'bool': PathType.boolean,
  };

  /// The arguments that take a path param by their type, as argument
  /// index => param name. The other path arguments take the other params
  /// in order. The route docs use this too, so they agree with the server.
  ///
  /// [types] are the type names of the arguments, [bound] is param name =>
  /// type of `Route.bind`, and [isModel] is true for a `@DoxModel`.
  static Map<int, String> paramsByName(
    List<String> types,
    List<String> paramNames, {
    required Map<String, String> bound,
    required bool Function(int index, String type) isModel,
  }) {
    // an argument of a `Route.bind` type takes its param
    Map<int, String> args = <int, String>{};
    for (int i = 0; i < types.length; i++) {
      for (String param in paramNames) {
        if (bound[param] == types[i] && !args.containsValue(param)) {
          args[i] = param;
          break;
        }
      }
    }
    // a @DoxModel argument takes the param with its name (`{user}` for
    // `User`), when the route has one
    for (int i = 0; i < types.length; i++) {
      if (args.containsKey(i) || !isModel(i, types[i])) continue;
      String param = types[i][0].toLowerCase() + types[i].substring(1);
      if (paramNames.contains(param) &&
          !bound.containsKey(param) &&
          !args.containsValue(param)) {
        args[i] = param;
      }
    }
    return args;
  }

  /// The plan for [fn] on [route]. Throws a [StateError] when a
  /// parameter type is not known.
  static ControllerPlan of(Function fn, RouteData route) {
    String where = '${route.method} ${route.path}';
    List<String> types = ControllerTypes.parameters(fn, where);
    IocContainer ioc = Dox().ioc;
    Map<String, RouteBinding> explicit = Route().bindings;
    List<RouteParamBinder> binders = <RouteParamBinder>[
      for (String param in route.paramNames)
        if (explicit.containsKey(param))
          RouteParamBinder(param, explicit[param]!.resolve),
    ];
    // a parameter of a @DoxModel type has a binder
    Map<int, RouteBinder<Object>> models = <int, RouteBinder<Object>>{};
    Map<int, String> boundArgs = paramsByName(
      <String>[for (String type in types) _withoutNull(type)],
      route.paramNames,
      bound: <String, String>{
        for (MapEntry<String, RouteBinding> binding in explicit.entries)
          binding.key: binding.value.type,
      },
      isModel: (int i, String name) {
        if (_pathTypes.containsKey(name) || name == 'dynamic') return false;
        RouteBinder<Object>? find = ioc.modelBinderNamed(name);
        if (find != null) models[i] = find;
        return find != null;
      },
    );
    for (MapEntry<int, RouteBinder<Object>> model in models.entries) {
      String? param = boundArgs[model.key];
      if (param != null && !explicit.containsKey(param)) {
        binders.add(RouteParamBinder(param, model.value));
      }
    }
    List<String> params = <String>[
      for (String param in route.paramNames)
        if (!boundArgs.containsValue(param)) param,
    ];
    List<ControllerArg> args = <ControllerArg>[];
    int paths = 0;
    bool hasDto = false;
    for (int i = 0; i < types.length; i++) {
      String type = types[i];
      bool nullable = type.endsWith('?');
      String name = _withoutNull(type);
      String? boundParam = boundArgs[i];
      if (boundParam != null) {
        args.add(ControllerArg(ArgKind.bound, param: boundParam));
        continue;
      }
      if (name == 'DoxRequest' || name == 'IDoxRequest') {
        args.add(const ControllerArg(ArgKind.request));
        continue;
      }
      if (name == 'WebhookEvent' && route.webhook != null) {
        args.add(
          const ControllerArg(ArgKind.bound, param: WebhookReceiver.boundName),
        );
        continue;
      }
      // an untyped first parameter `(req)` is the request
      if (name == 'dynamic' && i == 0 && !types.contains('DoxRequest')) {
        args.add(const ControllerArg(ArgKind.request));
        continue;
      }
      PathType? pathType = name == 'dynamic' || name == 'Object'
          ? PathType.string
          : _pathTypes[name];
      RouteBinder<Object>? model = models[i];
      if (pathType != null || model != null) {
        if (paths >= params.length) {
          throw StateError(
            'Route $where: the controller has more path params than the '
            'route has {...} params (${params.length}).',
          );
        }
        String param = params[paths++];
        if (model != null) {
          if (!explicit.containsKey(param)) {
            binders.add(RouteParamBinder(param, model));
          }
          args.add(ControllerArg(ArgKind.bound, param: param));
          continue;
        }
        args.add(
          ControllerArg(
            ArgKind.path,
            pathType: pathType!,
            nullable: nullable || name == 'dynamic',
            param: param,
          ),
        );
        continue;
      }
      // `List<Dto>` on a route with `.batch()`: the DTOs of many requests
      if (name.startsWith('List<') &&
          (route.controllers as List<dynamic>).any(
            (dynamic item) => item is BatchRequests,
          )) {
        DtoSchema<Object>? item = Dox().dtos.ofName(
          name.substring(5, name.length - 1),
        );
        if (item != null && !hasDto) {
          hasDto = true;
          args.add(ControllerArg(ArgKind.batch, dto: item));
          continue;
        }
      }
      DtoSchema<Object>? dto = Dox().dtos.ofName(name);
      if (dto != null) {
        if (hasDto) {
          throw StateError(
            'Route $where: a controller can have one @Dto only.',
          );
        }
        hasDto = true;
        args.add(ControllerArg(ArgKind.dto, dto: dto));
        continue;
      }
      Type? injected = ioc.typeNamed(name);
      if (injected != null) {
        args.add(
          ControllerArg(
            ArgKind.inject,
            type: injected,
            value: ioc.isShared(injected) ? ioc.getByType(injected) : null,
          ),
        );
        continue;
      }
      throw StateError(
        'Route $where: the controller parameter type $type is not known. '
        'Use DoxRequest, a @Dto class, an @Inject class, a @DoxModel, a '
        'type from Route.bind, or String, int, double, num, bool for path '
        'params. A List of a @Dto class needs .batch() on the route. Did you run `dart run build_runner build` and set '
        '`dtos: dtos` and `container: registerContainer` in AppConfig?',
      );
    }
    return ControllerPlan(fn, args, binders);
  }

  static String _withoutNull(String type) {
    return type.endsWith('?') ? type.substring(0, type.length - 1) : type;
  }

  /// The DTO of the `List<Dto>` parameter of a `Route.batch` controller.
  late final DtoSchema<Object>? batchDto = args
      .where((ControllerArg arg) => arg.kind == ArgKind.batch)
      .firstOrNull
      ?.dto;

  /// Call a `Route.batch` controller with the DTOs of many requests.
  FutureOr<dynamic> callBatch(List<Object> items) {
    // the controller takes a `List<Dto>`: the schema knows the class
    List<Object> typed = batchDto!.listOf(items);
    return _apply(<dynamic>[
      for (ControllerArg arg in args)
        arg.kind == ArgKind.batch
            ? typed
            : arg.value ?? Dox().ioc.getByType(arg.type!),
    ]);
  }

  /// Fill the parameters for [req] and call the controller.
  /// A path param that does not fit its type answers 404.
  /// Without a DTO or a binder it is sync and gives what the controller
  /// gives.
  FutureOr<dynamic> call(DoxRequest req) {
    if (binders.isNotEmpty) return _bindThenCall(req);
    return _call(req);
  }

  /// run the binders of the route, then the controller.
  /// a binder that gives null answers 404. a value a middleware already
  /// bound (eg. `Can(param: 'post')` of dox_auth) is not loaded again.
  Future<dynamic> _bindThenCall(DoxRequest req) async {
    for (RouteParamBinder binder in binders) {
      if (req.boundValues.containsKey(binder.param)) continue;
      Object? raw = req.param[binder.param];
      if (raw == null) continue; // an optional `{param?}` that is not set
      Object? value = await binder.resolve('$raw');
      if (value == null) throw NotFoundHttpException();
      req.boundValues[binder.param] = value;
    }
    return await _call(req);
  }

  FutureOr<dynamic> _call(DoxRequest req) {
    int count = args.length;
    if (count == 1 && args[0].kind == ArgKind.request) {
      return fn(req);
    }
    List<dynamic> values = List<dynamic>.filled(count, null);
    ControllerArg? dtoArg;
    int dtoIndex = -1;
    for (int i = 0; i < count; i++) {
      ControllerArg arg = args[i];
      switch (arg.kind) {
        case ArgKind.request:
          values[i] = req;
        case ArgKind.path:
          values[i] = _path(arg, req.param[arg.param]);
        case ArgKind.bound:
          values[i] = req.boundValues[arg.param];
        case ArgKind.inject:
          values[i] = arg.value ?? Dox().ioc.getByType(arg.type!);
        case ArgKind.dto:
          dtoArg = arg;
          dtoIndex = i;
        case ArgKind.batch:
          // `BatchRequests` calls [callBatch], never this
          throw StateError('a batch controller needs Route.batch');
      }
    }
    // path params first: when one is wrong, the DTO is not checked
    if (dtoArg != null) return _callWithDto(req, dtoArg, dtoIndex, values);
    return _apply(values);
  }

  Future<dynamic> _callWithDto(
    DoxRequest req,
    ControllerArg dtoArg,
    int dtoIndex,
    List<dynamic> values,
  ) async {
    values[dtoIndex] = await Dox().validator.validateDto(req, dtoArg.dto!);
    return _apply(values);
  }

  dynamic _apply(List<dynamic> values) {
    switch (values.length) {
      case 0:
        return fn();
      case 1:
        return fn(values[0]);
      case 2:
        return fn(values[0], values[1]);
      case 3:
        return fn(values[0], values[1], values[2]);
      case 4:
        return fn(values[0], values[1], values[2], values[3]);
    }
    return Function.apply(fn, values);
  }

  Object? _path(ControllerArg arg, Object? raw) {
    if (raw == null) {
      if (arg.nullable) return null;
      throw NotFoundHttpException();
    }
    String text = '$raw';
    switch (arg.pathType) {
      case PathType.string:
        return text;
      case PathType.integer:
        int? value = int.tryParse(text, radix: 10);
        if (value != null) return value;
      case PathType.decimal:
        double? value = double.tryParse(text);
        if (value != null && value.isFinite) return value;
      case PathType.number:
        num? value = int.tryParse(text, radix: 10) ?? double.tryParse(text);
        if (value != null && value.isFinite) return value;
      case PathType.boolean:
        if (text == 'true' || text == '1') return true;
        if (text == 'false' || text == '0') return false;
    }
    throw NotFoundHttpException();
  }
}

/// Reads the parameter types of a function from its runtime type,
/// like `(DoxRequest, int) => Future<User>`. dartc writes the same type
/// as `Future<User> Function(DoxRequest, int)`, so the two forms are read.
class ControllerTypes {
  const ControllerTypes._();

  /// The type names of the positional parameters of [fn].
  static List<String> parameters(Function fn, String where) {
    return parametersOf(fn.runtimeType.toString(), where);
  }

  /// [parameters] for the text of a function type.
  static List<String> parametersOf(String type, String where) {
    String text = _arrowForm(type);
    if (text.startsWith('<')) {
      throw StateError('Route $where: a controller can not be generic.');
    }
    int start = text.indexOf('(');
    int end = _closing(text, start);
    if (start < 0 || end < 0) {
      throw StateError('Route $where: can not read the controller type $text.');
    }
    String inside = text.substring(start + 1, end).trim();
    if (inside.isEmpty) return <String>[];
    if (inside.contains('{') || inside.contains('[')) {
      throw StateError(
        'Route $where: only positional parameters are supported, '
        'not named or [optional] ones ($text).',
      );
    }
    return _split(inside);
  }

  /// For a function like `(UserController c) => c.index`, the method it
  /// picks, with the controller from [ioc]. Null for a normal controller.
  /// Dox sees it from the type: the function gives a function.
  static Function? select(Function fn, IocContainer ioc, String where) {
    if (!givesFunction(fn.runtimeType.toString())) return null;
    List<String> types = parameters(fn, where);
    Type? type = types.length == 1 ? ioc.typeNamed(types.first) : null;
    if (type == null) {
      throw StateError(
        'Route $where: the action gives a function. Give it one '
        'controller parameter from the container, like '
        '(UserController c) => c.index. Is the controller class marked '
        'with @Inject()?',
      );
    }
    Object? method = (fn as dynamic)(ioc.getByType(type));
    return method as Function;
  }

  /// False when the result type of [fn] is surely not a `List`, like
  /// `void` or `Future<String>`. Dox knows only the text of the type, so a
  /// type that can be a list (`Float32List`, `dynamic`) gives true.
  static bool givesList(Function fn) {
    String text = _arrowForm(fn.runtimeType.toString());
    int arrow = text.lastIndexOf(') => ');
    if (arrow < 0) return true;
    String result = text.substring(arrow + 5).trim();
    while (true) {
      if (result.endsWith('?')) {
        result = result.substring(0, result.length - 1);
      }
      if (!result.startsWith('Future<') && !result.startsWith('FutureOr<')) {
        break;
      }
      result = result.substring(result.indexOf('<') + 1, result.length - 1);
    }
    return !_neverList.contains(result) && !result.startsWith('Map<');
  }

  static const Set<String> _neverList = <String>{
    'void',
    'Null',
    'String',
    'int',
    'double',
    'num',
    'bool',
    'DoxResponse',
  };

  /// True when a function of the type [type] gives a function.
  static bool givesFunction(String type) {
    String text = _arrowForm(type);
    int start = text.indexOf('(');
    int end = _closing(text, start);
    if (start != 0 || end < 0) return false;
    String result = text.substring(end + 1).trim();
    if (!result.startsWith('=>')) return false;
    result = _arrowForm(result.substring(2).trim());
    return result.startsWith('(') || result.startsWith('<');
  }

  /// `R Function(A)` of dartc as `(A) => R`, the form of the Dart SDK.
  /// A text in another form stays as it is.
  static String _arrowForm(String type) {
    if (!type.endsWith(')')) return type;
    // the `(` of the parameters: the result type can have a `(` too
    int depth = 0;
    int open = -1;
    for (int i = type.length - 1; i >= 0 && open < 0; i--) {
      if (type[i] == ')') depth++;
      if (type[i] == '(' && --depth == 0) open = i;
    }
    if (open < 0) return type;
    String head = type.substring(0, open);
    // `T0 Function<T0>(T0)`: the type parameters go in front
    int generic = head.endsWith('>') ? head.lastIndexOf(' Function<') : -1;
    String typeParameters = '';
    if (generic >= 0) {
      typeParameters = head.substring(generic + ' Function'.length);
      head = head.substring(0, generic + ' Function'.length);
    }
    if (!head.endsWith(' Function')) return type;
    String result = head.substring(0, head.length - ' Function'.length);
    return '$typeParameters${type.substring(open)} => $result';
  }

  static int _closing(String text, int start) {
    int depth = 0;
    for (int i = start; i >= 0 && i < text.length; i++) {
      String char = text[i];
      if (char == '(' || char == '<') depth++;
      if (char == ')' || char == '>') {
        // `=>` is not a closing bracket
        if (char == '>' && i > 0 && text[i - 1] == '=') continue;
        depth--;
        if (depth == 0 && char == ')') return i;
      }
    }
    return -1;
  }

  static List<String> _split(String text) {
    List<String> parts = <String>[];
    int depth = 0;
    int from = 0;
    for (int i = 0; i < text.length; i++) {
      String char = text[i];
      if (char == '<' || char == '(') depth++;
      if (char == '>' || char == ')') depth--;
      if (char == ',' && depth == 0) {
        parts.add(text.substring(from, i).trim());
        from = i + 1;
      }
    }
    parts.add(text.substring(from).trim());
    return parts;
  }
}
