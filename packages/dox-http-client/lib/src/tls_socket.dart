import 'dart:ffi';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/tls.dart';

/// What a caller gets when [Tls.hasLibrary] is false.
UnsupportedError noTls() => UnsupportedError(
  'dox_http_client: https:// needs the TLS library of the package dox_io, and '
  'its build hook has none for this platform. Build it with '
  'tool/build_tls.sh (Windows: tool/build_tls.ps1) of dox_io and set the '
  '`lib_path` user define of dox_io in pubspec.yaml.',
);

/// The results of the calls of [TlsSocket] that give no bytes.
abstract final class TlsResult {
  /// the server closed TLS: the end of the data
  static const int closed = 0;

  /// the socket must be ready first
  static const int wait = -1;

  /// the connection ended with no close of TLS
  static const int cut = -2;

  /// the socket failed
  static const int broken = -3;

  /// a bad certificate, a bad record or an alert of the server
  static const int failed = -4;

  /// the socket failed before one byte went out
  static const int unreached = -5;
}

/// [Tls] on one connected socket. No byte of a request goes out before
/// [handshake] checked the certificate.
///
/// All connections of the isolate use one output (see [Tls]), so each call
/// here takes what it made. Only the end of [handshake] leaves bytes there.
final class TlsSocket {
  TlsSocket(this._fd, this._tls);

  final int _fd;
  final Tls _tls;

  /// Trusts the roots of Mozilla and the certificates in [pem]. A
  /// [TlsException]: [pem] has text that is not certificates. With [http2] the
  /// server can choose HTTP/2.
  static TlsContext context(Uint8List pem, {required bool http2}) {
    TlsContext context = TlsContext();
    try {
      // first: the roots alone are shared by all clients of the process
      if (pem.isNotEmpty) context.trust(pem);
      return context
        ..trustBundled()
        ..strict()
        ..setAlpn(
          TlsContext.encodeAlpn(<String>[if (http2) 'h2', 'http/1.1']),
          server: false,
        );
    } on Object {
      context.close();
      rethrow;
    }
  }

  // ---- the socket ----

  /// one read takes at most this many bytes from the socket
  static const int _readMax = 256 * 1024;

  /// One write encrypts at most this many bytes, in steps: a slow socket does
  /// not get all of a big body as records that wait here.
  static const int _writeMax = 1024 * 1024;
  static const int _step = 64 * 1024;

  static final Uint8List _none = Uint8List(0);

  /// records that the last [read] or [handshake] did not use, from [_heldAt]
  Uint8List? _held;
  int _heldAt = 0;

  /// the records that the socket did not take yet
  Uint8List _rest = _none;
  int _restAt = 0;

  /// [_rest] is the end of the handshake: it goes out with the first data.
  bool _corked = false;
  bool _started = false;
  bool _sentAny = false;

  /// A send failed. What the server sent before can still be read.
  bool _mute = false;

  /// Bytes that it took wait for the socket.
  bool get waits => _restAt < _rest.length;

  /// The count, or a [TlsResult].
  int _recv(Uint8List raw) {
    while (true) {
      int n = c.recv(_fd, raw, raw.length);
      if (n > 0) return n;
      if (n == 0) return TlsResult.cut;
      int error = c.errno();
      if (error == c.eIntr) continue;
      return error == c.eAgain ? TlsResult.wait : TlsResult.broken;
    }
  }

  /// Sends the records of the last TLS call. What the socket does not take
  /// waits in [_rest]. False: the socket failed.
  bool _flush() {
    int n = Tls.outLength;
    if (n == 0) return true;
    Pointer<Uint8> data = Tls.outData;
    int at = 0;
    bool ok = true;
    while (at < n && !waits) {
      int size = n - at;
      // see sendPart
      if (c.isWindows && size > _step) size = _step;
      int sent = c.sendNative(_fd, data + at, size);
      if (sent >= 0) {
        at += sent;
        _sentAny = true;
        continue;
      }
      int error = c.errno();
      if (error == c.eIntr) continue;
      ok = error == c.eAgain;
      break;
    }
    if (ok && at < n) _keep(at);
    Tls.outClear();
    return ok;
  }

  /// The records of the last TLS call, from [at] on, go behind [_rest].
  void _keep(int at) {
    Uint8List out = Tls.outBytes;
    int live = _rest.length - _restAt;
    _rest = Uint8List(live + out.length - at)
      ..setRange(0, live, _rest, _restAt)
      ..setRange(live, live + out.length - at, out, at);
    _restAt = 0;
  }

  /// Sends [_rest]. False: the socket failed.
  bool _sendRest() {
    while (waits) {
      int sent = c.sendPart(_fd, Uint8List.sublistView(_rest, _restAt));
      if (sent >= 0) {
        _restAt += sent;
        _sentAny = true;
        continue;
      }
      int error = c.errno();
      if (error == c.eIntr) continue;
      return error == c.eAgain;
    }
    // an idle connection holds no buffer
    _rest = _none;
    _restAt = 0;
    return true;
  }

  // ---- TLS ----

  /// In the result of [handshake]: the server chose HTTP/2, and bytes came
  /// after the handshake (no event says it).
  static const int h2 = 2;
  static const int held = 4;
  static const int _done = 1;

  /// Over 0 when it is done and the certificate is good, else a [TlsResult].
  /// [raw] is for the records, only during the call.
  ///
  /// The last records of the handshake go out with the first [write]. With no
  /// [h2], that must be the next TLS call of the isolate.
  int handshake(Uint8List raw) {
    if (!_sendRest()) return _lost;
    int n = 0;
    while (true) {
      // the first message needs nothing of the server
      if (_started) {
        n = _recv(raw);
        if (n < 0) return n == TlsResult.broken ? _lost : n;
      }
      _started = true;
      int result = _tls.handshake(raw, 0, n);
      if (result > 0) return _shaken(raw, n);
      // also the alert that says why it failed
      bool sent = _flush();
      if (result == Tls.closed) return TlsResult.cut;
      if (result != Tls.wait) return TlsResult.failed;
      if (!sent) return _lost;
      // a read that is not full emptied the socket
      if (n < raw.length) return TlsResult.wait;
    }
  }

  int get _lost => _sentAny ? TlsResult.broken : TlsResult.unreached;

  int _shaken(Uint8List raw, int n) {
    int result = _done;
    if (Tls.used < n) {
      _held = raw.sublist(Tls.used, n);
      result |= held;
    }
    if (_tls.alpn == 'h2') {
      result |= h2;
      // other connections can have a turn before the first frames go out
      if (Tls.outLength > 0) {
        _keep(0);
        _corked = true;
        Tls.outClear();
      }
    }
    return result;
  }

  /// The last [read] has more to give, and no event of the socket says it.
  bool more = false;

  /// Reads into buf[from, from + n): the count, or a [TlsResult]. [raw] is for
  /// the records, only during the call. See [more].
  int read(Uint8List raw, Uint8List buf, int from, int n) {
    int got = 0;
    int result = TlsResult.wait;
    int budget = _readMax;
    // TLS can have more with no new record
    bool look = more;
    while (got < n) {
      Uint8List? held = _held;
      Uint8List records = held ?? raw;
      int at = 0, end = 0;
      if (held != null) {
        at = _heldAt;
        end = held.length;
      } else if (!look) {
        if (budget <= 0) break;
        end = _recv(raw);
        if (end < 0) {
          result = end;
          break;
        }
        // a read that is not full emptied the socket
        budget = end < raw.length ? 0 : budget - end;
      }
      int start = from + got;
      int size = _tls.read(
        records,
        at,
        end,
        start == 0 ? buf : Uint8List.sublistView(buf, start),
        n - got,
      );
      at += Tls.used;
      look = Tls.more;
      // the answer to a key update, or an alert
      if (!_flush()) _mute = true;
      if (at == end) {
        _held = null;
      } else if (held != null) {
        _heldAt = at;
      } else {
        _held = raw.sublist(at, end);
        _heldAt = 0;
      }
      if (size > 0) {
        got += size;
      } else if (size != Tls.wait) {
        result = size == Tls.closed ? TlsResult.closed : TlsResult.failed;
        break;
      }
    }
    if (!_corked && !_sendRest()) _mute = true;
    if (got == 0) {
      more = false;
      // with a failed send, no more comes than what is there
      return result == TlsResult.wait && _mute ? TlsResult.broken : result;
    }
    // an end or an error comes again at the next call
    more = got == n ? look : result != TlsResult.wait;
    return got;
  }

  /// Encrypts and sends bytes of data[from, to): the count it took, or a
  /// [TlsResult]. It takes none while [waits].
  int write(Uint8List data, int from, int to) {
    if (!_corked) {
      if (_mute || !_sendRest()) {
        _mute = true;
        return TlsResult.broken;
      }
      if (waits) return 0;
    }
    int at = from;
    while (at < to && at - from < _writeMax) {
      int end = to - at > _step ? at + _step : to;
      bool ok = _tls.write(
        at == 0 && end == data.length
            ? data
            : Uint8List.sublistView(data, at, end),
      );
      if (!ok) {
        Tls.outClear();
        return TlsResult.failed;
      }
      at = end;
      if (_corked) {
        _corked = false;
        _keep(0);
        Tls.outClear();
        ok = _sendRest();
      } else {
        ok = _flush();
      }
      // the next call says so
      if (!ok) _mute = true;
      if (!ok || waits) break;
    }
    return at - from;
  }

  void close() => _tls.close();
}
