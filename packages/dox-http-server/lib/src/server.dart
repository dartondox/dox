import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' show malloc;

import 'package:dox_http_server/src/connection.dart';
import 'package:dox_http_server/src/headers.dart';
import 'package:dox_http_server/src/libc.dart' as c;
import 'package:dox_http_server/src/request.dart';
import 'package:dox_http_server/src/tls.dart';
import 'package:dox_http_server/src/uring.dart';
import 'package:dox_http_server/src/waker.dart';

/// HTTP/1.1 server in pure Dart on Linux epoll (libc through dart:ffi).
/// It has the `dart:io` [HttpServer] API.
///
/// The isolate's own thread does all socket work: an epoll_wait with a
/// timeout of 0, accept, recv and send, all non-blocking leaf calls on
/// Dart memory. A waker isolate sleeps in a blocking epoll_wait and posts
/// one message when a socket is ready while this isolate is idle (see
/// [Waker]). Answers made later (after an await) go out in one flush
/// microtask per turn of the event loop.
///
/// With `tls` the port speaks HTTPS only: BoringSSL through dart:ffi (see
/// [DartTlsOptions]).
class DartHttpServer extends Stream<HttpRequest> implements HttpServer {
  DartHttpServer._(
    this._listenFd,
    this._epfd,
    this.port,
    this.address, {
    required this.maxBodySize,
    required this.maxMultipartSize,
    required Duration bodyTimeout,
    required this._idleTimeout,
    required this.maxConnections,
  }) : bodyMs = bodyTimeout.inMilliseconds {
    _waker = Waker(_epfd, _tick);
  }

  /// Opens [port] with SO_REUSEPORT, so each isolate can bind its own
  /// server on the same port (the kernel spreads the connections). With
  /// no [address] it listens on all interfaces (IPv6 and IPv4).
  ///
  /// A body over [maxBodySize] (a `multipart/form-data` body over
  /// [maxMultipartSize]) gets 413. A client that sends no body bytes for
  /// [bodyTimeout] gets 408. A keep-alive connection with no new request
  /// for [idleTimeout] closes, and a request head must come whole in this
  /// time. With [maxConnections], the server stops accepting while it
  /// holds that many connections.
  ///
  /// With [tls], the port speaks HTTPS only (TLS 1.2 and 1.3, ALPN h2 when
  /// [http2] is on). A bad certificate or key file throws a
  /// [TlsException]. [reloadCertificate] reads the files again.
  ///
  /// Linux only: other systems throw an [UnsupportedError].
  static Future<DartHttpServer> bind(
    int port, {
    Object? address,
    int maxBodySize = 100 * 1024 * 1024,
    int? maxMultipartSize,
    Duration bodyTimeout = const Duration(seconds: 120),
    Duration idleTimeout = const Duration(seconds: 30),
    int? maxConnections,
    int backlog = 1024,
    DartTlsOptions? tls,
  }) async {
    if (!c.isLinux) {
      throw UnsupportedError(
        'dox_http_server runs on Linux only (it uses epoll). '
        'Use dox_http_native on ${Platform.operatingSystem}.',
      );
    }
    if (port < 0 || port > 65535) {
      throw ArgumentError.value(port, 'port', 'must be 0 to 65535');
    }
    if (maxConnections != null && maxConnections < 1) {
      throw ArgumentError.value(
        maxConnections,
        'maxConnections',
        'must be 1 or more',
      );
    }
    if (idleTimeout <= Duration.zero) {
      throw ArgumentError.value(
        idleTimeout,
        'idleTimeout',
        'must be more than zero',
      );
    }
    // the files first: a bad file opens no port
    Pointer<Uint8> flag = nullptr;
    TlsContext? context;
    Pointer<IntPtr> slot = nullptr;
    int pem = 0;
    if (tls != null) {
      // read the files like a reload: the other isolates of the process
      // with these files get the same certificate (see Tls.slot)
      Pointer<Int64> read = Tls.readFiles(tls);
      flag = malloc<Uint8>()..value = 0;
      try {
        context = Tls.context(tls, read, flag);
      } catch (_) {
        malloc.free(flag);
        malloc.free(read);
        rethrow;
      }
      slot = Tls.slot(tls);
      slot.value = pem = read.address;
    }
    InternetAddress? ip;
    try {
      ip = await _resolve(address);
    } catch (_) {
      context?.free();
      rethrow;
    }
    bool v4 = ip != null && ip.type == InternetAddressType.IPv4;
    int fd = c.socket(
      v4 ? c.afInet : c.afInet6,
      c.sockStream | c.sockNonBlock | c.sockCloExec,
      0,
    );
    if (fd < 0) {
      context?.free();
      throw _error('socket', ip, port);
    }
    Uint8List one = Uint8List(4)..[0] = 1;
    Uint8List addr = Uint8List(28);
    ByteData d = ByteData.sublistView(addr);
    try {
      _check(c.setsockopt(fd, c.solSocket, c.soReuseAddr, one.address, 4));
      _check(c.setsockopt(fd, c.solSocket, c.soReusePort, one.address, 4));
      int length;
      if (v4) {
        d.setUint16(0, c.afInet, Endian.host);
        d.setUint16(2, port);
        addr.setRange(4, 8, ip.rawAddress);
        length = 16;
      } else {
        // all interfaces, or IPv6: v4 clients come in too
        Uint8List zero = Uint8List(4);
        _check(c.setsockopt(fd, c.ipprotoIpv6, c.ipv6V6Only, zero.address, 4));
        d.setUint16(0, c.afInet6, Endian.host);
        d.setUint16(2, port);
        if (ip != null) addr.setRange(8, 24, ip.rawAddress);
        length = 28;
      }
      if (c.bind(fd, addr.address, length) < 0 || c.listen(fd, backlog) < 0) {
        throw _error('bind', ip, port);
      }
      Uint32List len = Uint32List(1)..[0] = 28;
      _check(c.getsockname(fd, addr.address, len.address));
    } catch (_) {
      c.close(fd);
      context?.free();
      rethrow;
    }
    int epfd = c.epollCreate1(c.sockCloExec);
    if (epfd < 0) {
      c.close(fd);
      context?.free();
      throw _error('epoll_create1', ip, port);
    }
    DartHttpServer server = DartHttpServer._(
      fd,
      epfd,
      d.getUint16(2),
      ip ?? InternetAddress.anyIPv6,
      maxBodySize: maxBodySize,
      maxMultipartSize: maxMultipartSize ?? maxBodySize,
      bodyTimeout: bodyTimeout,
      idleTimeout: idleTimeout,
      maxConnections: maxConnections,
    );
    server.tls = tls;
    server._tls = context;
    server._slot = slot;
    server._seen = pem;
    server._h2Flag = flag;
    server._ctl(c.epollCtlAdd, fd, c.epollIn);
    server._waker.arm();
    return server;
  }

  static void _check(int rc) {
    if (rc < 0) throw OSError('setsockopt failed', c.errno());
  }

  static SocketException _error(String call, InternetAddress? ip, int port) {
    int err = c.errno();
    return SocketException(
      'dox_http_server: $call failed',
      osError: OSError('', err),
      address: ip,
      port: port,
    );
  }

  static Future<InternetAddress?> _resolve(Object? address) async {
    if (address == null) return null;
    if (address is InternetAddress) return address;
    String host = address.toString();
    InternetAddress? ip = InternetAddress.tryParse(host);
    if (ip != null) return ip;
    List<InternetAddress> found = await InternetAddress.lookup(host);
    return found.first;
  }

  int _listenFd;
  final int _epfd;
  late final Waker _waker;

  final int maxBodySize;
  final int maxMultipartSize;
  final int? maxConnections;
  final int bodyMs;
  Duration _idleTimeout;

  /// the idle timeout in ms
  int get idleMs => _idleTimeout.inMilliseconds;

  @override
  final int port;

  @override
  final InternetAddress address;

  @override
  bool autoCompress = false;

  /// HTTP/2 on this port, next to HTTP/1.1. Off by default. Cleartext:
  /// h2c with prior knowledge, the client preface picks it. TLS: ALPN h2.
  bool get http2 => _http2;
  set http2(bool value) {
    _http2 = value;
    if (_h2Flag != nullptr) _h2Flag.value = value ? 1 : 0;
  }

  bool _http2 = false;

  /// the certificate files of an HTTPS port, else null
  DartTlsOptions? tls;
  TlsContext? _tls;

  /// the ALPN flag of the TLS contexts (1: h2). Never freed: a handshake
  /// may still read it after close. ponytail: one byte per bind.
  Pointer<Uint8> _h2Flag = nullptr;

  /// the PEM bytes of the files of [tls] in the process, and the ones
  /// this server has (see [Tls.slot])
  Pointer<IntPtr> _slot = nullptr;
  int _seen = 0;

  /// Reads the certificate and key files of [tls] again, eg. after a
  /// renewal. New connections get the new certificate, open ones keep
  /// theirs. A bad file throws a [TlsException] and keeps the old one.
  /// The servers of the other isolates of the process with the same files
  /// read them again before their next handshake.
  Future<void> reloadCertificate() async {
    DartTlsOptions? options = tls;
    if (options == null) {
      throw StateError('reloadCertificate: the server has no tls');
    }
    if (closing) throw StateError('reloadCertificate: the server is closed');
    Pointer<Int64> pem = Tls.readFiles(options);
    TlsContext fresh;
    try {
      fresh = Tls.context(options, pem, _h2Flag);
    } catch (_) {
      malloc.free(pem);
      rethrow;
    }
    _tls?.free();
    _tls = fresh;
    _slot.value = _seen = pem.address;
  }

  /// another isolate reloaded the certificate: load the same bytes
  void _catchUp() {
    _seen = _slot.value;
    TlsContext fresh = Tls.context(
      tls!,
      Pointer<Int64>.fromAddress(_seen),
      _h2Flag,
    );
    _tls?.free();
    _tls = fresh;
  }

  /// the read buffer of a file answer over TLS (no sendfile there)
  late final Uint8List fileBuffer = Uint8List(64 * 1024);

  /// TLS records from the socket (see Tls)
  late final Uint8List tlsIn = Uint8List(64 * 1024);

  /// HTTP/2 streams one connection may have open. More get REFUSED_STREAM.
  /// 1 to 2^31 - 1, else an [ArgumentError].
  int get maxConcurrentStreams => _maxStreams;
  set maxConcurrentStreams(int value) {
    if (value < 1 || value > 0x7fffffff) {
      throw ArgumentError.value(
        value,
        'maxConcurrentStreams',
        'must be 1 to 2^31 - 1',
      );
    }
    _maxStreams = value;
  }

  int _maxStreams = 250;

  /// HTTP/2 stream resets a client may cause at once (rapid reset, CVE
  /// 2023-44487): null is max(2 x [maxConcurrentStreams], 1000).
  int? http2ResetBurst;

  /// resets per second that come back to the [http2ResetBurst] bucket
  int http2ResetRate = 100;

  /// The gzip level of [autoCompress]: 1 (the default) to 12, like
  /// dox_http_native. Levels 10 to 12 need libdeflate (with zlib they are
  /// 9). See `Gzip` for the libraries.
  int get compressLevel => _compressLevel;
  set compressLevel(int value) {
    RangeError.checkValueInInterval(value, 1, 12, 'compressLevel');
    _compressLevel = value;
  }

  int _compressLevel = 1;

  @override
  Duration? get idleTimeout => _idleTimeout;

  @override
  set idleTimeout(Duration? value) {
    if (value != null && value > Duration.zero) _idleTimeout = value;
  }

  @override
  String? get serverHeader => _serverHeader;
  String? _serverHeader;

  @override
  set serverHeader(String? value) {
    _serverHeader = value == null ? null : checkHeaderValue(value);
  }

  @override
  set sessionTimeout(int timeout) {}

  /// same defaults as dart:io
  @override
  final DartHeaders defaultResponseHeaders = DartHeaders.empty()
    ..set(HttpHeaders.contentTypeHeader, 'text/plain; charset=utf-8')
    ..set('x-frame-options', 'SAMEORIGIN')
    ..set('x-content-type-options', 'nosniff')
    ..set('x-xss-protection', '1; mode=block');

  final StreamController<HttpRequest> _requests = StreamController<HttpRequest>(
    sync: true,
  );

  @override
  StreamSubscription<HttpRequest> listen(
    void Function(HttpRequest event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _requests.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  /// For a connection: a request is ready for the handler.
  void dispatch(DartRequest req) {
    _dispatched++;
    if (!_requests.isClosed) _requests.add(req);
  }

  // ---- clock ----

  final Stopwatch _clock = Stopwatch()..start();

  /// ms since the server started, read once per tick and flush: for idle
  /// times, where a few ms do not matter. One clock read per event costs
  /// 2% of the CPU.
  int now = 0;

  String? _date;
  int _dateAt = -1000;

  /// the `Date` header value, made at most once a second
  String get dateHeader {
    // the real clock: an answer can come long after the last tick
    int t = _clock.elapsedMilliseconds;
    if (t - _dateAt >= 1000 || _date == null) {
      _date = HttpDate.format(DateTime.now());
      _dateAt = t;
    }
    return _date!;
  }

  Map<String, List<String>>? _defaultsOf;
  Uint8List _defaultLines = Uint8List(0);

  /// The head lines of [lines], the map of [defaultResponseHeaders] that
  /// a response still shares. A change of the defaults makes a new map
  /// (they are shared), so the bytes are made again.
  Uint8List defaultLines(Map<String, List<String>> lines) {
    if (!identical(lines, _defaultsOf)) {
      StringBuffer sb = StringBuffer();
      lines.forEach((String name, List<String> values) {
        if (name == 'connection' || name == 'transfer-encoding') return;
        for (String value in values) {
          sb.write('$name: $value\r\n');
        }
      });
      _defaultLines = Uint8List.fromList(sb.toString().codeUnits);
      _defaultsOf = lines;
    }
    return _defaultLines;
  }

  Uint8List _dateLine = Uint8List(0);

  // ---- out buffers ----

  /// The size of a pooled out buffer: a head and a common body fit.
  static const int outSize = 16 * 1024;

  /// Out buffers of idle connections. Only a connection with unsent bytes
  /// holds one, so 4096 idle connections cost no memory.
  final List<Uint8List> _outPool = <Uint8List>[];

  /// [length] bytes of malloc memory, freed by the GC with the list. Off
  /// the Dart heap: the GC never copies it.
  static Uint8List nativeBytes(int length) => malloc
      .allocate<Uint8>(length)
      .asTypedList(length, finalizer: malloc.nativeFree);

  Uint8List takeBuffer() =>
      _outPool.isNotEmpty ? _outPool.removeLast() : nativeBytes(outSize);

  /// grown buffers (outSize << 1 .. 1 MiB) by size: a grown buffer that
  /// goes to the GC is external memory, and that runs a scavenge (HTTP/2
  /// DATA grew the out buffer each turn: 2000 scavenges a second)
  final Map<int, List<Uint8List>> _grownPool = <int, List<Uint8List>>{};

  /// A buffer of at least [n] bytes and more than [than]: outSize doubled.
  Uint8List grownBuffer(int than, int n) {
    int size = outSize;
    while (size <= than || size < n) {
      size *= 2;
    }
    List<Uint8List>? pool = _grownPool[size];
    if (pool != null && pool.isNotEmpty) return pool.removeLast();
    return nativeBytes(size);
  }

  /// ponytail: keeps at most 1024 (16 MB) plus 64 of each grown size up to
  /// 1 MiB; a bigger burst is freed by the GC
  void giveBuffer(Uint8List buffer) {
    int size = buffer.length;
    if (size == outSize) {
      if (_outPool.length < 1024) _outPool.add(buffer);
      return;
    }
    if (size > 1024 * 1024 || size & (size - 1) != 0) return;
    List<Uint8List> pool = _grownPool[size] ??= <Uint8List>[];
    if (pool.length < 64) pool.add(buffer);
  }

  String? _dateLineOf;

  /// `date: <value>\r\n` as bytes, made again when [dateHeader] changes
  Uint8List get dateLine {
    String d = dateHeader;
    if (!identical(d, _dateLineOf)) {
      _dateLineOf = d;
      _dateLine = Uint8List.fromList('date: $d\r\n'.codeUnits);
    }
    return _dateLine;
  }

  // ---- the event loop ----

  /// the socket fd -> connection
  final Map<int, Connection> _conns = <int, Connection>{};

  /// one recv buffer for all connections: bytes that are not parsed at
  /// once are copied to the connection
  final Uint8List readBuffer = Uint8List(64 * 1024);

  // ---- io_uring batching (experiment, DOX_IO_URING=1; see Uring) ----

  /// null: plain recv and send calls
  final Uring? _ring = Platform.environment['DOX_IO_URING'] == '1'
      ? Uring.open(_batch)
      : null;
  static const int _batch = 64;
  static const int _recvSize = 16 * 1024;

  /// the recv buffers of one tick: [_batch] slots of [_recvSize] bytes
  late final Uint8List _slab = nativeBytes(_batch * _recvSize);
  late final int _slabAt = c.nativeAddress(_slab);
  final List<Connection> _reading = <Connection>[];

  /// true while [_flush] runs: sends wait in the ring
  bool _sendBatch = false;
  final List<Connection> _sending = <Connection>[];

  /// For a connection in [_flush]: queue the send of its out buffer.
  /// false: send it now (no ring, or the ring is full).
  bool queueSend(Connection conn, int addr, int len) {
    Uring? ring = _ring;
    if (!_sendBatch || ring == null || ring.full) return false;
    ring.queue(Uring.opSend, conn.fd, addr, len, _sending.length);
    _sending.add(conn);
    return true;
  }

  /// the queued sends go now (a connection must change its out buffer)
  void sendQueued() {
    Uring? ring = _ring;
    if (ring == null || _sending.isEmpty) return;
    ring.submit(_sent);
    _sending.clear();
  }

  void _sent(int tag, int res) => _sending[tag].sendDone(res);

  void _readDone(int tag, int res) => _reading[tag].recvDone(
    Uint8List.sublistView(_slab, tag * _recvSize, tag * _recvSize + _recvSize),
    res,
  );

  static const int _maxEvents = 256;
  final Uint8List _events = Uint8List(_maxEvents * 16);
  final Uint8List _ctlEvent = Uint8List(16);
  bool _accepting = true;

  /// true once [close] was called
  bool closing = false;
  bool _closed = false;
  Completer<void>? _drained;
  Timer? _sweeper;

  void _ctl(int op, int fd, int events) {
    c.setEvent(_ctlEvent, events, fd);
    c.epollCtl(_epfd, op, fd, _ctlEvent.address);
  }

  /// For a connection: its epoll interest changed.
  void modify(int fd, int events) => _ctl(c.epollCtlMod, fd, events);

  /// One tick: the ready sockets, without waiting. When the batch was
  /// full there may be more: the next tick runs after the event loop had
  /// a turn (timers, ports). Else the waker is armed again.
  /// requests dispatched in this tick
  int _dispatched = 0;

  /// At most this many requests per tick (HTTP/2 brings many per read):
  /// the handlers' microtasks run before the next batch, so the live set
  /// stays small and dies young (no promotion to old space). The sockets
  /// not read yet stay ready (level triggered): the next tick takes them.
  /// (h2c, 256 connections x 100 streams: 317K req/s with no budget,
  /// 690K with one: no promotion, scavenges 15x shorter)
  static const int _tickBudget = 256;

  void _tick() {
    if (_closed) return;
    now = _clock.elapsedMilliseconds;
    _dispatched = 0;
    int n = c.epollWaitNow(_epfd, _events.address, _maxEvents, 0);
    ByteData d = ByteData.sublistView(_events);
    int size = c.eventSize;
    int at = c.eventDataAt;
    for (int i = 0; i < n; i++) {
      int events = d.getUint32(i * size, Endian.host);
      int fd = d.getInt32(i * size + at, Endian.host);
      if (fd == _listenFd) {
        _accept();
      } else {
        Connection? conn = _conns[fd];
        if (conn == null) continue;
        Uring? ring = _ring;
        if (ring != null &&
            events == c.epollIn &&
            conn.ssl == nullptr &&
            // h2 brings up to 100 requests a read: read one at a time, under
            // the tick budget
            conn.h2 == null &&
            !ring.full) {
          int i = _reading.length;
          ring.queue(Uring.opRecv, fd, _slabAt + i * _recvSize, _recvSize, i);
          _reading.add(conn);
        } else {
          conn.onEvents(events);
        }
      }
      if (_closed) return;
      if (_dispatched >= _tickBudget) break;
    }
    if (_reading.isNotEmpty) {
      _ring!.submit(_readDone);
      _reading.clear();
      if (_closed) return;
    }
    // events came: under load more come soon, so poll again after the
    // event loop had a turn (the flush microtask sends first). Only an
    // empty poll arms the waker: no isolate hop per event under load.
    if (n > 0) {
      Timer.run(_tick);
    } else {
      _waker.arm();
    }
  }

  final Uint8List _peer = Uint8List(128);
  final Uint32List _peerLen = Uint32List(1);

  void _accept() {
    while (_accepting && !closing) {
      int? max = maxConnections;
      if (max != null && _conns.length >= max) {
        // new clients wait in the listen queue of the kernel
        _accepting = false;
        _ctl(c.epollCtlMod, _listenFd, 0);
        return;
      }
      _peerLen[0] = 128;
      int fd = c.accept4(
        _listenFd,
        _peer.address,
        _peerLen.address,
        c.sockNonBlock | c.sockCloExec,
      );
      if (fd < 0) {
        int err = c.errno();
        if (err == c.eMFile || err == c.eNFile) {
          // out of files: wait a little, else the listen fd stays ready
          // and the loop spins. ponytail: fixed 100 ms pause.
          _accepting = false;
          _ctl(c.epollCtlMod, _listenFd, 0);
          Timer(const Duration(milliseconds: 100), _resumeAccept);
        }
        return; // EAGAIN, or a client that left (ECONNABORTED)
      }
      Uint8List one = Uint8List(4)..[0] = 1;
      c.setsockopt(fd, c.ipprotoTcp, c.tcpNoDelay, one.address, 4);
      Uint8List peer = _peerAddress();
      Connection conn = Connection(this, fd, peer, now);
      if (_slot != nullptr && _slot.value != _seen) _catchUp();
      TlsContext? context = _tls;
      if (context != null) {
        conn.ssl = context.accept();
        if (conn.ssl == nullptr) {
          c.close(fd);
          continue;
        }
        conn.shaking = true;
      }
      _conns[fd] = conn;
      _ctl(c.epollCtlAdd, fd, c.epollIn);
      _sweeper ??= Timer.periodic(const Duration(seconds: 1), _sweep);
      // the request often came with the connection: read it now, unless
      // this tick did its share (else a wave of new h2 connections brings
      // 100 requests each in one tick: 18000 live at once, all promoted).
      // A socket not read stays ready: the next tick reads it.
      if (_dispatched < _tickBudget) conn.onEvents(c.epollIn);
    }
  }

  /// the peer as family (1 byte), port (2 bytes, big endian), then the
  /// address at 4 (v4) or 8 (v6), like a sockaddr. A v4 client of the
  /// dual-stack socket (::ffff:a.b.c.d) becomes plain v4.
  Uint8List _peerAddress() {
    Uint8List out = Uint8List(24);
    int family = _peer[0] | _peer[1] << 8;
    out[2] = _peer[2];
    out[3] = _peer[3];
    if (family == c.afInet) {
      out[0] = c.afInet;
      out.setRange(4, 8, _peer, 4);
      return out;
    }
    bool mapped = true;
    for (int i = 8; i < 18; i++) {
      if (_peer[i] != 0) mapped = false;
    }
    if (mapped && _peer[18] == 0xff && _peer[19] == 0xff) {
      out[0] = c.afInet;
      out.setRange(4, 8, _peer, 20);
      return out;
    }
    out[0] = c.afInet6;
    out.setRange(8, 24, _peer, 8);
    return out;
  }

  void _resumeAccept() {
    if (closing || _accepting) return;
    int? max = maxConnections;
    if (max != null && _conns.length >= max) return;
    _accepting = true;
    _ctl(c.epollCtlMod, _listenFd, c.epollIn);
  }

  /// For a connection: it closed.
  void removed(Connection conn) {
    _conns.remove(conn.fd);
    if (!_accepting) _resumeAccept();
    if (_conns.isEmpty) {
      _sweeper?.cancel();
      _sweeper = null;
      if (closing) _shutdown();
    }
  }

  void _sweep(Timer _) {
    int t = now = _clock.elapsedMilliseconds;
    for (Connection conn in List<Connection>.of(_conns.values)) {
      conn.sweep(t);
    }
  }

  // ---- writes ----

  List<Connection> _dirty = <Connection>[];
  List<Connection> _spare = <Connection>[];
  bool _flushQueued = false;

  /// For a connection: it has bytes to send or requests to go on with.
  /// All such connections flush in one microtask.
  void markDirty(Connection conn) {
    if (conn.queued) return;
    conn.queued = true;
    _dirty.add(conn);
    if (_flushQueued) return;
    _flushQueued = true;
    scheduleMicrotask(_flush);
  }

  void _flush() {
    _flushQueued = false;
    now = _clock.elapsedMilliseconds;
    List<Connection> list = _dirty;
    _dirty = _spare;
    _spare = list;
    _sendBatch = _ring != null;
    for (Connection conn in list) {
      conn.queued = false;
      conn.flush();
    }
    _sendBatch = false;
    list.clear();
    sendQueued();
  }

  // ---- close ----

  @override
  HttpConnectionsInfo connectionsInfo() {
    HttpConnectionsInfo info = HttpConnectionsInfo();
    for (Connection conn in _conns.values) {
      info.total++;
      if (conn.isIdle) {
        info.idle++;
      } else {
        info.active++;
      }
    }
    return info;
  }

  /// Stop listening. Like dart:io, open requests still get their answer.
  /// Each connection closes after its current answer, and the Future
  /// completes when all are closed. With [force] every connection closes
  /// at once, also when a graceful close still waits.
  @override
  Future<void> close({bool force = false}) async {
    if (_closed) return;
    if (!closing) {
      closing = true;
      c.close(_listenFd);
      _listenFd = -1;
      _accepting = false;
      _drained = Completer<void>();
    }
    for (Connection conn in List<Connection>.of(_conns.values)) {
      if (force || conn.isIdle) {
        conn.destroy();
      } else {
        conn.ws?.goingAway();
        conn.h2?.goAway();
      }
    }
    if (_conns.isEmpty) _shutdown();
    await _drained!.future;
  }

  void _shutdown() {
    if (_closed) return;
    _closed = true;
    _sweeper?.cancel();
    _sweeper = null;
    _waker.stop();
    c.close(_epfd);
    _tls?.free();
    _tls = null;
    unawaited(_requests.close());
    Completer<void>? drained = _drained;
    if (drained != null && !drained.isCompleted) drained.complete();
  }
}
