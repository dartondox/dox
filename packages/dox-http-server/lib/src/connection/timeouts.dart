part of 'connection.dart';

/// When a connection reads, and when it ends: the read interest (a
/// connection that must not read gives no read events), the lingering
/// close after an error answer, and the timeouts that the server checks
/// once a second (idle, a body that stalls or is too slow, a write that
/// makes no progress).
///
/// A mixin: its fields stay in the connection object (see [OutBuffer]).
mixin Timeouts
    on OutBuffer, BodyReader, TlsChannel, FileAnswer, AnswerWriter, HeadParser {
  // what the timeouts use of the connection (more comes with the
  // mixins above)
  int get lastActive;
  int get _wroteAt;
  bool get _blocked;

  int _lingerStart = 0;
  @override
  bool _lingering = false;
  int _interest = c.epollIn;

  /// For the server: the number that the poller has for this socket (see
  /// `Poller.newUse`). An event with another one is of a closed connection
  /// that had the same fd.
  int pollUse = 0;

  /// All is sent and the connection must close: close the sending side,
  /// then read and drop what the client still sends, for a while.
  void _linger() {
    if (_readClosed || server.lingering >= lingerSlots) return destroy();
    _lingering = true;
    server.lingering++;
    _lingerStart = server.now;
    // the body is done: its count now counts the dropped bytes
    _bodyTotal = 0;
    _releasePending();
    Tls? tls = this.tls;
    if (tls != null) {
      tls.shutdown();
      _tlsFlush();
      if (destroyed) return;
    }
    c.shutdownWrite(fd);
  }

  /// While lingering: counts [n] dropped bytes; false (and the connection
  /// is closed) past the cap of [lingerMax].
  @override
  bool _dropped(int n) {
    _bodyTotal += n;
    int cap = _bodyLimit > lingerMax ? _bodyLimit : lingerMax;
    if (_bodyTotal <= cap ||
        (_bodyLeft <= 4 * cap && _bodyTotal <= _bodyLeft)) {
      return true;
    }
    destroy();
    return false;
  }

  /// The body came slower than `minBodyRate` on average, once the grace
  /// time is over. Only the time while the server read counts: a paused
  /// body or a full out buffer is not the client's fault.
  bool _tooSlow(int now) {
    int rate = server.minBodyRate;
    if (rate <= 0) return false;
    if (_wantRead() && !_waitsContinue) _rateMs += now - _rateAt;
    _rateAt = now;
    return _rateMs > server.minBodyGraceMs &&
        _bodyTotal * 1000 < rate * _rateMs;
  }

  @override
  bool _wantRead() {
    if (_readClosed) return false;
    if (_lingering) return true;
    if (_closeAfter && !_inBody) return false;
    DoxWebSocket? socket = ws;
    if (socket != null) return !socket.holding;
    DoxDetachedSocket? raw = detached;
    if (raw != null) return !raw.holding;
    if (unsent > outCap) return false;
    if (h2 != null) return true;
    DoxHttpRequest? req = _req;
    if (_inBody) return req == null || _collecting != null || req.wantsBody;
    if (req != null) return _pendingLen < maxPipelined;
    return true;
  }

  void _updateInterest() {
    // EPOLLOUT only once the socket was full: bytes that wait for the
    // flush microtask go out with no epoll_ctl at all
    int want = (_wantRead() ? c.epollIn : 0) | (_blocked ? c.epollOut : 0);
    if (want == _interest) return;
    // the read stops or starts in a body: count the time up to here with
    // the old state, so a resume just before the sweep does not count the
    // pause. `now` can be a second old after a pause, so read the clock.
    if (_inBody && (want ^ _interest) & c.epollIn != 0) {
      int t = server.clockMs;
      if (_interest & c.epollIn != 0 && !_waitsContinue) _rateMs += t - _rateAt;
      _rateAt = t;
    }
    _interest = want;
    server.modify(fd, want, pollUse);
  }

  /// Checks the timeouts, once a second.
  void sweep(int now) {
    if (destroyed) return;
    if (_lingering) {
      if (now - _lingerStart > lingerMs) destroy();
      return;
    }
    DoxWebSocket? socket = ws;
    if (socket != null) {
      // a write that makes no progress, or a close handshake that does
      // not finish: drop it
      // a frame that stopped half way (no byte for the idle timeout)
      // is dropped too; a quiet socket between frames stays, like dart:io
      if (unsent > 0 && now - _wroteAt > wsStallMs ||
          socket.closingSince > 0 && now - socket.closingSince > 5000 ||
          _pendingLen > 0 &&
              !socket.holding &&
              now - lastActive > server.idleMs) {
        destroy();
      }
      return;
    }
    // the app owns a detached socket: no timeout, like dart:io. After its
    // close, a client that does not read is dropped like an HTTP answer.
    DoxDetachedSocket? raw = detached;
    if (raw != null) {
      if (raw.isClosed && unsent > 0 && now - _wroteAt > server.idleMs) {
        destroy();
      }
      return;
    }
    // a write that makes no progress: the client does not read
    if (unsent > 0 || _fileFd >= 0) {
      if (now - _wroteAt > server.idleMs) {
        destroy();
      } else if (!_wantRead()) {
        // the server does not read while the answer waits for the client:
        // the body clocks wait too
        if (_inBody) {
          _bodyActive = now;
          _rateAt = now;
        }
        h2?.readPaused(now);
      }
      return;
    }
    H2Session? session = h2;
    if (session != null) {
      // no whole SETTINGS within the idle timeout from the accept
      if (_headStart >= 0 && now - _headStart > server.idleMs) {
        return destroy();
      }
      session.sweep(now);
      // GOAWAY first (RFC 9113 9.1), so the client does not send a request
      // into a closing socket; the close follows the send
      if (session.isEmpty && now - lastActive > server.idleMs) {
        session.goAway();
      }
      return;
    }
    if (_inBody) {
      if (now - _bodyActive > server.bodyMs) {
        _bodyFailed(HttpStatus.requestTimeout, 'body timeout');
        _dirty();
      } else if (_tooSlow(now)) {
        _bodyFailed(HttpStatus.requestTimeout, 'body too slow');
        _dirty();
      }
      return;
    }
    if (_req != null) {
      // a half-closed client waits at most the idle timeout
      if (_readClosed && now - lastActive > server.idleMs) destroy();
      return;
    }
    if (_headStart >= 0 && now - _headStart > server.idleMs) return destroy();
    if (now - lastActive > server.idleMs) destroy();
  }
}
