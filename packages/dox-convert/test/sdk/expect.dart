import 'dart:async';

import 'package:test/test.dart' as t;

int _open = 0;
Completer<void>? _done;

/// A test is done when each [asyncStart] has its [asyncEnd].
void asyncStart([int count = 1]) => _open += count;

void asyncEnd() {
  _open--;
  if (_open == 0) _done?.complete();
}

Future<void> asyncDone() async {
  if (_open > 0) await (_done = Completer<void>()).future;
  _done = null;
}

/// false: ints and doubles are two types, as on each VM
const bool jsNumbers = false;

/// The methods of `package:expect` that the tests of the Dart SDK use. That
/// package is not on pub.dev.
abstract final class Expect {
  static void equals(Object? expected, Object? actual, [String? reason]) {
    // not t.expect(): these tests compare a million values
    if (expected != actual) {
      t.fail('expected <$expected>, got <$actual> ${reason ?? ''}');
    }
  }

  static void notEquals(Object? unexpected, Object? actual) =>
      t.expect(actual, t.isNot(unexpected));

  static void stringEquals(String expected, String actual, [String? reason]) =>
      equals(expected, actual, reason);

  static void isTrue(Object? actual, [String? reason]) =>
      equals(true, actual, reason);

  static void isFalse(Object? actual, [String? reason]) =>
      equals(false, actual, reason);

  static void isNull(Object? actual, [String? reason]) =>
      equals(null, actual, reason);

  static void isNotNull(Object? actual, [String? reason]) =>
      t.expect(actual, t.isNotNull, reason: reason);

  static void deepEquals(Object? expected, Object? actual, [String? reason]) =>
      t.expect(actual, t.equals(expected), reason: reason);

  static void listEquals(Object? expected, Object? actual, [String? reason]) =>
      deepEquals(expected, actual, reason);

  static void mapEquals(Object? expected, Object? actual, [String? reason]) =>
      deepEquals(expected, actual, reason);

  static Never fail(String reason) => t.fail(reason);

  static void throws<T extends Object>(
    Object? Function() run, [
    Object? check,
    String? reason,
  ]) {
    try {
      run();
    } on T catch (error) {
      if (check is bool Function(dynamic)) isTrue(check(error), reason);
      return;
    }
    t.fail('expected a $T ${reason ?? check ?? ''}');
  }

  static void throwsFormatException(Object? Function() run, [String? reason]) =>
      throws<FormatException>(run, null, reason);

  static void throwsArgumentError(Object? Function() run, [String? reason]) =>
      throws<ArgumentError>(run, null, reason);
}
