import 'dart:io';

import 'package:dox_core/dox_core.dart';

/// Prints the isolates of three configs, for `isolate_test.dart`: with no
/// number, with `APP_TOTAL_ISOLATE` like a new app, and with a fixed one.
void main() {
  int? fromEnv = Env.get<int?>('APP_TOTAL_ISOLATE');
  stdout.writeln(
    <int>[
      AppConfig(appKey: 'x').totalIsolate,
      AppConfig(appKey: 'x', totalIsolate: fromEnv).totalIsolate,
      AppConfig(appKey: 'x', totalIsolate: 3).totalIsolate,
    ].join(' '),
  );
}
