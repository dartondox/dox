import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_http_native/dox_http_native.dart';
import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

/// The server the tests run on, from the env `DOX_TEST_SERVER`: `native`
/// (or empty, the default), `dox` (dox_http_server) or `io` (`dart:io`).
/// Tests only: an app picks its server in `startServer(server:)`.
final String testServerName = (Platform.environment['DOX_TEST_SERVER'] ?? '')
    .trim()
    .toLowerCase();

/// true when the tests run on plain `dart:io`
final bool onDartIo = testServerName == 'io';

/// the binder for `startServer(server:)` and `listen(server:)`
final ServerBinder? testServer = switch (testServerName) {
  '' || 'native' => null,
  'dox' => BuiltInServer.doxHttpServer,
  'io' => bindDartIo,
  _ => throw ArgumentError.value(
    testServerName,
    'DOX_TEST_SERVER',
    'must be native, dox or io',
  ),
};

/// a plain `dart:io` server, shared by the isolates
Future<HttpServer> bindDartIo(int port, Object? address) =>
    HttpServer.bind(address ?? InternetAddress.anyIPv4, port, shared: true);

/// the reason of a test that can not run on `dart:io`, else null
String? skipOnDartIo(String why) => onDartIo ? 'dart:io: $why' : null;

/// `DOX_TEST_NO_TLS=1`: dox_http_server has no `libdox_tls` here (a machine
/// with no build of it and no release for this version)
final bool _noDoxTls =
    testServerName == 'dox' && Platform.environment['DOX_TEST_NO_TLS'] == '1';

/// the reason of a test that needs TLS on the server, else null
String? skipNoTls(String why) =>
    skipOnDartIo(why) ??
    (_noDoxTls ? 'dox_http_server: no libdox_tls (DOX_TEST_NO_TLS)' : null);

/// the server type that [testServer] gives
Matcher isBackendServer() => switch (testServerName) {
  'dox' => isA<DoxHttpServer>(),
  'io' => isNot(anyOf(isA<DoxHttpServer>(), isA<NativeHttpServer>())),
  _ => isA<NativeHttpServer>(),
};
