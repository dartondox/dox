import 'package:dox_core/dox_core.dart';
import 'package:dox_core/testing.dart';
import 'package:dox_core/utils/strict_mode.dart';
import 'package:test/test.dart';

import '../utils/test_app_key.dart';

/// Does what the `x-do` header says: `repair` puts a map in the place of a
/// body that is not valid, `stop` ends the request.
class _Global extends IDoxMiddleware {
  int calls = 0;

  @override
  dynamic handle(IDoxRequest req) {
    calls++;
    DoxRequest request = req as DoxRequest;
    String? what = request.header('x-do');
    if (what == 'stop') {
      throw BadRequestException(code: 401, message: 'stopped');
    }
    if (what == 'repair') {
      try {
        request.all();
      } on BadRequestException {
        request.body = <String, dynamic>{'title': 'repaired'};
      }
    }
    return req;
  }
}

class _Routes extends Router {
  @override
  void register() {
    Route.post('save', (DoxRequest req) => 'saved ${req.all()}');
    Route.delete('save', (DoxRequest req) => 'deleted');
  }
}

/// `MethodOverride` refuses a form that is not valid, with the global
/// middleware around it.
void main() {
  late DoxTestClient client;
  _Global global = _Global();

  setUpAll(() async {
    client = await DoxTestClient.start(
      AppConfig(
        appKey: testAppKey,
        globalMiddleware: <dynamic>[global, const MethodOverride()],
        routers: <Router>[_Routes()],
        strict: const StrictConfig(enabled: true),
      ),
    );
  });

  tearDownAll(() async {
    await client.close();
    StrictMode.configure(const StrictConfig());
  });

  setUp(() => global.calls = 0);

  Future<TestResponse> send(String body, [String what = '']) => client.post(
    '/save',
    body: body,
    headers: <String, String>{
      'content-type': 'application/x-www-form-urlencoded',
      'x-do': what,
    },
  );

  test('a middleware that repairs the body: still a 400', () async {
    // no controller ran, so an answer with 200 would be wrong
    (await send(
      '_method=DELETE&a=%ZZ',
      'repair',
    )).expectStatus(400).expectBody(contains('The form body is not valid'));
    expect(global.calls, 1);
  });

  test('a middleware that stops the request gives its answer', () async {
    (await send(
      '_method=DELETE&a=%ZZ',
      'stop',
    )).expectStatus(401).expectBody(contains('stopped'));
    expect(global.calls, 1);
  });

  test('a right form is not refused', () async {
    (await send('_method=DELETE')).expectBody('deleted');
    (await send('a=1')).expectBody('saved {a: 1}');
  });
}
