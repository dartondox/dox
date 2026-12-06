/// The contract between Dox and an HTTP server: a server package
/// implements [ServerAdapter], and the app gives it to
/// `Dox().startServer(server:)`. The package does not depend on dox_core.
library;

export 'src/server/server_adapter.dart';
