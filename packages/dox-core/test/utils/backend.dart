import 'package:dox_core/dox_core.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:dox_http_native/dox_http_native.dart';
import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

/// the server type of the backend [config] gets (`DOX_SERVER` wins)
Matcher isBackendServer(AppConfig config) =>
    DoxServer.backendFor(config) == ServerBackend.dart
    ? isA<DartHttpServer>()
    : isA<NativeHttpServer>();
