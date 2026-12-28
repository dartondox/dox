import 'package:dox_core/dox_core.dart';
import 'package:dox_core/openapi/openapi_route_reader.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:test/test.dart';

import '../../utils/test_app_key.dart';

class UserController {
  String index(DoxRequest req) => '';
  String show(DoxRequest req, String id) => '';
}

class TeamController {
  String index(DoxRequest req) => '';
}

const OpenApiRegistry _registry = OpenApiRegistry(
  operations: <OpenApiOperation>[
    OpenApiOperation(
      controller: 'UserController',
      method: 'index',
      argumentTypes: <String>['DoxRequest'],
      summary: 'List users',
    ),
    OpenApiOperation(
      controller: 'UserController',
      method: 'show',
      argumentTypes: <String>['DoxRequest', 'String'],
      summary: 'One user',
    ),
    OpenApiOperation(
      controller: 'TeamController',
      method: 'index',
      argumentTypes: <String>['DoxRequest'],
      summary: 'List teams',
    ),
  ],
  routes: <OpenApiRouteBinding>[
    OpenApiRouteBinding('GET', 'users', 'UserController.index'),
    OpenApiRouteBinding('GET', 'users/{id}', 'UserController.show'),
    OpenApiRouteBinding('GET', '/teams', 'TeamController.index'),
  ],
);

String _closure(DoxRequest req) => '';

void main() {
  setUp(() {
    Dox().initialize(AppConfig(appKey: testAppKey));
    Dox().ioc.instance<UserController>(UserController());
    Route().setRoutes(<RouteData>[]);
  });

  tearDown(() {
    Route().setRoutes(<RouteData>[]);
  });

  List<String?> summaries({required bool? namesReadable}) {
    OpenApiRouteReader reader = OpenApiRouteReader(
      const OpenApiConfig(registry: _registry),
      namesReadable: namesReadable,
    );
    return <String?>[
      for (RouteData route in Route().routes) reader.read(route)?.summary,
    ];
  }

  test('the docs are the same when a compiler gives no function names', () {
    Route.get('/users', UserController().index);
    Route.get<UserController>('/users/{id}', (UserController c) => c.show);
    Route.get('/teams', TeamController().index);
    Route.get('/admin/teams', _closure);

    List<String> expected = <String>[
      'List users',
      'One user',
      'List teams',
      'GET /admin/teams',
    ];
    expect(summaries(namesReadable: null), expected);
    expect(summaries(namesReadable: false), expected);
  });

  test('with names, a closure on a known path gets no docs', () {
    Route.get('/teams', (DoxRequest req) => '');
    expect(summaries(namesReadable: null), <String>['GET /teams']);
  });
}
