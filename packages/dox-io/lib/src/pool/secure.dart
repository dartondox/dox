/// TLS on the socket of one connection.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/src/pool/driver.dart';
import 'package:dox_io/tls.dart';

/// TLS on the socket of one connection.
///
/// All connections of the isolate share the output of [Tls], so each method
/// here takes what its call made.
final class Secure {
  Secure(this._driver, this.tls, this._fd);

  final PoolDriver _driver;

  /// Only lent: the keeper owns it, and lends it again after the [Tls.close]
  /// here.
  final Tls tls;
  final int _fd;

  /// In place of a count: nothing to read now.
  static const int wait = -2;

  static final Uint8List _raw = Uint8List(1 << 16);
  static final Uint8List _none = Uint8List(0);

  /// records that the last call did not use, from [_heldAt]
  Uint8List _held = _none;
  int _heldAt = 0;
  bool _more = false;

  /// records that the socket did not take yet, from [_restAt]
  Uint8List _rest = _none;
  int _restAt = 0;

  /// the next step of the handshake needs nothing of the server
  bool _free = true;

  // Why a certificate is bad: the numbers of X509_V_ERR in BoringSSL.
  static const Set<int> _unknown = <int>{2, 18, 19, 20, 21, 27};
  static const Set<int> _otherName = <int>{62, 64};

  /// Why a handshake failed. [error]: of the certificate, 0 for none.
  static String why(int error, String text) {
    String? reason = switch (error) {
      9 => 'NotValidYet',
      10 => 'Expired',
      _ when _unknown.contains(error) => 'UnknownIssuer',
      _ when _otherName.contains(error) => 'NotValidForName',
      _ => null,
    };
    return reason == null ? text.trim() : 'invalid peer certificate: $reason';
  }

  /// Nothing is on the way, here and in [tls]: another isolate can go on.
  bool get isIdle => !pending && !_waits && tls.idle;

  /// There is more to [recv], and no event of the socket says it.
  bool get pending => _more || _heldAt < _held.length;

  bool get _waits => _restAt < _rest.length;

  /// Goes on with the handshake: 1 when it is done, or a result of [Tls].
  /// [Tls.closed]: also the end of the socket.
  int shake() {
    while (true) {
      Uint8List raw = _held;
      int from = _heldAt;
      int to = raw.length;
      if (from == to && !_free) {
        raw = _raw;
        from = 0;
        to = c.recv(_fd, raw, raw.length);
        if (to == 0) return Tls.closed;
        if (to < 0) {
          int error = c.errno();
          if (c.isWait(error)) return Tls.wait;
          throw Broken(_driver.talkError(error));
        }
      }
      _free = false;
      int result = tls.handshake(raw, from, to);
      _keep(raw, from + Tls.used, to);
      _take();
      if (result != Tls.wait) return result;
      // it takes all records before it wants more
      if (pending) _driver.badMessage();
    }
  }

  /// After [Tls.ask] and [Tls.evaluate] the next [shake] goes on by itself.
  void judged() => _free = true;

  /// Reads into [buf], at most [n] bytes: the count, 0 at the end, -1 for an
  /// error of the socket, or [wait].
  int recv(Uint8List buf, int n) {
    Uint8List raw = _held;
    int from = _heldAt;
    int to = raw.length;
    if (!pending) {
      raw = _raw;
      from = 0;
      to = c.recv(_fd, raw, raw.length);
      if (to <= 0) return to;
    }
    int count = tls.read(raw, from, to, buf, n);
    _more = Tls.more;
    _keep(raw, from + Tls.used, to);
    // eg. the answer to a key update
    _take();
    if (count > 0) return count;
    if (count == Tls.wait) return wait;
    if (count == Tls.closed) return 0;
    throw Broken(_driver.error('TLS error: ${tls.failure.message.trim()}'));
  }

  /// Encrypts all of [data] and sends what the socket takes, see [send].
  void write(Uint8List data) {
    if (!tls.write(data)) {
      Tls.outClear();
      throw Broken(_driver.error('TLS error: ${tls.failure.message.trim()}'));
    }
    _take();
  }

  /// Sends the records that wait. False: the socket is full.
  bool send() {
    while (_waits) {
      int count = c.sendPartAt(_fd, _rest, _restAt, _rest.length - _restAt);
      if (count < 0) {
        int error = c.errno();
        if (c.isWait(error)) return false;
        throw Broken(_driver.talkError(error));
      }
      _restAt += count;
    }
    _rest = _none;
    _restAt = 0;
    return true;
  }

  void _keep(Uint8List raw, int at, int end) {
    if (at == end) {
      _held = _none;
      _heldAt = 0;
    } else if (identical(raw, _held)) {
      _heldAt = at;
    } else {
      _held = raw.sublist(at, end);
      _heldAt = 0;
    }
  }

  /// Takes the output of the last call: to the socket, or behind [_rest]. An
  /// error comes again at the next [send].
  void _take() {
    int size = Tls.outLength;
    if (size == 0) return;
    int sent = _waits ? 0 : max(0, c.sendNative(_fd, Tls.outData, size));
    if (sent < size) {
      int live = _rest.length - _restAt;
      _rest = Uint8List(live + size - sent)
        ..setRange(0, live, _rest, _restAt)
        ..setRange(live, live + size - sent, Tls.outBytes, sent);
      _restAt = 0;
    }
    Tls.outClear();
  }
}
