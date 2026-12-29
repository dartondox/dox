## Unreleased

- Fixed: on Windows, a write after `shutdown` of the write side could give no error, and the socket then stayed open. The condition: the VM lost two error codes of the OS in sequence. Now the socket always gives the error 10058 and closes.

## 0.1.0

- Changed: a pool of `package:dox_io/pool.dart` puts an address whose connect failed behind the other addresses of the host for 5 minutes. The address that failed last is the last one. Before, each new connection tried the addresses in the order of the lookup. With the host `localhost` and a server that listens only on `127.0.0.1`, each new connection first tried `::1`. On Windows a refused connect takes approximately 2 s. When no address works, the order of the lookup counts again.
- Fixed: on Windows, a write to a good connection could fail with the error 10054 (connection reset). The conditions: the other side closed its write side, the write had to wait, and the VM lost the error code of the OS. Then the package read the end of the other side as a reset. Now the package does the call again to get the error code. Also, one lost error code does not hide a call that failed. After two lost error codes in sequence, the package examines the socket: a poll and a peek. Then it gives the error of a reset or of a broken connection. One case stays: a write after `shutdown` of the write side then looks as if it must wait.
- Fixed: an AOT program for Linux also contained the code for Windows and macOS. Now the compiler removes the code of the other systems. Each isolate group loads its own program data, thus each group now uses less memory. With 64 isolate groups, a server with no connections uses approximately 2.6 MB less.
- Fixed: each `Poller` kept a table with one entry for each file number of the process. Each isolate has its own `Poller`, thus the memory increased with the number of isolates. With 64 isolates and 65,536 open connections, the process used approximately 55 MB more. Now the owner of a file keeps one number, and the `Poller` has no table. The version 0.0.1-dev.2 has this error.
- Changed: `Poller.fdAt` does not give -1 for an event of a closed file. Get a number from the new `Poller.newUse`, give it to `Poller.set` as `use`, and compare it with the new `Poller.useAt`.
- New: `package:dox_io/tls.dart`, TLS for servers and clients, and its native library `libdox_tls` (BoringSSL, the root certificates of Mozilla and libdeflate). The build hook downloads the library. `dox_http_client` and `dox_http_server` use it.
- New: an isolate can lend a TLS connection to a different isolate of the same process. The owner calls `Tls.lend` and sends the ticket. The other isolate calls `Tls.borrow` with the ticket. `Tls.idle` tells if data or records stay in the connection. The two isolates can be in different isolate groups.
- New: `Tls.client` has the option `anyName`. With it, the client examines the full certificate chain, but not the name. This is the same as `sslmode=verify-ca` of Postgres. The default did not change.
- New: `Rsa.encrypt` in `tls.dart` encrypts a short secret with an RSA public key (PEM) and OAEP padding. The hash is SHA-1 or SHA-256. The login of MySQL without TLS (`caching_sha2_password`) uses it.
- New: `package:dox_io/pool.dart`, a pool of database connections that all isolates of a process share. It is only for the Dox database drivers. It contains no database code: a driver adds the messages of its server. A program that does not import it gets no more code.
- New: `recvAt` and `sendPartAt` in `libc.dart` read and send a part of a list. They do not make a view of the list.
- New: `libc.dart` exports `SocketAddress`. It makes the address for `connectTo` and `bindTo`, also for a Unix socket and for an IPv6 address with a scope. `connectTo` gives the error code of a connect that fails immediately.
- Fixed: on Linux, a connect to a Unix socket with a full queue did not fail immediately, and `dialState` could then wait with no end. Now `connectTo` gives the error 11 (EAGAIN), and `Socket.connect` gives a `SocketException` with that error.
- Fixed: on Windows, `connectTo` could give an incorrect error for a connect that continued. The condition: the VM lost the error code of the OS. Now it uses the same check as `connect`.
- New: `package:dox_io/dox_io.dart` has its own `SecureSocket`, `SecureServerSocket`, `RawSecureSocket`, `RawSecureServerSocket` and `SecurityContext`. `SecureSocket.secure` and `SecureSocket.secureServer` now accept a `Socket` of this package. The README lists the differences from `dart:io`.
- Fixed: when the process had no file left, a new socket gave a `StateError` ("no pipe" or "no poller"). It now gives a `SocketException` with the error of the OS, and no file stays open.
- Fixed: on Linux and macOS, the first socket error of a process could have an incorrect error code. The VM changed the code before the package read it.
- Fixed: when the lookup of a host gave the same address two times, a connect could go to that server two times. The server then got a client that left immediately. An example is a hosts file with two lines for `localhost`. Now each address gets one connect.
- Fixed: when `Isolate.kill` stopped an isolate, a socket, a pipe or a poller that it opened at that moment could stay open. An accepted client could stay connected. Now the package closes them, also when a child process has a copy of these files. There are two rare exceptions on Linux and macOS:
  - A kill at the moment when the isolate opens or closes a server socket can leave another server socket of that isolate open. Its port then stays in use until the process ends. We saw this only in a test that does nothing else.
  - When the process has no file left, a kill during the close of a server socket can leave that socket open.
- Known problem of the Dart VM (3.14): with `dart run`, the full process can crash when `Isolate.kill` stops an isolate. The condition: at that moment, the isolate attaches a native finalizer. The sockets and the TLS of this package use these finalizers. We did not see this in a compiled program.
- Fixed: on Windows, `dialState` in `libc.dart` could tell that a connect was complete while it continued. It now takes the events of the `Poller` in place of a `bool`.

## 0.0.1

- First version: the socket code and the HPACK code of `dox_http_server`, for all Dox packages.
- `package:dox_io/dox_io.dart` replaces `dart:io`. Change only the import. `Socket`, `ServerSocket`, `RawSocket` and `RawServerSocket` use the poller of this package. The README lists the differences.
