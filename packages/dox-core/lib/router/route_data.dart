import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart';

class RouteData {
  final String method;
  String path;
  final dynamic controllers;

  /// set by `Route.get(...).name('users.show')`, see `Route.url`
  String? name;

  /// middleware from groups and routers (`Route.middleware`, global
  /// middleware). they are also the first items of [controllers].
  List<dynamic> preMiddleware;

  /// request body schema for the OpenAPI docs, from the `body:` option.
  /// any object with `toJsonSchema()`, like a `dox_validation` schema.
  Object? body;

  final String? domain;

  /// true for a route added with `Route.websocket`
  bool isWebSocket = false;

  /// renders the errors of this route, see `Route.renderErrorsWith`
  RouteErrorRenderer? errorRenderer;

  /// keep the matched paths of this route, see `Route.rememberPaths`
  bool rememberPaths = false;

  /// for a `Route.fallback` with `when`: runs for any method when it
  /// gives true. null: GET and HEAD only.
  FallbackCondition? fallbackWhen;

  /// [domain] in lower case, made once.
  late final String? domainLower = domain?.toLowerCase();
  final bool? corsEnabled;

  ControllerPlan? _handler;
  bool _handlerRead = false;

  /// How to call the controller (the last function of [controllers]),
  /// read once. Null when the route has no controller function.
  /// Throws a [StateError] when a parameter type is not known.
  ControllerPlan? get handler {
    if (!_handlerRead) {
      Function? fn = action;
      _handler = fn == null ? null : ControllerPlan.of(fn, this);
      _handlerRead = true;
    }
    return _handler;
  }

  bool? _usesNext;

  /// True when a middleware of this route takes a `next`
  /// ([IDoxNextMiddleware] or a [NextMiddlewareFunction]). Read once.
  bool get usesNext {
    return _usesNext ??= _findNext();
  }

  bool _findNext() {
    Object? list = controllers;
    if (list is! List<dynamic>) return false;
    for (int i = 0; i < list.length; i++) {
      Object? item = list[i];
      if (item is IDoxNextMiddleware) return true;
      if (i < list.length - 1 && item is NextMiddlewareFunction) return true;
    }
    return false;
  }

  List<IDoxTerminableMiddleware>? _terminable;

  /// The middleware of this route with a `terminate` step
  /// ([IDoxTerminableMiddleware]), in order. Read once. Empty for most
  /// routes.
  List<IDoxTerminableMiddleware> get terminable {
    return _terminable ??= _findTerminable();
  }

  List<IDoxTerminableMiddleware> _findTerminable() {
    Object? list = controllers;
    if (list is! List<dynamic>) return const <IDoxTerminableMiddleware>[];
    List<IDoxTerminableMiddleware> found = <IDoxTerminableMiddleware>[
      for (Object? item in list)
        if (item is IDoxTerminableMiddleware) item,
    ];
    return found.isEmpty ? const <IDoxTerminableMiddleware>[] : found;
  }

  Function? _action;
  bool _actionRead = false;

  /// The function that handles the request, read once: the last function
  /// of [controllers], or the controller method that a
  /// [ControllerAction] (`Route.get<C>(path, (C c) => c.index)`) or a
  /// `(C c) => c.index` function picks. The controller comes from the
  /// container. Null when the route has no controller function.
  Function? get action {
    if (!_actionRead) {
      Object? list = controllers;
      Object? last = list is List<dynamic> && list.isNotEmpty
          ? list.last
          : null;
      String where = '$method $path';
      if (last is ControllerAction) {
        _action = last.resolve(Dox().ioc, where);
      } else if (last is Function) {
        _action = ControllerTypes.select(last, Dox().ioc, where) ?? last;
      }
      _actionRead = true;
    }
    return _action;
  }

  RouteData({
    required this.method,
    required this.path,
    required this.controllers,
    this.corsEnabled,
    this.preMiddleware = const <dynamic>[],
    this.domain,
    this.body,
  });

  /// regex for a route with params like `/blog/{id}`, built once.
  /// null for a plain route, which is matched with `==`.
  RegExp? get pattern {
    _compile();
    return _pattern;
  }

  /// The plain text before the first param, eg. `/api/users` for
  /// `/api/users/{id}`. A url that does not start with it can not match
  /// [pattern], so the router skips the regex. Null for a plain route, a
  /// route that starts with a param, or text with regex marks in it.
  String? get matchPrefix {
    _compile();
    return _matchPrefix;
  }

  /// names of the params, eg. `['id']` for `/blog/{id}`.
  /// A part can mix text and params: `/v{id}` and `/{a}-{b}`.
  /// `{path*}` matches the rest of the url, slashes too.
  /// `{id?}` is optional: `/blog` and `/blog/5` both match.
  List<String> get paramNames {
    _compile();
    return _paramNames;
  }

  /// true when the route has params and every part between slashes is
  /// plain text or one whole required param, like `/users/{id}/posts`.
  /// Then [matchSegments] gives the same answer as [pattern], with no
  /// regex. False for `{id?}`, `{path*}`, `Route.where`, a part like
  /// `v{id}`, and text with regex marks in it (eg. `a.b`).
  bool get hasSegments {
    _compile();
    return _segments != null;
  }

  /// The param values when [path] matches this route, in the order of
  /// [paramNames]. Null when it does not match. Only for a route with
  /// [hasSegments]: for other routes it gives null.
  List<String>? matchSegments(String path) {
    List<String>? values = _matchParts(path);
    if (values != null || !_dotted) return values;
    // a `.` of the regex matches a `/` too, so a url that the parts miss
    // may still match the regex. Rare: only a miss pays for it.
    RegExpMatch? match = _pattern!.firstMatch(path);
    if (match == null) return null;
    return <String>[
      for (int i = 1; i <= match.groupCount; i++) match.group(i) ?? '',
    ];
  }

  List<String>? _matchParts(String path) {
    _compile();
    List<String?>? want = _segments;
    if (want == null || !path.startsWith('/')) return null;
    List<String>? values;
    int last = want.length - 1;
    int at = 1; // after the first slash
    int count = 0;
    for (int i = 0; i <= last; i++) {
      int end = path.indexOf('/', at);
      // the url has more parts than the route, or fewer
      if ((end == -1) != (i == last)) return null;
      if (end == -1) end = path.length;
      String? text = want[i];
      if (text == null) {
        if (end == at) return null; // a param is never empty
        values ??= List<String>.filled(_paramNames.length, '');
        values[count++] = path.substring(at, end);
      } else if (end - at != text.length ||
          (!path.startsWith(text, at) &&
              !(_dotted && _matchesDots(path, at, text)))) {
        return null;
      }
      at = end + 1;
    }
    return values;
  }

  RegExp? _pattern;

  /// the parts of the path for [matchSegments]: the text, or null for a
  /// param. Null when the route needs the regex.
  List<String?>? _segments;

  /// true when a text part of [_segments] has a `.`, see [_matchesDots]
  bool _dotted = false;
  List<String> _paramNames = const <String>[];
  String? _matchPrefix;
  String? _compiledFor;

  /// param name => regex, set with `Route.where`. null for most routes,
  /// so they build the same pattern as before.
  Map<String, String>? wheres;

  /// only match [param] when its text matches [regex], see `Route.where`.
  /// A leading `^` and a trailing `$` are dropped: the regex must match
  /// the whole param text anyway, and inside the route regex they would
  /// never match.
  void where(String param, String regex) {
    (wheres ??= <String, String>{})[param] = _withoutAnchors(regex);
    _compiledFor = null;
    _whereChecks = null;
  }

  Map<String, RegExp>? _whereChecks;

  /// The `Route.where` regex of [param] as a full match (`^(?:regex)$`),
  /// built once. Null when [param] has no `where`. The router checks the
  /// param with it again after `%` decoding, so `%2F` can not sneak a `/`
  /// past a rule like `[^/]+`.
  RegExp? whereCheck(String param) {
    String? regex = wheres?[param];
    if (regex == null) return null;
    // dotAll: `.` must match a decoded `%0A` too, like it matches the
    // raw `%0A` text in the route regex
    return (_whereChecks ??= <String, RegExp>{})[param] ??= RegExp(
      '^(?:$regex)\$',
      dotAll: true,
    );
  }

  /// `^[0-9]+$` gives `[0-9]+`. An escaped `\$` at the end stays.
  static String _withoutAnchors(String regex) {
    if (regex.startsWith('^')) regex = regex.substring(1);
    if (regex.endsWith(r'$')) {
      int slashes = 0;
      for (int i = regex.length - 2; i >= 0 && regex[i] == r'\'; i--) {
        slashes++;
      }
      if (slashes.isEven) regex = regex.substring(0, regex.length - 1);
    }
    return regex;
  }

  void _compile() {
    if (_compiledFor == path) return;
    _compiledFor = path;
    // the names come from the same matches as the groups of the regex,
    // so a part like `v{id}` or `{a}-{b}` gives each param its own value
    _paramNames = <String>[
      for (Match match in _param.allMatches(path))
        match[0]!.replaceAll(_paramMarks, ''),
    ];
    _pattern = _paramNames.isEmpty
        ? null
        : RegExp(
            '^${path.replaceAllMapped(_param, wheres == null ? _paramPattern : _wherePattern)}\$',
          );
    _matchPrefix = null;
    Match? first = _pattern == null ? null : _param.firstMatch(path);
    if (first != null) {
      String head = path.substring(0, first.start);
      if (head.length > 1 && !_regexMarks.hasMatch(head)) _matchPrefix = head;
    }
    List<String?>? segments = _segments = _pattern == null || wheres != null
        ? null
        : _segmentsOf(path);
    _dotted = segments != null && segments.any(_hasDot);
  }

  static bool _hasDot(String? part) => part != null && part.contains('.');

  /// A `.` in the route is regex: one char, but not a line end. It matches
  /// like that here too, so a route like `/pkg.Service/{method}` needs no
  /// regex and matches the same urls as before.
  static bool _matchesDots(String path, int at, String text) {
    for (int k = 0; k < text.length; k++) {
      int want = text.codeUnitAt(k);
      int got = path.codeUnitAt(at + k);
      if (want == got) continue;
      if (want != 0x2e) return false;
      if (got == 0x0a || got == 0x0d || got == 0x2028 || got == 0x2029) {
        return false;
      }
    }
    return true;
  }

  /// the parts of [path] for [matchSegments], or null when a part is not
  /// plain text or one whole required param.
  static List<String?>? _segmentsOf(String path) {
    if (!path.startsWith('/') || path != path.trim()) return null;
    List<String?> segments = <String?>[];
    for (String part in path.substring(1).split('/')) {
      if (part.startsWith('{') && part.endsWith('}')) {
        String name = part.substring(1, part.length - 1);
        if (name.isEmpty || _regexMarks.hasMatch(name)) return null;
        segments.add(null);
      } else {
        // a `.` is fine: [_matchesDots] matches it like the regex does
        if (part.isEmpty || _textMarks.hasMatch(part)) return null;
        segments.add(part);
      }
    }
    return segments;
  }

  /// text that means more than itself in a regex, eg. `.`
  static final RegExp _regexMarks = RegExp(r'[\\^$.|?*+()\[\]{}]');

  /// [_regexMarks] without `.`, for the text parts of [_segmentsOf]
  static final RegExp _textMarks = RegExp(r'[\\^$|?*+()\[\]{}]');

  /// like [_paramPattern], with the regex of `Route.where` for the param
  String _wherePattern(Match match) {
    String text = match[0]!;
    String name = text.replaceAll(_paramMarks, '');
    String? regex = wheres![name];
    if (regex == null) return _paramPattern(match);
    String slash = text.startsWith('/') ? '/' : '';
    if (text.endsWith('?}')) return '(?:$slash((?:$regex)))?';
    return '$slash((?:$regex))';
  }

  static final RegExp _paramMarks = RegExp(r'[/{}*?]');

  static final RegExp _param = RegExp(r'/?{[^/{}]+}');

  static String _paramPattern(Match match) {
    String text = match[0]!;
    String slash = text.startsWith('/') ? '/' : '';
    if (text.endsWith('*}')) return '$slash(.+)';
    if (text.endsWith('?}')) return '(?:$slash([^/]+))?';
    return '$slash([^/]+)';
  }
}
