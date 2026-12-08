import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/router/route_index.dart';
import 'package:dox_core/utils/utils.dart';

import 'src/fuzz_target.dart';

/// Compare the HTTP route index with full-path regexes in specificity order.
class RouteMatchTarget extends FuzzTarget {
  static RouteData _route(String path) =>
      RouteData(method: 'GET', path: path, controllers: const <dynamic>[]);

  final List<RouteData> routes = <RouteData>[
    _route('/users/new'),
    _route('/users/{id}/posts/{slug}'),
    _route('/users/{number}')..where('number', '[0-9]+'),
    _route('/users/{id}'),
    _route('/docs/{id}/download'),
    _route('/docs/{key}')..where('key', '.+'),
    _route('/files/{rest*}'),
    _route('/archive/{month?}'),
    _route('/release/v{id}-{tag}'),
    _route('/pkg.Service/{method}'),
    _route('/{a}/b/{c}'),
  ];
  late final RouteIndex index = RouteIndex(
    routes.reversed.toList(),
    <RouteData>[],
  );

  @override
  String get name => 'route_match';

  @override
  String get library => 'package:dox_core/router/route_index.dart';

  @override
  List<String> get seeds => const <String>[
    '/users/new',
    '/users/42',
    '/users/5/posts/hello-world',
    '/x/b/y',
    '/users/a%2Fb/posts/c',
    '/users//posts/x',
    '/files/a/b',
    '/docs/42/download',
    '/docs/a/b',
    '/pkg.Service/Get',
    '/pkg/Service/Get',
    '/archive',
    '/release/v1-beta',
  ];

  @override
  void check(String input) {
    String path = sanitizeRoutePath(input).trim();
    RouteMatch? expected;
    for (RouteData route in routes) {
      RegExp? pattern = route.pattern;
      if (pattern == null) {
        if (path != route.path) continue;
        expected = (route: route, params: null);
      } else {
        RegExpMatch? m = pattern.firstMatch(path);
        if (m == null) continue;
        Map<String, dynamic>? params = route.template.bind(<String?>[
          for (int i = 1; i <= route.paramNames.length; i++) m.group(i),
        ]);
        if (params == null) continue;
        expected = (route: route, params: params);
      }
      break;
    }
    RouteMatch? actual = index.match(input, 'GET');
    if (actual?.route != expected?.route ||
        '${actual?.params}' != '${expected?.params}') {
      throw StateError(
        '$path: ${actual?.route.path} ${actual?.params}, '
        'expected ${expected?.route.path} ${expected?.params}',
      );
    }
  }
}

Future<void> main(List<String> args) => RouteMatchTarget().run(args);
