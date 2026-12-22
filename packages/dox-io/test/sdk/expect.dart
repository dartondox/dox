import 'dart:core';
import 'dart:core' as core show identical;
import 'dart:isolate';

// The methods of `package:expect` that the tests of the Dart SDK use. That
// package is not on pub.dev.

int _open = 0;
ReceivePort? _port;

/// As in the SDK: the open port keeps the isolate alive until the last
/// [asyncEnd]. So a test that hangs does not end.
void asyncStart([int count = 1]) {
  if (_open == 0) {
    _port = ReceivePort();
    print(startMark);
  }
  _open += count;
}

void asyncEnd() {
  if (_open <= 0) Expect.fail('asyncEnd() without asyncStart()');
  if (--_open == 0) {
    _port!.close();
    print(endMark);
  }
}

/// What a test prints at the first [asyncStart] and at the last [asyncEnd]: its
/// exit code is 0 too when it ends too early.
const String startMark = 'expect.dart: start';
const String endMark = 'expect.dart: end';

Future<void> asyncTest(Future<void> Function() test) async {
  asyncStart();
  await test();
  asyncEnd();
}

/// Like the one of the SDK: the test ends only after the error came.
Future<T> asyncExpectThrows<T extends Object>(
  Future<Object?> result, [
  String reason = '',
]) async {
  asyncStart();
  try {
    await result;
  } on T catch (error) {
    asyncEnd();
    return error;
  }
  _fail('expected a $T $reason');
}

abstract final class Expect {
  static void equals(Object? expected, Object? actual, [String reason = '']) {
    if (expected != actual) {
      fail('expected <$expected>, got <$actual> $reason');
    }
  }

  static void notEquals(
    Object? unexpected,
    Object? actual, [
    String reason = '',
  ]) {
    if (unexpected == actual) fail('did not expect <$actual> $reason');
  }

  static void isTrue(Object? actual, [String reason = '']) =>
      equals(true, actual, reason);

  static void isFalse(Object? actual, [String reason = '']) =>
      equals(false, actual, reason);

  static void isNull(Object? actual, [String reason = '']) =>
      equals(null, actual, reason);

  static void isNotNull(Object? actual, [String reason = '']) =>
      notEquals(null, actual, reason);

  static void listEquals(
    List<Object?> expected,
    List<Object?> actual, [
    String reason = '',
  ]) {
    equals(expected.length, actual.length, 'as the length $reason');
    for (int i = 0; i < expected.length; i++) {
      equals(expected[i], actual[i], 'at $i $reason');
    }
  }

  static void identical(Object? expected, Object? actual) {
    if (!core.identical(expected, actual)) fail('not the same: $expected');
  }

  /// [actual]: a string or an iterable
  static void contains(Object? expected, dynamic actual) {
    if (actual.contains(expected) != true) fail('no <$expected> in $actual');
  }

  static void type<T>(Object? actual, [String reason = '']) {
    if (actual is! T) fail('expected a $T, got <$actual> $reason');
  }

  // not Never: the tests use the type of a callback that calls it
  static void fail(String reason) => _fail(reason);

  static T throws<T extends Object>(
    void Function() run, [
    bool Function(T error)? check,
    String reason = '',
  ]) {
    try {
      run();
    } on T catch (error) {
      if (check != null && !check(error)) fail('wrong error: $error $reason');
      return error;
    }
    _fail('expected a $T $reason');
  }
}

final class ExpectException extends StateError {
  ExpectException(super.message);
}

Never _fail(String reason) => throw ExpectException('Expect: $reason');
