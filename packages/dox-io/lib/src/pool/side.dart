/// A connection of the keeper itself, to stop a query of another one.
library;

import 'dart:async';
import 'dart:io' show InternetAddress, InternetAddressType, TlsException;
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/poller.dart';
import 'package:dox_io/src/pool/driver.dart';
import 'package:dox_io/src/pool/secure.dart';
import 'package:dox_io/src/pool/ssl.dart';
import 'package:dox_io/tls.dart';

/// One more connection to the server of a [StopJob]: it is in no pool. Each
/// failure is a [Broken]. The one that opened it must [close] it.
// ponytail: it looks at its socket each ms, as the keeper has no loop over
// sockets. Stops are rare, and take a few round trips.
final class SideConnection {
  SideConnection._(this._job);

  final StopJob _job;
  final Stopwatch _time = Stopwatch()..start();
  int _fd = -1;
  Secure? _tls;

  static final Uint8List _buffer = Uint8List(1 << 14);

  /// See [StopJob.connect].
  static Future<SideConnection> open(StopJob job) async {
    SideConnection side = SideConnection._(job);
    try {
      await side._connect();
    } on Object catch (e) {
      side.close();
      throw e is Broken ? e : side._connectError(e);
    }
    return side;
  }

  Broken _connectError(Object why) =>
      Broken(_job.driver.error(_job.settings.connectError(why)));

  Future<void> _connect() async {
    PoolSettings settings = _job.settings;
    bool isPath = settings.unixPath != null;
    InternetAddress to = InternetAddress(
      _job.address,
      type: isPath ? InternetAddressType.unix : null,
    );
    int fd = _fd = isPath
        ? c.streamSocket(c.afUnix)
        : c.dialSocket(to.rawAddress);
    if (fd < 0) throw _connectError(c.errorText(c.errno()));
    int error = c.connectTo(fd, c.SocketAddress.encode(to, settings.port));
    if (error != 0) throw _connectError(c.errorText(error));
    // Windows says only with an event that a connect is done
    Poller? poller = c.isWindows ? Poller() : null;
    try {
      poller?.set(fd, c.epollOut, add: true, use: 0);
      while (true) {
        int events = 0;
        if (poller != null && poller.waitNow() > 0) events = poller.eventsAt(0);
        error = c.socketError(fd);
        int up = error != 0 ? -1 : c.dialState(fd, events);
        if (up > 0) break;
        if (up < 0) {
          throw _connectError(
            error != 0 ? c.errorText(error) : 'the connect failed',
          );
        }
        await _wait();
      }
    } finally {
      if (poller != null) {
        poller.remove(fd);
        // [Poller.close] leaves the event of Windows to the helper of a waker,
        // and this one has none
        c.close(poller.fd);
      }
    }
  }

  void _checkTime() {
    if (_time.elapsed >= _job.limit) throw _connectError('no answer in time');
  }

  Future<void> _wait() {
    _checkTime();
    return Future<void>.delayed(const Duration(milliseconds: 1));
  }

  /// Does the TLS handshake, with the checks of the pool.
  Future<void> secure() async {
    PoolSettings settings = _job.settings;
    Ssl? shared = _job.ssl;
    // the pool can close while this one connects
    if (shared != null && shared.isClosed) shared = null;
    try {
      Ssl ssl = shared ?? Ssl(_job.driver, settings);
      Secure secure;
      try {
        secure = _tls = Secure(_job.driver, ssl.connect(), _fd);
      } finally {
        if (shared == null) ssl.close();
      }
      Tls tls = secure.tls;
      while (true) {
        switch (secure.shake()) {
          case Tls.wait:
            secure.send();
            await _wait();
          case Tls.ask when !settings.checksTls:
            tls.accept(true);
            secure.judged();
          case Tls.ask:
            throw TlsException(Secure.why(tls.verifyError, 'bad certificate'));
          case Tls.evaluate:
            int error = await tls.evaluated();
            _checkTime();
            if (error != 0) {
              throw TlsException(Secure.why(error, 'bad certificate'));
            }
            tls.judge(0);
            secure.judged();
          case Tls.closed:
            throw const TlsException('connection closed');
          case Tls.failed:
            throw TlsException(
              Secure.why(tls.verifyError, tls.failure.message),
            );
          default:
            return;
        }
      }
    } on Broken {
      rethrow;
    } on Object catch (e) {
      Object why = e is TlsException ? Ssl.textOf(e) : e;
      throw Broken(_job.driver.error(settings.tlsError(why)));
    }
  }

  /// Sends all of [data].
  Future<void> send(Uint8List data) async {
    Secure? tls = _tls;
    if (tls != null) {
      tls.write(data);
      while (!tls.send()) {
        await _wait();
      }
      return;
    }
    for (int at = 0; at < data.length;) {
      int count = c.sendPartAt(_fd, data, at, data.length - at);
      if (count >= 0) {
        at += count;
        continue;
      }
      int error = c.errno();
      if (!c.isWait(error)) throw Broken(_job.driver.talkError(error));
      await _wait();
    }
  }

  /// The next bytes of the server, at least one.
  Future<Uint8List> receive() async {
    while (true) {
      // also for a server that sends without an end
      _checkTime();
      int count =
          _tls?.recv(_buffer, _buffer.length) ??
          c.recv(_fd, _buffer, _buffer.length);
      if (count > 0) return _buffer.sublist(0, count);
      if (count == 0) {
        throw Broken(_job.driver.hungUp());
      }
      if (count != Secure.wait) {
        int error = c.errno();
        if (!c.isWait(error)) throw Broken(_job.driver.talkError(error));
      }
      await _wait();
    }
  }

  void close() {
    _tls?.tls.close();
    _tls = null;
    if (_fd >= 0) c.closeSocket(_fd);
    _fd = -1;
  }
}
