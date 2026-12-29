import 'dart:io';

/// True when JSON and UTF-8 run the code of `dart:convert`, and not the code
/// of this package. There are two switches:
///
/// - `-Ddox.convert.default=true` for `dart run`. `dart build cli` has no
///   option for it.
/// - The environment variable `DOX_CONVERT_DEFAULT=true` (or `1`), also for
///   a compiled program. Each isolate reads it one time, at its first JSON
///   or UTF-8 call.
final bool sdkDefault = _define || _fromEnv();

const bool _define = bool.fromEnvironment('dox.convert.default');

bool _fromEnv() {
  String? value = Platform.environment['DOX_CONVERT_DEFAULT'];
  return value == 'true' || value == '1';
}
