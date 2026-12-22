/// `dart:io`, with sockets that use the poller of this package.
///
/// Change `import 'dart:io';` to `import 'package:dox_io/dox_io.dart';`. The
/// code compiles as before, with the exceptions below. [Socket], [ServerSocket],
/// [RawSocket] and [RawServerSocket] come from this package, and so do
/// [SecureSocket], [SecureServerSocket], [RawSecureSocket],
/// [RawSecureServerSocket] and [SecurityContext]. All else is the code of the
/// SDK, also `HttpServer`, `HttpClient` and `RawDatagramSocket`.
///
/// Each isolate has its own poller (epoll, kqueue or WSAPoll). As with
/// `dart:io`, an open socket keeps the isolate alive. The sockets run on Linux,
/// macOS and Windows. On other systems they throw an [UnsupportedError].
///
/// **The types.** A [Socket], a [RawSocket], a [SecureSocket], a
/// [RawSecureSocket] and a [SecurityContext] of this package are also those of
/// `dart:io`: you can give them to code that asks for one. The reverse is not
/// possible: a socket that `dart:io` made (`HttpResponse.detachSocket()`) is not
/// a [Socket] of this package.
///
/// **What does not work or is not the same:**
///
/// - [ServerSocket], [RawServerSocket], [SecureServerSocket] and
///   [RawSecureServerSocket] are not those of `dart:io`, because a class can not
///   be a stream of both types of socket. `HttpServer.listenOn`
///   does not take them, and an `IOOverrides` must give a `dart:io` one.
/// - [RawSocket.startConnect] gives a [RawConnectionTask], not a
///   `ConnectionTask<RawSocket>`. [RawSecureSocket.startConnect] gives a
///   [RawSecureConnectionTask].
/// - With `shared: true`, a new client goes to the first isolate that takes it,
///   not to one after the other.
/// - The file of a Unix socket stays when its isolate ends with no close.
/// - The developer tools do not show these sockets.
/// - `SecureSocket.secure` of `dart:io` can not take a [Socket] of this package.
///   [SecureSocket.secure] of this package can.
/// - The secure sockets take only a [SecurityContext] that this package made. For
///   one of `dart:io` they throw an [ArgumentError]. Set it up through the type of
///   this package: a call through the type of `dart:io` does not reach these
///   sockets, and they then trust less.
/// - The secure sockets tell the other side when they end (close_notify). A
///   client also says why it refuses a certificate.
/// - `SecurityContext.defaultContext` trusts what the system trusts: Keychain on
///   macOS, the ROOT store on Windows (`dart:io` also reads CA, TRUST and MY), the
///   files of the system on Linux, or else the roots in the library. The options
///   of the VM for the roots have no effect.
/// - The texts of the TLS errors are not always the same.
library;

export 'dart:io'
    hide
        RawSecureServerSocket,
        RawSecureSocket,
        RawServerSocket,
        RawSocket,
        ResourceHandle,
        SecureServerSocket,
        SecureSocket,
        SecurityContext,
        ServerSocket,
        Socket,
        SocketControlMessage,
        SocketMessage;

export 'src/handles.dart'
    show ResourceHandle, SocketControlMessage, SocketMessage;
export 'src/raw_secure_socket.dart'
    show RawSecureConnectionTask, RawSecureServerSocket, RawSecureSocket;
export 'src/raw_socket.dart' show RawConnectionTask, RawServerSocket, RawSocket;
export 'src/secure_socket.dart' show SecureServerSocket, SecureSocket;
export 'src/security_context.dart' show SecurityContext;
export 'src/socket.dart' show ServerSocket, Socket;
