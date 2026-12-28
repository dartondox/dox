import 'package:dox_core/openapi/openapi_route_reader.dart';
import 'package:test/test.dart';

class _Auth {
  String login(int id) => '';
}

void main() {
  test('the text of this compiler has the method name', () {
    expect(OpenApiRouteReader.functionName(_Auth().login.toString()), 'login');
    expect(OpenApiRouteReader.functionName((() => 1).toString()), isNull);
  });

  const Map<String, String?> texts = <String, String?>{
    // the Dart SDK
    "Closure: (Req) => String from Function 'login':.": 'login',
    "Closure: () => void from Function 'top': static.": 'top',
    'Closure: (Req) => (int, String)': null,
    // dartc
    'void AuthController.login()': 'login',
    'static void AuthController.login(Req)': 'login',
    'int Function() C.maker()': 'maker',
    'Future<List<int>> C.show(Req, String Function(int), (int, int))': 'show',
    'void top()': 'top',
    'ClosureReport C.show(Req)': 'show',
    'int <closure>()': null,
    'Function': null,
    'Closure': null,
  };
  for (MapEntry<String, String?> entry in texts.entries) {
    test(entry.key, () {
      expect(OpenApiRouteReader.functionName(entry.key), entry.value);
    });
  }
}
