## Unreleased

- New: `package:dox_io/tls.dart`, TLS for servers and clients, and its native library `libdox_tls` (BoringSSL, the root certificates of Mozilla and libdeflate). The build hook downloads the library. `dox_http_client` and `dox_http_server` use it.
- New: `package:dox_io/dox_io.dart` has its own `SecureSocket`, `SecureServerSocket`, `RawSecureSocket`, `RawSecureServerSocket` and `SecurityContext`. `SecureSocket.secure` and `SecureSocket.secureServer` now accept a `Socket` of this package. The README lists the differences from `dart:io`.
- Fixed: when the process had no file left, a new socket gave a `StateError` ("no pipe" or "no poller"). It now gives a `SocketException` with the error of the OS, and no file stays open.
- Fixed: when `Isolate.kill` stopped an isolate, a socket, a pipe or a poller that it opened at that moment could stay open. An accepted client could stay connected. Now the package closes them, also when a child process has a copy of these files. There are two rare exceptions on Linux and macOS:
  - A kill at the moment when the isolate opens or closes a server socket can leave another server socket of that isolate open. Its port then stays in use until the process ends. We saw this only in a test that does nothing else.
  - When the process has no file left, a kill during the close of a server socket can leave that socket open.
- Fixed: on Windows, `dialState` in `libc.dart` could tell that a connect was complete while it continued. It now takes the events of the `Poller` in place of a `bool`.

## 0.0.1

- First version: the socket code and the HPACK code of `dox_http_server`, for all Dox packages.
- `package:dox_io/dox_io.dart` replaces `dart:io`. Change only the import. `Socket`, `ServerSocket`, `RawSocket` and `RawServerSocket` use the poller of this package. The README lists the differences.
