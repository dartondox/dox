import 'package:test/test.dart' as t;

/// The methods of `package:expect` that the tests of the Dart SDK use. That
/// package is not on pub.dev.
abstract final class Expect {
  static void equals(Object? expected, Object? actual, [String? reason]) {
    // not t.expect(): these tests compare a million values
    if (expected != actual) {
      t.fail('expected <$expected>, got <$actual> ${reason ?? ''}');
    }
  }

  static void stringEquals(String expected, String actual) =>
      equals(expected, actual);

  static void isTrue(Object? actual, [String? reason]) =>
      equals(true, actual, reason);

  static void isFalse(Object? actual) => equals(false, actual);

  static void isNull(Object? actual) => equals(null, actual);

  static void isNotNull(Object? actual) => t.expect(actual, t.isNotNull);

  static void deepEquals(Object? expected, Object? actual) =>
      t.expect(actual, t.equals(expected));

  static void listEquals(Object? expected, Object? actual) =>
      deepEquals(expected, actual);

  static void mapEquals(Object? expected, Object? actual) =>
      deepEquals(expected, actual);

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
}
