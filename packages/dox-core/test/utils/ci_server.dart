import 'package:dox_core/dox_core.dart';

/// The server of `DOX_TEST_SERVER=dox`. dox_core does not depend on
/// dox_http_server, so it is null here. CI (`ci/use-dox-http-server.sh`)
/// writes this file again with `DoxHttpServer.binder`, and adds
/// dox_http_server as a dev dependency, for that job only.
// ignore: unnecessary_nullable_for_final_variable_declarations
const ServerAdapter? ciServer = null;
