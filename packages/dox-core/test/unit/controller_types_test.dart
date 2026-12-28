import 'package:dox_core/http/http_controller_handler.dart';
import 'package:test/test.dart';

class _Users {
  Future<List<int>> show(int? id, String name) async => <int>[];
}

void main() {
  /// each type as the Dart SDK writes it, and as dartc writes it
  const Map<String, (String, List<String>)> types =
      <String, (String, List<String>)>{
        '(DoxRequest, int?) => Future<List<User>>': (
          'Future<List<User>> Function(DoxRequest, int?)',
          <String>['DoxRequest', 'int?'],
        ),
        '() => void': ('void Function()', <String>[]),
        '(Map<String, int>, Clock) => String': (
          'String Function(Map<String, int>, Clock)',
          <String>['Map<String, int>', 'Clock'],
        ),
        // the result has brackets of its own
        '(DoxRequest) => (int, String)': (
          '(int, String) Function(DoxRequest)',
          <String>['DoxRequest'],
        ),
        '(UserController) => (DoxRequest, int) => Future<String>': (
          'Future<String> Function(DoxRequest, int) Function(UserController)',
          <String>['UserController'],
        ),
      };

  for (MapEntry<String, (String, List<String>)> entry in types.entries) {
    for (String text in <String>[entry.key, entry.value.$1]) {
      test('parameters of $text', () {
        expect(ControllerTypes.parametersOf(text, 'GET /'), entry.value.$2);
      });
    }
  }

  test('the type of this compiler', () {
    expect(ControllerTypes.parameters(_Users().show, 'GET /'), <String>[
      'int?',
      'String',
    ]);
    expect(
      ControllerTypes.givesFunction(
        ((_Users c) => c.show).runtimeType.toString(),
      ),
      isTrue,
    );
    expect(
      ControllerTypes.givesFunction(_Users().show.runtimeType.toString()),
      isFalse,
    );
  });

  const Map<String, bool> gives = <String, bool>{
    '(UserController) => (DoxRequest, int) => Future<String>': true,
    'Future<String> Function(DoxRequest, int) Function(UserController)': true,
    'void Function(int) Function(C)': true,
    '(DoxRequest) => String': false,
    'String Function(DoxRequest)': false,
    'Future<List<int>> Function(DoxRequest, int)': false,
  };
  for (MapEntry<String, bool> entry in gives.entries) {
    test('gives a function: ${entry.key}', () {
      expect(ControllerTypes.givesFunction(entry.key), entry.value);
    });
  }

  test('a generic controller and named parameters give a clear error', () {
    for (String text in <String>[
      '<T>(T) => T',
      'T0 Function<T0>(T0)',
      '(String, {int? page}) => int',
      'int Function(String, {int? page})',
    ]) {
      expect(
        () => ControllerTypes.parametersOf(text, 'GET /'),
        throwsStateError,
        reason: text,
      );
    }
  });
}
