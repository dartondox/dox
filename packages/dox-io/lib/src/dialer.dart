// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.
//
// The steps, the times and the errors are those of `_NativeSocket.startConnect`
// in the Dart SDK (sdk/lib/_internal/vm/bin/socket_patch.dart), see LICENSE.

import 'dart:async';
import 'dart:collection';
import 'dart:io'
    show InternetAddress, InternetAddressType, OSError, SocketException;

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/src/native_socket.dart';

/// Connects to a host: to its addresses one after the other, until one
/// connects.
///
/// It looks up the IPv4 addresses first, and the IPv6 addresses 10 ms later: a
/// bad DNS server can take long for IPv6. The next address starts when one
/// failed, or 250 ms after the last one started (25 ms on this machine).
final class Dialer {
  Dialer._(this._host, this._port, this._source, this._sourcePort);

  /// A connect that goes on. Bad arguments throw at once.
  static Future<Dialer> start(
    Object? host,
    int port,
    Object? sourceAddress,
    int sourcePort,
  ) {
    if (host is String) host = unescape(host);
    checkPort(port);
    checkPort(sourcePort);
    Dialer dialer = Dialer._(
      host,
      port,
      _sourceOf(host, sourceAddress),
      sourcePort,
    );
    return Future<Object?>.value(host).then(dialer._begin);
  }

  /// [start], for the socket of `connect`, with its [timeout].
  static Future<NativeSocket> connect(
    Object? host,
    int port,
    Object? sourceAddress,
    int sourcePort,
    Duration? timeout,
  ) {
    return start(host, port, sourceAddress, sourcePort).then((Dialer dialer) {
      if (timeout == null) return dialer.socket;
      return dialer.socket.timeout(
        timeout,
        onTimeout: () => dialer._timedOut(host),
      );
    });
  }

  static InternetAddress? _sourceOf(Object? host, Object? source) {
    if (source == null) return null;
    if (source is String) return InternetAddress(source);
    if (source is! InternetAddress) {
      throw ArgumentError.value(
        source,
        'sourceAddress',
        'Must be a string or native InternetAddress',
      );
    }
    if (host is String && source.type == InternetAddressType.unix) {
      throw const SocketException(
        'Cannot connect to an internet host using a unix domain socket',
      );
    }
    return source;
  }

  static void checkPort(int port) {
    if (port < 0 || port > 0xFFFF) throw ArgumentError('Invalid port $port');
  }

  /// A host with a `%` must be a link-local address with its scope: `%25`
  /// becomes `%`.
  static String unescape(String host) {
    int index = host.indexOf('%');
    if (index < 0) return host;
    if (!_linkLocal.hasMatch(host) || host.length < 7) {
      throw FormatException(
        '$host is not a valid link-local address but contains %. Scope id '
        'should be used as part of link-local address.',
        host,
        index,
      );
    }
    if (!host.startsWith('25', index + 1)) return host;
    return host.replaceRange(index + 1, index + 3, '');
  }

  static final RegExp _linkLocal = RegExp('^fe[89ab]');

  Object? _host;
  final int _port;
  final InternetAddress? _source;
  final int _sourcePort;
  final StackTrace _caller = StackTrace.current;
  final Completer<NativeSocket> _result = Completer<NativeSocket>();

  /// the first error
  Object? _error;
  Object? _lookupError;

  /// the sockets that wait for the first answer
  final Set<NativeSocket> _connecting = <NativeSocket>{};

  /// addresses with no socket yet
  final Queue<InternetAddress> _waiting = Queue<InternetAddress>();

  /// All addresses so far. A lookup can give one two times, for example with two
  /// lines for `localhost` in the hosts file. A second connect to it has no use,
  /// and the server gets a client that leaves at once.
  final Set<String> _known = <String>{};

  /// lookups with no answer yet
  int _lookups = 0;
  bool _looked = false;
  bool _over = false;
  Timer? _next;
  Timer? _lookupIPv6;

  Future<NativeSocket> get socket => _result.future;

  Dialer _begin(Object? host) {
    if (host is String) host = InternetAddress.tryParse(host) ?? host;
    _host = host;
    if (host is InternetAddress) {
      _waiting.add(host);
      _dialNext();
      return this;
    }
    String name = host as String;
    _lookups = 1;
    if (_source?.type != InternetAddressType.IPv4) {
      _lookups = 2;
      _lookupIPv6 = Timer(
        const Duration(milliseconds: 10),
        () => _lookUp(name, InternetAddressType.IPv6),
      );
    }
    _lookUp(name, InternetAddressType.IPv4);
    return this;
  }

  Future<void> _lookUp(String name, InternetAddressType type) async {
    try {
      List<InternetAddress> found = await InternetAddress.lookup(
        name,
        type: type,
      );
      _looked = true;
      for (InternetAddress address in found) {
        if (_known.add(address.address)) _waiting.add(address);
      }
    } on Object catch (error) {
      _lookupError ??= error;
    }
    _lookups--;
    if (_over) return;
    if (_lookups == 0 || _next == null || !_next!.isActive) _dialNext();
  }

  void _dialNext() {
    _next?.cancel();
    while (!_over && _waiting.isNotEmpty) {
      InternetAddress address = _waiting.removeFirst();
      if (!_dial(address)) continue;
      _next = Timer(
        Duration(milliseconds: address.isLoopback ? 25 : 250),
        _dialNext,
      );
      return;
    }
    if (_over || _lookups > 0 || _connecting.isNotEmpty) return;
    if (!_looked) _error ??= _lookupError;
    _fail();
  }

  void _fail() {
    _over = true;
    _result.completeError(
      _error ?? SocketException('Connection failed', port: _port),
      _caller,
    );
  }

  /// False: it failed at once.
  bool _dial(InternetAddress address) {
    try {
      InternetAddress? source = _sourceFor(address);
      NativeSocket socket = NativeSocket.connect(
        address,
        _port,
        source,
        _sourcePort,
      );
      _connecting.add(socket);
      socket
        ..events = _Attempt(this, socket)
        ..setListening(read: false, write: true);
      return true;
    } on OSError catch (error) {
      bool bind = _source != null && _bindErrors.contains(error.errorCode);
      _error = SocketException(
        bind ? 'Bind failed' : 'Connection failed',
        osError: error,
        address: bind ? _source : address,
        port: bind ? null : _port,
      );
    } on SocketException catch (error) {
      _error = error;
    }
    return false;
  }

  /// EADDRINUSE, EADDRNOTAVAIL and EINVAL
  static final Set<int> _bindErrors = c.isWindows
      ? <int>{10048, 10049, 10022}
      : c.isMac
      ? <int>{48, 49, 22}
      : <int>{98, 99, 22};

  InternetAddress? _sourceFor(InternetAddress address) {
    InternetAddress? source = _source;
    bool unix = address.type == InternetAddressType.unix;
    if (source == null) {
      if (unix || _sourcePort == 0) return null;
      return address.type == InternetAddressType.IPv4
          ? InternetAddress.anyIPv4
          : InternetAddress.anyIPv6;
    }
    if (unix == (source.type == InternetAddressType.unix)) return source;
    String types = unix
        ? '${InternetAddressType.unix}'
        : '${InternetAddressType.IPv4} or ${InternetAddressType.IPv6}';
    throw SocketException(
      'Address family not supported by protocol family, sourceAddress.type '
      'must be $types but was ${source.type}',
      address: address,
    );
  }

  void _connected(NativeSocket socket) {
    _connecting.remove(socket);
    socket
      ..events = null
      ..setListening(read: false, write: false);
    _stop();
    _result.complete(socket);
  }

  void _failed(NativeSocket socket, Object error) {
    _connecting.remove(socket);
    socket.events = null;
    _error ??= error;
    _dialNext();
  }

  void _stop() {
    _over = true;
    _next?.cancel();
    _lookupIPv6?.cancel();
    for (NativeSocket socket in _connecting) {
      socket.events = null;
      unawaited(socket.close());
    }
    _connecting.clear();
  }

  /// Stops the connect. After its end, nothing occurs.
  void cancel() {
    if (_over) return;
    _stop();
    _error ??= SocketException(
      'Connection attempt cancelled, host: $_host, port: $_port',
    );
    _fail();
  }

  /// [host]: as the caller gave it
  Never _timedOut(Object? host) {
    cancel();
    throw SocketException(
      'Connection timed out, host: $host, port: $_port',
      // ETIMEDOUT of Linux, WSAETIMEDOUT
      osError: OSError('Connection timed out', c.isWindows ? 10060 : 110),
    );
  }
}

/// One socket of a [Dialer]: its first event says if it is up.
final class _Attempt implements SocketEvents {
  _Attempt(this._dialer, this._socket);

  final Dialer _dialer;
  final NativeSocket _socket;

  @override
  void onWrite() => _dialer._connected(_socket);

  @override
  void onError(Object error, StackTrace? stack) =>
      _dialer._failed(_socket, error);

  @override
  void onRead() {}

  @override
  void onReadClosed() {}

  @override
  void onDestroyed() {}
}
