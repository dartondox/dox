/// Specificity of a Dox path segment, from broadest to most specific.
enum SegmentKind { rest, optional, parameter, expression, literal }

typedef RouteSegment = ({
  SegmentKind kind,
  String text,
  RegExp? expression,
  int groups,
});

/// A Dox path declaration. The index, controller bindings and documentation
/// use the same parameter names and capture order.
class RoutePath {
  RoutePath(this.source, this._wheres);

  final String source;
  final Map<String, String>? _wheres;
  static final RegExp _token = RegExp(r'/?{([^/{}]+)}');
  static final RegExp _marks = RegExp(r'[?*]');
  static final RegExp _operators = RegExp(r'[\\^$.|?*+()\[\]{}]');
  static final RegExp _nonDotOperators = RegExp(r'[\\^$|?*+()\[\]{}]');

  static String _name(Match token) => token[1]!.replaceAll(_marks, '');

  late final List<String> names = source.contains('{')
      ? <String>[for (Match token in _token.allMatches(source)) _name(token)]
      : const <String>[];

  // Text outside braces historically has Dart regex semantics in a dynamic
  // route. A static route treats every character as literal.
  String _capture(Match token) {
    String text = token[0]!;
    String slash = text.startsWith('/') ? '/' : '';
    String body =
        _wheres?[_name(token)] ?? (text.endsWith('*}') ? '.+' : '[^/]+');
    String capture = '$slash((?:$body))';
    return text.endsWith('?}') ? '(?:$capture)?' : capture;
  }

  late final String _regex = source.replaceAllMapped(_token, _capture);
  late final RegExp? pattern = names.isEmpty ? null : RegExp('^$_regex\$');
  late final RegExp prefixPattern = RegExp('^$_regex(?:/|\$)');

  late final String? matchPrefix = _literalPrefix();
  String? _literalPrefix() {
    Match? first = _token.firstMatch(source);
    if (first == null) return null;
    String head = source.substring(0, first.start);
    return head.length > 1 && !_operators.hasMatch(head) ? head : null;
  }

  // Single-route inspection API, also used by tools outside the HTTP router.
  late final bool hasSegments =
      names.isNotEmpty &&
      _wheres == null &&
      source.startsWith('/') &&
      source == source.trim() &&
      source.substring(1).split('/').every((String part) {
        Match? token = _token.firstMatch(part);
        return token == null
            ? part.isNotEmpty && !_nonDotOperators.hasMatch(part)
            : token[0] == part && !_operators.hasMatch(token[1]!);
      });

  List<String>? matchSegments(String path) {
    if (!hasSegments) return null;
    RegExpMatch? m = pattern!.firstMatch(path);
    return m == null
        ? null
        : <String>[for (int i = 1; i <= names.length; i++) m.group(i)!];
  }

  late final ({List<RouteSegment> segments, int indexed}) plan = _plan();

  /// Index the longest safe prefix when a Dox rule can consume a slash
  /// or inspect surrounding text. The leaf then checks the full regex.
  ({List<RouteSegment> segments, int indexed}) _plan() {
    if (source == '/') return (segments: const <RouteSegment>[], indexed: 0);
    List<String> parts = source.substring(1).split('/');
    List<RouteSegment> result = <RouteSegment>[];
    int optionals = 0;
    int? wholeFrom;
    for (int i = 0; i < parts.length; i++) {
      String part = parts[i];
      List<RegExpMatch> tokens = _token.allMatches(part).toList();
      String text = part.replaceAll(_token, '');
      bool hasRegex = names.isNotEmpty && _operators.hasMatch(text);
      if (hasRegex) {
        // Alternation or repetition in the raw template can change a prefix.
        if (_nonDotOperators.hasMatch(text)) {
          wholeFrom = 0;
        } else {
          wholeFrom ??= i;
        }
      }
      SegmentKind kind;
      RegExp? local;
      int groups = 0;
      if (tokens.isEmpty) {
        kind = hasRegex ? SegmentKind.expression : SegmentKind.literal;
      } else {
        bool whole = tokens.length == 1 && tokens.first[0] == part;
        bool optional = tokens.any((Match m) => m[0]!.endsWith('?}'));
        bool rest = tokens.any((Match m) => m[0]!.endsWith('*}'));
        bool constrained = tokens.any((Match m) => _wheres?[_name(m)] != null);
        kind = switch ((whole, optional, rest, constrained)) {
          (true, true, _, _) => SegmentKind.optional,
          (true, _, true, _) => SegmentKind.rest,
          (true, _, _, false) => SegmentKind.parameter,
          _ => SegmentKind.expression,
        };

        if (optional) optionals++;
        if (optional && (!whole || constrained || optionals > 1) ||
            rest && (!whole || constrained || i != parts.length - 1) ||
            tokens.any((Match m) {
              String? rule = _wheres?[_name(m)];
              return rule != null && !_segmentLocal(rule);
            })) {
          wholeFrom ??= i;
        }
        // Omitting a leading embedded optional also removes its slash.
        if (!whole &&
            optional &&
            tokens.first.start == 0 &&
            tokens.first[0]!.endsWith('?}')) {
          wholeFrom = 0;
        }
        if (kind == SegmentKind.expression && wholeFrom == null) {
          String rule = whole
              ? '(?:${_wheres![_name(tokens.single)]})'
              : part.replaceAllMapped(_token, _capture);
          local = RegExp('^$rule\$');
          groups = whole ? 0 : tokens.length;
        }
      }
      result.add((kind: kind, text: part, expression: local, groups: groups));
    }
    // A wholly optional template matches the empty string. Dox's root is "/".
    if (optionals == parts.length) wholeFrom = 0;
    return (segments: result, indexed: wholeFrom ?? parts.length);
  }

  // Only lower rules known to consume one non-empty segment into trie edges.
  // All other Dart rules retain their original whole-path behavior.
  static final RegExp _atom = RegExp(
    r'(\\[dw]|\\[^\w]|[a-zA-Z0-9_ -]|\[(?:\\.|[^\]\\])+\])(?:[?*+]|\{\d+(?:,\d*)?\})?',
  );
  static bool _segmentLocal(String rule) {
    int end = 0;
    for (Match atom in _atom.allMatches(rule)) {
      if (atom.start != end || RegExp(atom[1]!).hasMatch('/')) return false;
      end = atom.end;
    }
    return end == rule.length && !RegExp('^(?:$rule)\$').hasMatch('');
  }

  late final List<int> _captureSegments = <int>[
    for (int i = 0; i < plan.segments.length; i++)
      for (RegExpMatch _ in _token.allMatches(plan.segments[i].text)) i,
  ];

  /// A capture that consumes a raw separator acts as a catch-all over those
  /// segments. Use the actual capture so arbitrary Dart where rules work.
  List<SegmentKind>? spanningKinds(List<String?> captures) {
    List<SegmentKind>? kinds;
    for (int i = captures.length - 1; i >= 0; i--) {
      String? value = captures[i];
      if (value == null || !value.contains('/')) continue;
      int segment = _captureSegments[i];
      kinds ??= <SegmentKind>[
        for (RouteSegment part in plan.segments) part.kind,
      ];
      kinds[segment] = SegmentKind.rest;
      if (segment < plan.segments.length - 1) {
        kinds.insertAll(
          segment,
          List<SegmentKind>.filled(
            '/'.allMatches(value).length,
            SegmentKind.rest,
          ),
        );
      }
    }
    return kinds;
  }

  int _priorityAt(int i, int length, List<SegmentKind>? matched) {
    List<RouteSegment> parts = plan.segments;
    if (i < length) return (matched?[i] ?? parts[i].kind).index;
    // A trailing catch-all covers the remaining segments. An exact ending
    // wins over an omitted optional parameter.
    if (length > 0 && (matched?.last ?? parts.last.kind) == SegmentKind.rest) {
      return SegmentKind.rest.index;
    }
    return SegmentKind.values.length;
  }

  int compareSpecificity(
    RoutePath other, [
    List<SegmentKind>? matched,
    List<SegmentKind>? otherMatched,
  ]) {
    if (names.isEmpty != other.names.isEmpty) return names.isEmpty ? -1 : 1;
    if (names.isEmpty) return 0;
    int a = matched?.length ?? plan.segments.length;
    int b = otherMatched?.length ?? other.plan.segments.length;
    for (int i = 0; i < a || i < b; i++) {
      int diff =
          other._priorityAt(i, b, otherMatched) - _priorityAt(i, a, matched);
      if (diff != 0) return diff;
    }
    return 0;
  }

  late final Map<String, RegExp> _checks = <String, RegExp>{
    for (final MapEntry<String, String> entry in _wheres!.entries)
      entry.key: RegExp('^(?:${entry.value})\$', dotAll: true),
  };
  RegExp? whereCheck(String name) => _wheres == null ? null : _checks[name];

  /// Bind directly into the mutable map the request receives. Only escaped
  /// captures need decoding and another check against their where rule.
  Map<String, dynamic>? bind(List<String?> values) {
    Map<String, dynamic> params = <String, dynamic>{};
    for (int i = 0; i < names.length; i++) {
      String name = names[i];
      String? value = values[i];
      if (value != null && value.contains('%')) {
        try {
          value = Uri.decodeComponent(value);
        } on ArgumentError {
          return null;
        } on FormatException {
          return null;
        }
        RegExp? rule = whereCheck(name);
        if (rule != null && !rule.hasMatch(value)) return null;
      }
      params[name] = value;
    }
    return params;
  }
}
