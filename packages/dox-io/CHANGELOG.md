## Unreleased

- New: `Poller.nap`, for Linux. The isolate sleeps until a file is ready, or until a short time ends.
- Fixed: on Windows, a write to a good connection could fail with the error 10054 (connection reset). The conditions: the other side closed its write side, the write had to wait, and the VM lost the error code of the OS. Then the package read the end of the other side as a reset. Now the package does the call again to get the error code. Also, one lost error code does not hide a call that failed. After two lost error codes in sequence, the package examines the socket: a poll and a peek. Then it gives the error of a reset or of a broken connection. One case stays: a write after `shutdown` of the write side then looks as if it must wait.
- Fixed: an AOT program for Linux also contained the code for Windows and macOS. Now the compiler removes the code of the other systems. Each isolate group loads its own program data, thus each group now uses less memory. With 64 isolate groups, a server with no connections uses approximately 2.6 MB less.
- Fixed: each `Poller` kept a table with one entry for each file number of the process. Each isolate has its own `Poller`, thus the memory increased with the number of isolates. With 64 isolates and 65,536 open connections, the process used approximately 55 MB more. Now the owner of a file keeps one number, and the `Poller` has no table. The version 0.0.1-dev.2 has this error.
- Changed: `Poller.fdAt` does not give -1 for an event of a closed file. Get a number from the new `Poller.newUse`, give it to `Poller.set` as `use`, and compare it with the new `Poller.useAt`.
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
