import 'dart:async';
import 'dart:io' as io;

import 'package:dox_io/src/override_sockets.dart';
import 'package:dox_io/src/raw_secure_socket.dart';
import 'package:dox_io/src/raw_socket.dart';
import 'package:dox_io/src/socket.dart';
import 'package:dox_io/tls.dart';

/// The `SecureSocket` of `dart:io`, with the TLS of this package.
///
/// It is also a `SecureSocket` of `dart:io`: you can give it to code that asks
/// for one.
abstract interface class SecureSocket implements Socket, io.SecureSocket {
  /// See `SecureSocket.connect` of `dart:io`.
  static Future<SecureSocket> connect(
    dynamic host,
    int port, {
    io.SecurityContext? context,
    bool Function(io.X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
    Duration? timeout,
  }) => RawSecureSocket.connect(
    host,
    port,
    context: context,
    onBadCertificate: onBadCertificate,
    keyLog: keyLog,
    supportedProtocols: supportedProtocols,
    timeout: timeout,
  ).then(_SecureStreamSocket.new);

  /// See `SecureSocket.startConnect` of `dart:io`.
  static Future<io.ConnectionTask<SecureSocket>> startConnect(
    dynamic host,
    int port, {
    io.SecurityContext? context,
    bool Function(io.X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
  }) => RawSecureSocket.startConnect(
    host,
    port,
    context: context,
    onBadCertificate: onBadCertificate,
    keyLog: keyLog,
    supportedProtocols: supportedProtocols,
  ).then(_task);

  static io.ConnectionTask<SecureSocket> _task(RawSecureConnectionTask task) =>
      io.ConnectionTask.fromSocket<SecureSocket>(
        task.socket.then(_SecureStreamSocket.new),
        task.cancel,
      );

  /// See `SecureSocket.secure` of `dart:io`. A [socket] that `dart:io` made
  /// uses the TLS of `dart:io`.
  static Future<SecureSocket> secure(
    io.Socket socket, {
    dynamic host,
    io.SecurityContext? context,
    bool Function(io.X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
  }) async {
    if (socket is! StreamSocket<RawSocket>) {
      return _OverrideSecureSocket(
        await io.SecureSocket.secure(
          OverrideSocket.unwrap(socket),
          host: host,
          context: context,
          onBadCertificate: onBadCertificate,
          keyLog: keyLog,
          supportedProtocols: supportedProtocols,
        ),
      );
    }
    var (RawSocket raw, StreamSubscription<io.RawSocketEvent>? subscription) =
        await socket.detach();
    return _SecureStreamSocket(
      await RawSecureSocket.secure(
        raw,
        subscription: subscription,
        host: host,
        context: context,
        onBadCertificate: onBadCertificate,
        keyLog: keyLog,
        supportedProtocols: supportedProtocols,
      ),
    );
  }

  /// See `SecureSocket.secureServer` of `dart:io`. A [socket] that `dart:io`
  /// made uses the TLS of `dart:io`.
  static Future<SecureSocket> secureServer(
    io.Socket socket,
    io.SecurityContext? context, {
    List<int>? bufferedData,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
  }) async {
    if (socket is! StreamSocket<RawSocket>) {
      return _OverrideSecureSocket(
        await io.SecureSocket.secureServer(
          OverrideSocket.unwrap(socket),
          context,
          bufferedData: bufferedData,
          requestClientCertificate: requestClientCertificate,
          requireClientCertificate: requireClientCertificate,
          supportedProtocols: supportedProtocols,
        ),
      );
    }
    var (RawSocket raw, StreamSubscription<io.RawSocketEvent>? subscription) =
        await socket.detach();
    return _SecureStreamSocket(
      await RawSecureSocket.secureServer(
        raw,
        context,
        subscription: subscription,
        bufferedData: bufferedData,
        requestClientCertificate: requestClientCertificate,
        requireClientCertificate: requireClientCertificate,
        supportedProtocols: supportedProtocols,
      ),
    );
  }
}

/// The `SecureServerSocket` of `dart:io`, on the sockets of this package.
final class SecureServerSocket extends Stream<SecureSocket> {
  SecureServerSocket._(this._socket);

  /// See `SecureServerSocket.bind` of `dart:io`.
  static Future<SecureServerSocket> bind(
    dynamic address,
    int port,
    io.SecurityContext? context, {
    int backlog = 0,
    bool v6Only = false,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
    bool shared = false,
  }) => RawSecureServerSocket.bind(
    address,
    port,
    context,
    backlog: backlog,
    v6Only: v6Only,
    requestClientCertificate: requestClientCertificate,
    requireClientCertificate: requireClientCertificate,
    supportedProtocols: supportedProtocols,
    shared: shared,
  ).then(SecureServerSocket._);

  final RawSecureServerSocket _socket;

  @override
  StreamSubscription<SecureSocket> listen(
    void Function(SecureSocket event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _socket
      .map<SecureSocket>(_SecureStreamSocket.new)
      .listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  /// The port used by this socket.
  int get port => _socket.port;

  /// The address used by this socket.
  io.InternetAddress get address => _socket.address;

  /// Closes the socket. The future completes when it is closed.
  Future<SecureServerSocket> close() => _socket.close().then((_) => this);
}

/// For the pools, which make the [Tls] objects themselves.
abstract final class TlsClient {
  /// The handshake of [tls] on [socket], a new one of this package. It closes
  /// both when that fails. [accepts]: also a bad certificate is good.
  static Future<SecureSocket> secure(
    Socket socket,
    Tls tls,
    String host, {
    required bool accepts,
    required Duration timeout,
  }) async {
    RawSocket raw;
    StreamSubscription<io.RawSocketEvent>? subscription;
    try {
      (raw, subscription) = await (socket as StreamSocket<RawSocket>).detach();
    } on Object {
      tls.close();
      rethrow;
    }
    raw
      ..readEventsEnabled = false
      ..writeEventsEnabled = false;
    Future<RawSecureSocket> connected = TlsRawSocket(
      raw,
      host,
      subscription: subscription,
      ready: tls,
      onBadCertificate: accepts ? _yes : _no,
    ).connected;
    try {
      return _SecureStreamSocket(await connected.timeout(timeout));
    } on TimeoutException {
      // [socket] does not have it any more
      unawaited(raw.close());
      rethrow;
    }
  }

  static bool _yes(io.X509Certificate _) => true;
  static bool _no(io.X509Certificate _) => false;
}

final class _SecureStreamSocket extends StreamSocket<RawSecureSocket>
    implements SecureSocket {
  _SecureStreamSocket(super.raw);

  RawSecureSocket _openFor(String member) =>
      raw ?? (throw StateError('$member called on destroyed SecureSocket'));

  @override
  io.X509Certificate? get peerCertificate =>
      _openFor('peerCertificate').peerCertificate;

  @override
  String? get selectedProtocol => _openFor('selectedProtocol').selectedProtocol;

  @override
  @Deprecated('Not implemented')
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  }) {}
}

/// A `SecureSocket` of `dart:io` as the [SecureSocket] of this package.
final class _OverrideSecureSocket extends OverrideSocket
    implements SecureSocket {
  _OverrideSecureSocket(this._secure) : super(_secure);

  final io.SecureSocket _secure;

  @override
  io.X509Certificate? get peerCertificate => _secure.peerCertificate;

  @override
  String? get selectedProtocol => _secure.selectedProtocol;

  @override
  @Deprecated('Not implemented')
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  }) {}
}
