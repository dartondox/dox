part of 'connection.dart';

/// TLS on a connection of an HTTPS port: the handshake, the read of
/// records and their decrypt, the encrypt of the answers, and the
/// encrypted bytes that wait for the socket. BoringSSL does the work
/// (see [Tls]).
///
/// A mixin: its fields stay in the connection object (see [OutBuffer]).
mixin TlsChannel on OutBuffer {
  // what TLS uses of the connection
  int get fd;
  bool get destroyed;
  H2Session? get h2;
  bool get _lingering;
  set lastActive(int value);
  set _blocked(bool value);
  void destroy();
  void _eof();
  bool _dropped(int n);
  void _take(Uint8List buf, int n);
  bool _wantRead();

  /// the BoringSSL connection of an HTTPS port, else nullptr
  Pointer<Void> ssl = nullptr;

  /// the TLS handshake is not done yet
  bool shaking = false;

  /// handshake flights the server sent, and whether a step to come can
  /// still be costly (the certificate signature, an RSA decrypt)
  int _flights = 0;
  bool _costly = true;

  /// a handshake whose next step can be costly: the server rations those
  /// per tick (see [DoxHttpServer.tlsHandshakesPerTick])
  bool get greeting => shaking && _costly;

  /// [read] for TLS: one recv of records, then all of them decrypted (the
  /// in BIO of the isolate must be empty when this returns)
  void _readTls() {
    Uint8List raw = server.tlsIn;
    Uint8List buf = server.readBuffer;
    try {
      for (int turn = 0; turn < 4 && !destroyed; turn++) {
        int n = c.recv(fd, raw, raw.length);
        if (n < 0) {
          int err = c.errno();
          if (err == c.eAgain) return;
          if (err == c.eIntr) continue;
          return destroy();
        }
        if (n == 0) return _eof();
        // HTTP/2 counts whole frames only (see H2Session.parse)
        if (h2 == null) lastActive = server.now;
        if (_lingering && !_dropped(n)) return;
        Tls.feed(raw, n);
        if (shaking) {
          int rc = Tls.handshake(ssl);
          // each step that may be costly and answered uses one unit
          if (_costly && Tls.outLength > 0) {
            server.handshakeBudget--;
            _costly = Tls.costlyAhead(ssl, ++_flights);
          }
          _tlsFlush();
          if (destroyed) return;
          if (rc != 1 && rc != Tls.wait) return destroy();
          if (rc == Tls.wait) continue;
          shaking = false;
        }
        while (!destroyed) {
          int got = Tls.read(ssl, buf, buf.length);
          if (got == Tls.wait) break;
          if (got <= 0) {
            _tlsFlush();
            return got == Tls.closed ? _eof() : destroy();
          }
          if (!_lingering) _take(buf, got);
        }
        // a key update or a ticket may want an answer
        _tlsFlush();
        if (!_wantRead() || n < raw.length) return;
      }
    } finally {
      Tls.dropIn();
    }
  }

  /// encrypted bytes not sent yet (the socket was full): they go before
  /// any new record
  Uint8List _cipher = Connection._none;
  int _cipherStart = 0;
  int _cipherEnd = 0;

  /// Sends the records in the out BIO of the isolate (it is empty after).
  /// What the socket does not take waits in [_cipher].
  void _tlsFlush() {
    int n = Tls.outLength;
    if (n == 0) return;
    Pointer<Uint8> data = Tls.outData;
    int at = 0;
    bool failed = false;
    if (_cipherEnd == _cipherStart) {
      while (at < n) {
        int sent = c.sendNative(fd, data + at, n - at);
        if (sent < 0) {
          int err = c.errno();
          if (err == c.eIntr) continue;
          if (err != c.eAgain) failed = true;
          break;
        }
        at += sent;
        lastActive = server.now;
      }
    }
    if (!failed && at < n) {
      _blocked = true;
      _keepCipher(data.asTypedList(n), at, n);
    }
    Tls.outClear(); // the BIO must be empty for the next connection
    if (failed) destroy();
  }

  void _keepCipher(Uint8List src, int from, int to) {
    int n = to - from;
    if (_cipher.isEmpty) _cipher = server.takeBuffer();
    if (_cipherEnd + n > _cipher.length) {
      int live = _cipherEnd - _cipherStart;
      Uint8List grown = live + n > _cipher.length
          ? server.grownBuffer(_cipher.length, live + n)
          : _cipher;
      grown.setRange(0, live, _cipher, _cipherStart);
      if (!identical(grown, _cipher)) server.giveBuffer(_cipher);
      _cipher = grown;
      _cipherStart = 0;
      _cipherEnd = live;
    }
    _cipher.setRange(_cipherEnd, _cipherEnd + n, src, from);
    _cipherEnd += n;
  }

  /// sends [_cipher]: true when it is all out
  bool _sendCipher() {
    while (_cipherEnd > _cipherStart) {
      int n = c.send(
        fd,
        Uint8List.sublistView(_cipher, _cipherStart, _cipherEnd),
      );
      if (n < 0) {
        int err = c.errno();
        if (err == c.eIntr) continue;
        if (err == c.eAgain) {
          _blocked = true;
          return false;
        }
        destroy();
        return false;
      }
      _cipherStart += n;
      lastActive = server.now;
    }
    _cipherStart = _cipherEnd = 0;
    if (_cipher.isNotEmpty) {
      server.giveBuffer(_cipher);
      _cipher = Connection._none;
    }
    return true;
  }

  /// Encrypts [bytes] and sends the records: false when the connection
  /// failed or the socket is full (the rest waits in [_cipher]).
  bool _tlsWrite(Uint8List bytes) {
    if (!Tls.write(ssl, bytes)) {
      _tlsFlush();
      destroy();
      return false;
    }
    _tlsFlush();
    return !destroyed && _cipherEnd == _cipherStart;
  }
}
