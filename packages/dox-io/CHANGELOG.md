## Unreleased

- New: `package:dox_io/tls.dart`, TLS for servers and clients, and its native library `libdox_tls` (BoringSSL, the root certificates of Mozilla and libdeflate). The build hook downloads the library. `dox_http_client` and `dox_http_server` use it.
- New: `package:dox_io/dox_io.dart` has its own `SecureSocket`, `SecureServerSocket`, `RawSecureSocket`, `RawSecureServerSocket` and `SecurityContext`. `SecureSocket.secure` and `SecureSocket.secureServer` now accept a `Socket` of this package. The README lists the differences from `dart:io`.

## 0.0.1

- First version: the socket code and the HPACK code of `dox_http_server`, for all Dox packages.
- `package:dox_io/dox_io.dart` replaces `dart:io`. Change only the import. `Socket`, `ServerSocket`, `RawSocket` and `RawServerSocket` use the poller of this package. The README lists the differences.
