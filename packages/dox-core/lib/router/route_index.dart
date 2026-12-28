import 'dart:io';

import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/router/route_path.dart';
import 'package:dox_core/utils/utils.dart';

typedef RouteMatch = ({RouteData route, Map<String, dynamic>? params});

/// One isolate's compiled Dox route table. Route registration, middleware and
/// controllers all refer to the same RouteData objects stored at its leaves.
class RouteIndex {
  RouteIndex(List<RouteData> routes, List<RouteData> fallbacks)
    : hasDomain = routes.any(_hasDomain) || fallbacks.any(_hasDomain),
      hasWebhook = routes.any((RouteData r) => r.webhook != null),
      _hasFallbackWhen = fallbacks.any(
        (RouteData r) => r.fallbackWhen != null,
      ) {
    for (RouteData route in fallbacks) {
      route.path = sanitizeRoutePath(route.path);
    }
    _fallbacks = fallbacks.isEmpty ? null : _RouteTree(fallbacks, prefix: true);
    Map<String, List<RouteData>> groups = <String, List<RouteData>>{};
    for (RouteData route in routes) {
      route.path = sanitizeRoutePath(route.path);
      (groups[route.method.toUpperCase()] ??= <RouteData>[]).add(route);
    }
    for (MapEntry<String, List<RouteData>> group in groups.entries) {
      _methods[group.key] = _RouteTree(group.value);
    }
  }

  final bool hasDomain;

  /// one of the routes is a `Route.webhook`
  final bool hasWebhook;
  static bool _hasDomain(RouteData r) => r.domain != null;
  final bool _hasFallbackWhen;
  final Map<String, _RouteTree> _methods = <String, _RouteTree>{};
  late final _RouteTree? _fallbacks;

  String? requestHost(HttpRequest req) =>
      hasDomain ? req.headers.value(HttpHeaders.hostHeader) : null;

  RouteMatch? match(String path, String method, [String? host]) {
    _RouteTree? tree = _methods[method] ?? _methods[method.toUpperCase()];
    return tree?.match(sanitizeRoutePath(path).trim(), host, cache: !hasDomain);
  }

  bool hasPath(String path, String? host) {
    String clean = sanitizeRoutePath(path).trim();
    return _methods.values.any(
      (_RouteTree tree) => tree.match(clean, host, cache: !hasDomain) != null,
    );
  }

  List<String> allowedMethods(String path, String? host) {
    String clean = sanitizeRoutePath(path).trim();
    List<String> allow = <String>[
      for (final MapEntry<String, _RouteTree> method in _methods.entries)
        if (method.value.match(clean, host, cache: !hasDomain) != null)
          method.key,
    ];
    if (allow.contains('GET') && !allow.contains('HEAD')) allow.add('HEAD');
    return allow;
  }

  RouteMatch? fallback(HttpRequest req, String path, String? host) {
    _RouteTree? tree = _fallbacks;
    bool getOrHead = req.method == 'GET' || req.method == 'HEAD';
    if (tree == null || (!getOrHead && !_hasFallbackWhen)) return null;
    // A fallback's predicate is user code. Preserve registration order and
    // call it once, only after its path and domain have matched.
    Map<int, RouteMatch> candidates = <int, RouteMatch>{};
    _Lookup(
      sanitizeRoutePath(path),
      host?.toLowerCase(),
      prefixes: candidates,
    ).search(tree.root!);
    RouteMatch? best;
    for (int order in candidates.keys.toList()..sort()) {
      RouteMatch candidate = candidates[order]!;
      RouteData route = candidate.route;
      if (best != null && route.path.length <= best.route.path.length) continue;
      if (route.fallbackWhen?.call(req) ?? getOrHead) best = candidate;
    }
    return best;
  }
}

class _RouteTree {
  _RouteTree(List<RouteData> routes, {bool prefix = false}) {
    List<int> order = List<int>.generate(routes.length, (int i) => i);
    if (!prefix) {
      order.sort((int a, int b) {
        int diff = routes[a].template.compareSpecificity(routes[b].template);
        return diff == 0 ? a.compareTo(b) : diff;
      });
    }
    for (int rank = 0; rank < order.length; rank++) {
      RouteData route = routes[order[rank]];
      _Entry entry = _Entry(route, rank);
      RoutePath template = route.template;
      if (!prefix && template.names.isEmpty) {
        String path = route.path.trim();
        if (_exact.containsKey(path)) continue;
        if (route.domain == null) {
          _exact[path] = entry.literal;
        } else {
          ((_scoped ??= <String, List<_Entry>>{})[path] ??= <_Entry>[]).add(
            entry,
          );
        }
        continue;
      }
      _Node node = root ??= _Node(rank);
      List<RouteSegment> parts = template.plan.segments;
      for (int i = 0; i < template.plan.indexed; i++) {
        node = node.child(parts[i], rank);
      }
      if (template.plan.indexed == parts.length) {
        (node.ends ??= <_Entry>[]).add(entry);
      } else {
        (node.expressions ??= <_Entry>[]).add(entry);
        if (!prefix) _registrationOrder = order;
      }
    }
  }

  _Node? root;
  List<int>? _registrationOrder;
  final Map<String, RouteMatch> _exact = <String, RouteMatch>{};
  Map<String, List<_Entry>>? _scoped;
  final Map<String, RouteMatch> _seen = <String, RouteMatch>{};

  RouteMatch? match(String path, String? host, {required bool cache}) {
    host = host?.toLowerCase();
    if (host != null && _scoped != null) {
      List<_Entry>? scoped = _scoped![path];
      if (scoped != null) {
        for (_Entry entry in scoped) {
          if (entry.accepts(host)) return entry.literal;
        }
      }
    }
    RouteMatch? exact = _exact[path];
    if (exact != null) return exact;
    if (_seen.isNotEmpty) {
      RouteMatch? seen = _seen[path];
      if (seen != null) {
        return (
          route: seen.route,
          params: Map<String, dynamic>.of(seen.params!),
        );
      }
    }
    RouteMatch? result = _matchDynamic(path, host);
    if (result != null &&
        cache &&
        result.route.rememberPaths &&
        path.length <= 256) {
      if (_seen.length >= 1024) _seen.clear();
      _seen[path] = (
        route: result.route,
        params: Map<String, dynamic>.of(result.params!),
      );
    }
    return result;
  }

  RouteMatch? _matchDynamic(String path, String? host) {
    _Node? node = root;
    if (node == null) return null;
    List<int>? order = _registrationOrder;
    return order == null
        ? _Lookup(path, host).search(node)
        : _ExpressionLookup(path, host, order).search(node);
  }
}

class _Entry {
  _Entry(this.route, this.rank);
  final RouteData route;
  final int rank;
  late final RouteMatch literal = (route: route, params: null);

  bool accepts(String? host) {
    String? want = route.domainLower;
    if (want == null || want == host) return true;
    if (host == null) return false;
    int start = host.startsWith('[') ? host.indexOf(']') + 1 : 0;
    int port = host.indexOf(':', start);
    return port == want.length && host.startsWith(want);
  }
}

typedef _ExpressionEdge = ({RegExp pattern, int groups, _Node next});

/// Literal children share their prefix, and declarations with different
/// parameter names share a child. Names belong to the selected RouteData.
class _Node {
  _Node(this.firstRank);
  final int firstRank;
  Map<String, _Node>? literals;
  Map<String, _ExpressionEdge>? patterns;
  _Node? parameter, optional, rest;
  List<_Entry>? ends, expressions;

  _Node child(RouteSegment part, int rank) {
    switch (part.kind) {
      case SegmentKind.literal:
        return (literals ??= <String, _Node>{})[part.text] ??= _Node(rank);
      case SegmentKind.parameter:
        return parameter ??= _Node(rank);
      case SegmentKind.optional:
        return optional ??= _Node(rank);
      case SegmentKind.rest:
        return rest ??= _Node(rank);
      case SegmentKind.expression:
        RegExp pattern = part.expression!;
        return ((patterns ??= <String, _ExpressionEdge>{})[pattern.pattern] ??=
                (pattern: pattern, groups: part.groups, next: _Node(rank)))
            .next;
    }
  }
}

class _SpanningMatch {
  _SpanningMatch(this.match, this.kinds, this.order);
  final RouteMatch match;
  final List<SegmentKind> kinds;
  final int order;

  bool precedes(
    RouteMatch other,
    int otherOrder, [
    List<SegmentKind>? otherKinds,
  ]) {
    int diff = match.route.template.compareSpecificity(
      other.route.template,
      kinds,
      otherKinds,
    );
    return diff < 0 || diff == 0 && order < otherOrder;
  }
}

class _Lookup {
  _Lookup(this.path, this.host, {this.prefixes});
  final String path;
  final String? host;
  final Map<int, RouteMatch>? prefixes;
  final List<String?> values = <String?>[];
  RouteMatch? best;
  int? rank;

  // Advance past the separator after each segment. A cursor past the end
  // means the last segment was consumed. The root has no segments.
  RouteMatch? search(_Node root) {
    walk(root, path == '/' ? 2 : 1);
    return best;
  }

  void walk(_Node node, int start) {
    if (rank != null && rank! <= node.firstRank) return;
    if (start > path.length || prefixes != null) _consider(node.ends);
    if (start < path.length) {
      int end = path.indexOf('/', start);
      if (end < 0) end = path.length;
      String text = path.substring(start, end);
      int next = end + 1;
      _Node? literal = node.literals?[text];
      if (literal != null) walk(literal, next);
      Map<String, _ExpressionEdge>? patterns = node.patterns;
      if (patterns != null) {
        for (_ExpressionEdge edge in patterns.values) {
          if (edge.groups == 0) {
            if (edge.pattern.hasMatch(text)) _capture(edge.next, text, next);
            continue;
          }
          RegExpMatch? m = edge.pattern.firstMatch(text);
          if (m == null) continue;
          int count = values.length;
          for (int i = 1; i <= edge.groups; i++) {
            values.add(m.group(i));
          }
          walk(edge.next, next);
          values.length = count;
        }
      }
      if (node.parameter != null) _capture(node.parameter!, text, next);
      if (node.optional != null) _capture(node.optional!, text, next);
      if (node.rest != null) {
        String rest = end == path.length ? text : path.substring(start);
        if (!_lineEnd.hasMatch(rest)) {
          _capture(node.rest!, rest, path.length + 1);
        }
      }
    }
    if (node.optional != null) _capture(node.optional!, null, start);
    _consider(node.expressions, whole: true);
  }

  static final RegExp _lineEnd = RegExp(r'[\n\r\u2028\u2029]');

  void _capture(_Node child, String? value, int next) {
    values.add(value);
    walk(child, next);
    values.removeLast();
  }

  void _consider(List<_Entry>? entries, {bool whole = false}) {
    if (entries == null) return;
    for (_Entry entry in entries) {
      if (rank != null && entry.rank >= rank!) break;
      if (!entry.accepts(host)) continue;
      RoutePath template = entry.route.template;
      RouteMatch match;
      if (template.names.isEmpty) {
        match = entry.literal;
      } else if (whole) {
        RouteMatch? full = _matchExpression(entry);
        if (full == null) continue;
        match = full;
      } else {
        Map<String, dynamic>? params = template.bind(values);
        if (params == null) continue;
        match = (route: entry.route, params: params);
      }
      if (prefixes == null) {
        best = match;
        rank = entry.rank;
        break;
      }
      prefixes![entry.rank] ??= match;
    }
  }

  RouteMatch? _matchExpression(_Entry entry) {
    RoutePath template = entry.route.template;
    RegExp pattern = prefixes == null
        ? template.pattern!
        : template.prefixPattern;
    RegExpMatch? m = pattern.firstMatch(path);
    if (m == null) return null;
    List<String?> raw = <String?>[
      for (int i = 1; i <= template.names.length; i++) m.group(i),
    ];
    Map<String, dynamic>? params = template.bind(raw);
    if (params == null) return null;
    return _acceptExpression(entry, raw, (route: entry.route, params: params));
  }

  RouteMatch? _acceptExpression(
    _Entry entry,
    List<String?> raw,
    RouteMatch match,
  ) => match;
}

/// Only whole-path regexes can consume a separator inside a parameter.
class _ExpressionLookup extends _Lookup {
  _ExpressionLookup(super.path, super.host, this.order);
  final List<int> order;
  _SpanningMatch? _spanning;

  @override
  RouteMatch? search(_Node root) {
    RouteMatch? fixed = super.search(root);
    _SpanningMatch? wide = _spanning;
    return wide != null && (fixed == null || wide.precedes(fixed, order[rank!]))
        ? wide.match
        : fixed;
  }

  @override
  RouteMatch? _acceptExpression(
    _Entry entry,
    List<String?> raw,
    RouteMatch match,
  ) {
    List<SegmentKind>? kinds = entry.route.template.spanningKinds(raw);
    if (kinds == null) return match;
    // A capture spanning a separator can no longer prune by its declared rank.
    // Compare the best such match with the tree's winner after the search.
    _SpanningMatch candidate = _SpanningMatch(match, kinds, order[entry.rank]);
    _SpanningMatch? previous = _spanning;
    if (previous == null ||
        candidate.precedes(previous.match, previous.order, previous.kinds)) {
      _spanning = candidate;
    }
    return null;
  }
}
