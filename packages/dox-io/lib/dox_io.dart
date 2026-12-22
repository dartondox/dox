/// `dart:io`, with sockets that use the poller of this package.
///
/// Change `import 'dart:io';` to `import 'package:dox_io/dox_io.dart';`. The
/// code compiles as before, with the exceptions below. [Socket], [ServerSocket],
/// [RawSocket] and [RawServerSocket] come from this package. All else is the
/// code of the SDK, also `HttpServer`, `HttpClient`, `SecureSocket` and
/// `RawDatagramSocket`.
///
/// Each isolate has its own poller (epoll, kqueue or WSAPoll). As with
/// `dart:io`, an open socket keeps the isolate alive. The sockets run on Linux,
/// macOS and Windows. On other systems they throw an [UnsupportedError].
///
/// **The types.** A [Socket] and a [RawSocket] of this package are also those of
/// `dart:io`: you can give them to code that asks for one. The reverse is not
/// possible: a socket that `dart:io` made (`HttpResponse.detachSocket()`, a
/// `SecureSocket`) is not a [Socket] of this package.
///
/// **What does not work or is not the same:**
///
/// - `SecureSocket.secure` and `SecureSocket.secureServer` of `dart:io` can not
///   take a [Socket] of this package: they call a private method of the
///   `dart:io` socket and throw a [NoSuchMethodError]. `SecureSocket.connect`
///   and `SecureServerSocket.bind` work: they make their own sockets.
/// - [ServerSocket] and [RawServerSocket] are not those of `dart:io`, because a
///   class can not be a stream of both types of socket. `HttpServer.listenOn`
///   does not take them, and an `IOOverrides` must give a `dart:io` one.
/// - [RawSocket.startConnect] gives a [RawConnectionTask], not a
///   `ConnectionTask<RawSocket>`.
/// - With `shared: true`, a new client goes to the first isolate that takes it,
///   not to one after the other. On Windows, Unix sockets can not be shared.
/// - The file of a Unix socket stays when its isolate ends with no close.
/// - The developer tools do not show these sockets.
library;

export 'dart:io'
    hide
        RawServerSocket,
        RawSocket,
        ResourceHandle,
        ServerSocket,
        Socket,
        SocketControlMessage,
        SocketMessage;

export 'src/handles.dart'
    show ResourceHandle, SocketControlMessage, SocketMessage;
export 'src/raw_socket.dart' show RawConnectionTask, RawServerSocket, RawSocket;
export 'src/socket.dart' show ServerSocket, Socket;
