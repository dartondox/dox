import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_annotation/server.dart';
import 'package:ffi/ffi.dart' show malloc;

import 'package:dox_http_server/src/budget.dart';
import 'package:dox_http_server/src/connection.dart';
import 'package:dox_http_server/src/dox_adapter.dart';
import 'package:dox_http_server/src/headers.dart';
import 'package:dox_http_server/src/libc.dart' as c;
import 'package:dox_http_server/src/listener.dart';
import 'package:dox_http_server/src/poller.dart';
import 'package:dox_http_server/src/request.dart';
import 'package:dox_http_server/src/tls.dart';
import 'package:dox_http_server/src/waker.dart';

/// HTTP/1.1 and HTTP/2 server in pure Dart on epoll (Linux), kqueue
/// (macOS) or WSAPoll (Windows), through dart:ffi. It has the `dart:io`
/// [HttpServer] API.
///
/// The isolate's own thread does all socket work: a poll with a timeout
/// of 0 ([Poller]), accept, recv and send, all non-blocking leaf calls on
/// Dart memory. A waker isolate sleeps in a blocking poll and posts
/// one message when a socket is ready while this isolate is idle (see
/// [Waker]). Answers made later (after an await) go out in one flush
/// microtask per turn of the event loop.
///
/// With `tls` the port speaks HTTPS only: BoringSSL through dart:ffi (see
/// [DoxTlsOptions]).
class DoxHttpServer extends Stream<HttpRequest>
    implements HttpServer, AdaptedServer {
  /// The server for Dox, with the settings of `AppConfig`:
  /// ```
  /// await Dox().startServer(server: DoxHttpServer.binder);
  /// ```
  static const DoxServerAdapter binder = DoxServerAdapter();

  @override
  ServerAdapter get serverAdapter => binder;

  DoxHttpServer._(
    this._listenFd,
    this._poller,
    this.port,
    this.address, {
    required this.maxBodySize,
    required this.maxMultipartSize,
    required Duration bodyTimeout,
    required this._idleTimeout,
    required this.maxConnections,
    required this.minBodyRate,
    required Duration minBodyRateGrace,
    required this.maxBufferedBytes,
    required this.minSendRate,
    SharedListener? listener,
  }) : bodyMs = bodyTimeout.inMilliseconds,
       minBodyGraceMs = minBodyRateGrace.inMilliseconds,
       _listener = listener {
    _waker = listener == null
        ? Waker(_poller.fd, _wake)
        : Waker(
            _poller.fd,
            _wake,
            listen: listener.wakerEvent(),
            onListen: _wakeListen,
          );
  }

  /// Opens [port] with SO_REUSEPORT, so each isolate can bind its own
  /// server on the same port (the kernel spreads the connections). With
  /// no [address] it listens on all interfaces (IPv6 and IPv4).
  ///
  /// A body over [maxBodySize] (a `multipart/form-data` body over
  /// [maxMultipartSize]) gets 413. A client that sends no body bytes for
  /// [bodyTimeout] gets 408. A body must also come at [minBodyRate] bytes
  /// a second or more, on average from its start, once [minBodyRateGrace]
  /// is over: a slower client gets 408 (0 turns the check off). An answer
  /// must go out at [minSendRate] bytes a second or more, on average while
  /// the socket stays full, once [minBodyRateGrace] is over: a client that
  /// reads slower is dropped (0 turns the check off). Only body
  /// data counts, not the framing of chunks. The time
  /// while the server does not read (the handler pauses the body, or the
  /// answer waits for the client) does not count. A keep-alive connection with no new request
  /// for [idleTimeout] closes, and a request head must come whole in this
  /// time. With [maxConnections], the server stops accepting while it
  /// holds that many connections. [backlog] is the queue of new clients
  /// that the server did not accept yet (2048; the system cuts
  /// it to its own limit, `net.core.somaxconn` on Linux). A queue that is
  /// too small drops new clients in a burst, and they wait seconds for
  /// their TCP retry.
  ///
  /// With [tls], the port speaks HTTPS only (TLS 1.2 and 1.3, ALPN h2 when
  /// [http2] is on). A bad certificate or key file throws a
  /// [TlsException]. [reloadCertificate] reads the files again.
  ///
  /// Linux, macOS and Windows: other systems throw an [UnsupportedError].
  /// On macOS the isolates of one port do not share the clients (BSD
  /// `SO_REUSEPORT` gives them all to one socket): fine for development.
  /// Windows has no `SO_REUSEPORT`. The servers of one process on a port
  /// use one listening socket, and each new client goes to one of them.
  /// These servers must all use [tls], or all not use it. If not, the
  /// bind gives a [SocketException]. The port stays bound until the last
  /// of these servers closes.
  /// Windows on arm64 has no ready-built TLS library (see [DoxTlsOptions]).
  ///
  /// [maxBufferedBytes] caps the bytes the servers of this isolate hold
  /// for all their clients at once (one count for all of them, eg. more
  /// ports): request bodies that wait for their end, grown buffers of
  /// heads and answers, HTTP/2 header blocks, WebSocket messages, and
  /// answers that wait to go out. Past it the server takes no new body
  /// until bytes go: a request with a body gets 503, a WebSocket message
  /// closes its socket with 1013, a client that does not read is
  /// dropped. A request with no body is still served, unless the bytes
  /// clients sent fill it alone. Each limit of one client is far
  /// smaller, but many clients at once could fill the memory with them.
  /// Null: an eighth of the memory the process may use, shared by one
  /// isolate per CPU, but at least 2 × [maxBodySize] (see [MemoryBudget]).
  static Future<DoxHttpServer> bind(
    int port, {
    Object? address,
    int maxBodySize = 100 * 1024 * 1024,
    int? maxMultipartSize,
    Duration bodyTimeout = const Duration(seconds: 120),
    Duration idleTimeout = const Duration(seconds: 30),
    int? maxConnections,
    int backlog = 2048,
    int minBodyRate = 240,
    Duration minBodyRateGrace = const Duration(seconds: 10),
    int? maxBufferedBytes,
    int minSendRate = 240,
    DoxTlsOptions? tls,
  }) async {
    if (!c.isSupported) {
      throw UnsupportedError(
        'dox_http_server runs on Linux, macOS and Windows. '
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
    if (maxBufferedBytes != null && maxBufferedBytes < 1) {
      throw ArgumentError.value(
        maxBufferedBytes,
        'maxBufferedBytes',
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
    // Windows: the servers of the process on one port share one socket
    SharedListener? listener;
    ({int fd, int port}) open;
    try {
      if (c.isWindows && port != 0) {
        listener = SharedListener.open(
          ip,
          port,
          backlog,
          tls != null,
          _openSocket,
        );
        open = (fd: listener.fd, port: listener.port);
      } else {
        open = _openSocket(ip, port, backlog);
      }
    } catch (_) {
      context?.free();
      rethrow;
    }
    int fd = open.fd;
    Poller poller;
    try {
      poller = Poller();
    } catch (_) {
      if (listener != null) {
        listener.release();
        listener.giveBack(close: true);
      } else {
        c.closeSocket(fd);
      }
      context?.free();
      rethrow;
    }
    DoxHttpServer server = DoxHttpServer._(
      fd,
      poller,
      open.port,
      ip ?? InternetAddress.anyIPv6,
      maxBodySize: maxBodySize,
      maxMultipartSize: maxMultipartSize ?? maxBodySize,
      bodyTimeout: bodyTimeout,
      idleTimeout: idleTimeout,
      maxConnections: maxConnections,
      minBodyRate: minBodyRate,
      minBodyRateGrace: minBodyRateGrace,
      maxBufferedBytes:
          maxBufferedBytes ?? MemoryBudget.forBody(null, maxBodySize),
      minSendRate: minSendRate,
      listener: listener,
    );
    server.tls = tls;
    server._tls = context;
    server._slot = slot;
    server._seen = pem;
    server._h2Flag = flag;
    server._poller.set(fd, c.epollIn, add: true, select: listener == null);
    server._waker.arm();
    return server;
  }

  /// A listening socket on [port] of [ip]: its fd and port.
  static ({int fd, int port}) _openSocket(
    InternetAddress? ip,
    int port,
    int backlog,
  ) {
    bool v4 = ip != null && ip.type == InternetAddressType.IPv4;
    int fd = c.socket(v4 ? c.afInet : c.afInet6);
    if (fd < 0) throw _error('socket', ip, port);
    Uint8List one = Uint8List(4)..[0] = 1;
    Uint8List addr = Uint8List(28);
    ByteData d = ByteData.sublistView(addr);
    try {
      // Windows: no SO_REUSEPORT, and its SO_REUSEADDR lets another
      // process take the port: one socket per port there
      if (!c.isWindows) {
        _check(c.setsockopt(fd, c.solSocket, c.soReuseAddr, one));
        _check(c.setsockopt(fd, c.solSocket, c.soReusePort, one));
      }
      int length;
      if (v4) {
        c.setFamily(d, c.afInet, 16);
        d.setUint16(2, port);
        addr.setRange(4, 8, ip.rawAddress);
        length = 16;
      } else {
        // all interfaces, or IPv6: v4 clients come in too
        Uint8List zero = Uint8List(4);
        _check(c.setsockopt(fd, c.ipprotoIpv6, c.ipv6V6Only, zero));
        c.setFamily(d, c.afInet6, 28);
        d.setUint16(2, port);
        if (ip != null) addr.setRange(8, 24, ip.rawAddress);
        length = 28;
      }
      if (c.bind(fd, addr, length) < 0 || c.listen(fd, backlog) < 0) {
        throw _error('bind', ip, port);
      }
      Uint32List len = Uint32List(1)..[0] = 28;
      _check(c.getsockname(fd, addr, len));
    } catch (_) {
      c.closeSocket(fd);
      rethrow;
    }
    return (fd: fd, port: d.getUint16(2));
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
  final Poller _poller;
  late final Waker _waker;

  /// Windows with a port: the listening socket of the process for it
  final SharedListener? _listener;

  final int maxBodySize;
  final int maxMultipartSize;
  final int? maxConnections;
  final int bodyMs;

  /// the least body bytes a second, 0 for no check (see [bind])
  final int minBodyRate;

  /// the start of a body in ms that [minBodyRate] does not check
  final int minBodyGraceMs;

  /// the most bytes held for clients at once (see [bind])
  final int maxBufferedBytes;

  /// the least answer bytes a second a client must read, 0 for no check
  /// (see [bind])
  final int minSendRate;

  /// The bytes held for clients now, by all servers of this isolate: the
  /// grown pool buffers that connections hold, and the bytes the
  /// connections count with [hold]. A buffer of [outSize] does not count:
  /// each connection has at most a few, so the count of connections caps
  /// them, and one byte would count as 16 KiB.
  int get buffered => _buffered;
  static int _buffered = 0;

  /// The part of [buffered] that is answers waiting for their clients.
  int get answers => _answers;
  static int _answers = 0;

  /// The part of [answers] that waits for clients that do not read (see
  /// [Connection.stuckAnswers]), summed by the sweeps once a second. An
  /// answer to a client that reads does not count in [full]: two big
  /// downloads to fast clients must not stop every upload.
  /// ponytail: up to a second old; a burst of new stuck clients counts
  /// after [Connection.stuckMs] (requests stay capped by [fullOfRequests])
  int get stuckAnswers => _stuck < _answers ? _stuck : _answers;
  static int _stuck = 0;

  /// the share of [_stuck] that this server's last sweep found
  int _myStuck = 0;

  void _setStuck(int n) {
    _stuck += n - _myStuck;
    _myStuck = n;
  }

  /// For a connection that goes: its stuck bytes of the last sweep
  void unstuck(int n) {
    if (n > _myStuck) n = _myStuck;
    _myStuck -= n;
    _stuck -= n;
  }

  /// The requests of this isolate that hold body bytes, oldest first: a
  /// list through the holders, so a request costs no allocation.
  static BodyHolder? _firstHolder;
  static BodyHolder? _lastHolder;

  /// [h] holds body bytes now (again: no change)
  void addHolder(BodyHolder h) {
    if (h._holding) return;
    h._holding = true;
    BodyHolder? last = _lastHolder;
    h._holdPrev = last;
    h._holdNext = null;
    if (last == null) {
      _firstHolder = h;
    } else {
      last._holdNext = h;
    }
    _lastHolder = h;
  }

  /// [h] holds no body bytes now
  void removeHolder(BodyHolder h) {
    if (!h._holding) return;
    h._holding = false;
    BodyHolder? prev = h._holdPrev, next = h._holdNext;
    if (prev == null) {
      _firstHolder = next;
    } else {
      prev._holdNext = next;
    }
    if (next == null) {
      _lastHolder = prev;
    } else {
      next._holdPrev = prev;
    }
    h._holdPrev = h._holdNext = null;
  }

  int _over(bool requestsOnly) =>
      _buffered -
      _answers +
      (requestsOnly ? 0 : stuckAnswers) -
      maxBufferedBytes;

  /// The server is full ([full], or [fullOfRequests] when [requestsOnly])
  /// and new body bytes want in: the oldest requests whose body is
  /// stalled (see [bodyStalled]), other than [except], get 503 until
  /// there is room. Eg.
  /// clients that send a byte now and then keep their bodies held for
  /// long, and every other body would get 503. Nobody is dropped when
  /// that would not make room. True when there is room now.
  /// ponytail: oldest first; the slowest first if a fast old upload is hit
  bool makeRoom(BodyHolder? except, {bool requestsOnly = false}) {
    int over = _over(requestsOnly);
    if (over <= 0) return true;
    // no stalled body made room in this ms: none does now (a flood of
    // refusals while full walks the list once a ms at most)
    if (now == _noRoomAt && over >= _noRoomOver) return false;
    int free = 0;
    for (
      BodyHolder? h = _firstHolder;
      h != null && free < over;
      h = h._holdNext
    ) {
      if (!identical(h, except) && h.bodyStalled) free += h.heldBody;
    }
    if (free < over) {
      _noRoomAt = now;
      _noRoomOver = over;
      return false;
    }
    // drops the bodies the walk above counted: an HTTP/2 drop queues a
    // 503, whose bytes must not drop more
    int need = over;
    BodyHolder? h = _firstHolder;
    while (need > 0 && h != null) {
      BodyHolder? next = h._holdNext;
      if (!identical(h, except) && h.bodyStalled) {
        need -= h.heldBody;
        h.dropBody();
        // a drop runs app code (the body stream fails), which may change
        // the list: go on from the next one if it is still there
        if (next != null && !next._holding) next = _firstHolder;
      }
      h = next;
    }
    return need <= 0;
  }

  /// [now] of the last [makeRoom] that found no room, and the excess then
  int _noRoomAt = -1;
  int _noRoomOver = 0;

  /// [now] when the event loop came back after a gap (eg. a long GC
  /// pause): the bytes that waited in the meantime are not read yet, so no
  /// body is stalled for that time
  int _resumedAt = 0;

  /// the clock in ms, and notes a gap of the event loop: the sweep runs
  /// each second, so more than 1.5 s means the loop was held up
  int _readClock() {
    int t = _clock.elapsedMilliseconds;
    if (t - now > 1500) _resumedAt = t;
    return t;
  }

  /// A body that still comes in, while the server reads it, is stalled:
  /// no byte for a second ([lastByte]: [now] then, or when the server
  /// read again), or slower than 4 times [minBodyRate] on average over
  /// [readMs], the time the server could read ([bytes] so far). The
  /// holder says when the server does not read (eg. the handler takes
  /// slowly): then its body is not stalled. Only a stalled body is
  /// dropped to make room: one that moves gets to finish, and the new
  /// body gets 503.
  bool bodyStalled(int lastByte, int readMs, int bytes) {
    int t = now;
    int since = lastByte > _resumedAt ? lastByte : _resumedAt;
    if (t - since >= 1000) return true;
    int rate = minBodyRate;
    return rate > 0 && readMs > 1000 && bytes * 1000 < 4 * rate * readMs;
  }

  /// [n] answer bytes more (or fewer) wait for their clients
  @pragma('vm:prefer-inline')
  void holdAnswers(int n) {
    _answers += n;
  }

  /// over [maxBufferedBytes] with the bytes clients sent and the answers
  /// that wait for clients that do not read ([stuckAnswers]): no new body
  /// until bytes go, and a client that does not read its answers is
  /// dropped
  bool get full => _over(false) > 0;

  /// over [maxBufferedBytes] with the bytes clients sent alone: no new
  /// request at all. Answers do not count here, so one big answer to a
  /// slow client never stops the requests of others that have no body.
  bool get fullOfRequests => buffered - answers > maxBufferedBytes;

  /// [n] bytes more (or fewer, when negative) held for a client
  @pragma('vm:prefer-inline')
  void hold(int n) {
    _buffered += n;
  }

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
  DoxTlsOptions? tls;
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
    DoxTlsOptions? options = tls;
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

  /// The maximum number of costly TLS handshake steps in one turn of the
  /// event loop. A wave of new TLS clients must not stop the clients that
  /// are already connected. A costly step signs with the certificate key
  /// or decrypts with it. This takes approximately 1 ms for an RSA 2048
  /// key. A usual TLS 1.3 handshake has one costly step. A TLS 1.3
  /// handshake with a HelloRetryRequest, and a TLS 1.2 handshake, have
  /// two. The other handshakes wait in a queue for the next turns. See
  /// also [parkedHandshakes].
  ///
  /// A lower value gives a shorter wait to the connected clients, but the
  /// new clients connect more slowly. A higher value connects the new
  /// clients more quickly, but the connected clients wait longer. This
  /// setting has an effect only while many new TLS clients connect at the
  /// same time. The default is 8. A value less than 1 throws an
  /// [ArgumentError].
  int get tlsHandshakesPerTick => _handshakesPerTick;
  set tlsHandshakesPerTick(int value) {
    if (value < 1) {
      throw ArgumentError.value(
        value,
        'tlsHandshakesPerTick',
        'must be 1 or more',
      );
    }
    _handshakesPerTick = value;
  }

  int _handshakesPerTick = 8;

  /// The number of TLS handshake steps that waited for a later turn of
  /// the event loop since the server started (see
  /// [tlsHandshakesPerTick]). A number that increases quickly shows that
  /// new clients wait to connect.
  int get parkedHandshakes => _parked;
  int _parked = 0;

  /// For a connection: costly handshake steps this tick may still run.
  int handshakeBudget = 0;

  /// handshakes that wait for a tick with budget, oldest first (parked:
  /// the poller does not report them)
  final Queue<Connection> _handshakes = Queue<Connection>();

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
  final DoxHttpHeaders defaultResponseHeaders = DoxHttpHeaders.empty()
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
    _zone = Zone.current;
    return _requests.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  /// the zone of [listen]: where an error of the server itself goes
  Zone? _zone;

  /// An exception while one connection was served (a bug: no client input
  /// should reach one). That connection closes; the others and the server
  /// go on. The error goes to the zone of [listen] (a `runZonedGuarded`
  /// of the app sees it), or to stderr when that is the root zone, where
  /// an uncaught error would stop the isolate.
  void connectionFailed(Connection conn, Object error, StackTrace stack) {
    // the TLS BIOs are shared by all connections: a throw may have left
    // bytes of this one in them
    if (tls != null) {
      Tls.dropIn();
      Tls.outClear();
    }
    try {
      conn.destroy();
    } on Object {
      // half destroyed: drop it from the list and the poll set (Windows
      // keeps a poll list: a stale entry would meet the next socket that
      // gets this handle); removed() also ends a close that waits
      if (identical(_conns[conn.fd], conn)) removed(conn);
    }
    Zone? zone = _zone;
    // a zone with only zoneValues has the root error handler: an error
    // there would stop the isolate
    if (zone != null && !identical(zone.errorZone, Zone.root)) {
      zone.handleUncaughtError(error, stack);
    } else {
      stderr.writeln('dox_http_server: a connection failed: $error\n$stack');
    }
  }

  /// For a connection: a request is ready for the handler.
  void dispatch(DoxHttpRequest req) {
    _dispatched++;
    if (!_requests.isClosed) _requests.add(req);
  }

  // ---- clock ----

  final Stopwatch _clock = Stopwatch()..start();

  /// ms since the server started, read once per tick and flush: for idle
  /// times, where a few ms do not matter. One clock read per event costs
  /// 2% of the CPU.
  int now = 0;

  /// ms since the server started, read now: for the few places where a
  /// second-old [now] is wrong
  int get clockMs => _clock.elapsedMilliseconds;

  String? _date;

  /// the `Date` header value, made at most once a second: the sweeper
  /// (it runs while a connection is open) drops it each second, so no
  /// clock read per answer
  String get dateHeader => _date ??= HttpDate.format(DateTime.now());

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
        // one line, like dart:io (set-cookie: a line each)
        if (values.length > 1 && name != 'set-cookie') {
          values = <String>[values.join(', ')];
        }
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

  Uint8List? _pStatus;
  String? _pType;
  Map<String, List<String>>? _pLines;
  Uint8List? _pDate;
  Uint8List _prefix = Uint8List(0);

  /// For an answer with the default headers: the status line, the type
  /// line, the default lines and the date line as one copy. Made again
  /// when one of them changes (the date: once a second).
  Uint8List headPrefix(
    Uint8List status,
    String? type,
    Map<String, List<String>> lines,
  ) {
    Uint8List date = dateLine;
    if (identical(status, _pStatus) &&
        type == _pType &&
        identical(lines, _pLines) &&
        identical(date, _pDate)) {
      return _prefix;
    }
    BytesBuilder b = BytesBuilder(copy: false)..add(status);
    if (type != null) b.add('content-type: $type\r\n'.codeUnits);
    b.add(defaultLines(lines));
    if (lines[HttpHeaders.dateHeader] == null) b.add(date);
    _pStatus = status;
    _pType = type;
    _pLines = lines;
    _pDate = date;
    return _prefix = b.takeBytes();
  }

  // ---- out buffers ----

  /// The size of a pooled out buffer: a head and a common body fit.
  static const int outSize = 16 * 1024;

  /// Unsent bytes from which a streamed answer is sent at once, not at the
  /// end of the turn (see [markDirtyLater]). HTTP/2 also adds no more DATA
  /// frames to the out buffer from here.
  static const int sendNow = 64 * 1024;

  /// Out buffers of idle connections. Only a connection with unsent bytes
  /// holds one, so 4096 idle connections cost no memory.
  final List<Uint8List> _outPool = <Uint8List>[];

  /// [length] bytes of malloc memory, freed by the GC with the list. Off
  /// the Dart heap: the GC never copies it.
  static Uint8List nativeBytes(int length) => malloc
      .allocate<Uint8>(length)
      .asTypedList(length, finalizer: malloc.nativeFree);

  /// A buffer of [outSize] for a connection (not in [buffered]).
  Uint8List takeBuffer() {
    return _outPool.isNotEmpty ? _outPool.removeLast() : nativeBytes(outSize);
  }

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
    // a grown buffer counts in [buffered] until [giveBuffer] takes it
    if (size > outSize) _buffered += size;
    List<Uint8List>? pool = _grownPool[size];
    if (pool != null && pool.isNotEmpty) return pool.removeLast();
    return nativeBytes(size);
  }

  /// ponytail: keeps at most 1024 (16 MB) plus 64 of each grown size up to
  /// 1 MiB; a bigger burst is freed by the GC
  void giveBuffer(Uint8List buffer) {
    int size = buffer.length;
    if (size > outSize) _buffered -= size;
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

  bool _accepting = true;

  /// true once [close] was called
  bool closing = false;
  bool _closed = false;
  Completer<void>? _drained;
  Timer? _sweeper;

  /// connections with a detached socket: the app owns them, so a
  /// graceful [close] does not wait for them (the poller still runs them)
  int detached = 0;

  /// For a connection: its socket was detached. A graceful [close] that
  /// waits only for detached sockets is done.
  void detachedOne() {
    detached++;
    if (closing && _conns.length == detached) _drainedNow();
  }

  /// For a connection: its interest changed (epoll bits).
  void modify(int fd, int events) {
    _poller.set(fd, events);
    // Windows gives no new event for bytes that came while a socket was
    // not read: poll again soon (epoll and kqueue report them on the add)
    if (c.isWindows && events != 0) _scheduleTick();
  }

  /// a tick waits in the event loop. All ticks go through
  /// [_scheduleTick] (and the waker through [_wake]), so one chain of
  /// ticks runs: two chains each had their own budget in one turn.
  bool _tickPending = false;

  void _scheduleTick() {
    if (_tickPending) return;
    _tickPending = true;
    Timer.run(_pendingTick);
  }

  void _pendingTick() {
    _tickPending = false;
    _tick();
  }

  /// the waker: a socket is ready while the isolate was idle
  void _wake() {
    if (!_tickPending) _tick();
  }

  /// the waker, Windows shared listener: a new client. A server that takes
  /// none passes the wake on to another server.
  void _wakeListen() {
    if (_accepting && !closing) {
      _wake();
    } else {
      _listener?.giveBack();
      // the helper waits for an arm now: without one, the connections of
      // this server (a full one, or one that drains) get no wakes
      _waker.arm();
    }
  }

  /// One tick: the ready sockets, without waiting. When the batch was
  /// full there may be more: the next tick runs after the event loop had
  /// a turn (timers, ports). Else the waker is armed again.
  /// requests dispatched in this tick
  int _dispatched = 0;

  /// At most this many requests per tick (HTTP/2 brings many per read):
  /// the handlers' microtasks run before the next batch, so the live set
  /// stays small and dies young (no promotion to old space).
  /// (h2c, 256 connections x 100 streams: 317K req/s with no budget,
  /// 690K with one: no promotion, scavenges 15x shorter)
  static const int _tickBudget = 256;

  /// Connections whose events came after the budget of a tick was used,
  /// oldest first: the next tick serves them before new ones. Left to the
  /// poller they lost their place (level triggered, they go back behind
  /// the batch), so a connection at the wrong place in the batch waited
  /// many ticks, or forever when the ready count was a multiple of it.
  final Queue<Connection> _ready = Queue<Connection>();

  void _tick() {
    if (_closed) return;
    now = _readClock();
    _dispatched = 0;
    handshakeBudget = _handshakesPerTick;
    Queue<Connection> waiting = _handshakes;
    while (handshakeBudget > 0 && waiting.isNotEmpty) {
      Connection conn = waiting.removeFirst();
      if (!conn.destroyed) _serve(conn, c.epollIn, park: false);
      if (_closed) return;
    }
    Queue<Connection> ready = _ready;
    while (ready.isNotEmpty && _dispatched < _tickBudget) {
      Connection conn = ready.removeFirst();
      int events = conn.readyEvents;
      conn.readyEvents = 0;
      if (!conn.destroyed) _serve(conn, events);
      if (_closed) return;
    }
    if (ready.isNotEmpty) {
      // the budget is used: poll once the queue is served (a poll now
      // only brings the queued ones again)
      _scheduleTick();
      return;
    }
    Poller poller = _poller;
    int n = poller.waitNow();
    for (int i = 0; i < n; i++) {
      int events = poller.eventsAt(i);
      int fd = poller.fdAt(i);
      if (fd == _listenFd) {
        _accept();
      } else {
        Connection? conn = _conns[fd];
        if (conn == null) continue;
        if (conn.readyEvents != 0) {
          // queued already: the poller reports it again (level triggered)
          conn.readyEvents |= events;
        } else if (_dispatched >= _tickBudget) {
          conn.readyEvents = events;
          ready.add(conn);
        } else {
          _serve(conn, events);
        }
      }
      if (_closed) return;
    }
    // events came: under load more come soon, so poll again after the
    // event loop had a turn (the flush microtask sends first). Only an
    // empty poll arms the waker: no isolate hop per event under load.
    if (n > 0 || waiting.isNotEmpty || ready.isNotEmpty) {
      _scheduleTick();
    } else {
      _waker.arm();
    }
  }

  /// Hands the events to [conn], or parks it when it is a handshake and
  /// this tick has no budget left.
  void _serve(Connection conn, int events, {bool park = true}) {
    // an error or hangup comes also with no interest: never park it twice
    if (park &&
        handshakeBudget <= 0 &&
        conn.greeting &&
        events & (c.epollErr | c.epollHup) == 0) {
      _parked++;
      conn.park();
      _handshakes.add(conn);
      return;
    }
    // a throw while serving one connection closes it, not the server
    // (a try costs nothing while nothing throws)
    try {
      conn.onEvents(events);
    } on Object catch (e, s) {
      connectionFailed(conn, e, s);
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
        _poller.set(_listenFd, 0);
        if (_listener != null) {
          _waker.accepting = false;
          // this tick may run on an accept wake: pass it on, else the
          // other servers sleep while clients wait (FD_ACCEPT comes again
          // only after an accept)
          _listener.giveBack();
        }
        return;
      }
      _peerLen[0] = 128;
      int fd = c.accept(_listenFd, _peer, _peerLen);
      if (fd < 0) {
        int err = c.errno();
        if (err == c.eMFile || err == c.eNFile) {
          // out of files: wait a little, else the listen fd stays ready
          // and the loop spins. ponytail: fixed 100 ms pause.
          _accepting = false;
          _poller.set(_listenFd, 0);
          if (_listener != null) _waker.accepting = false;
          Timer(const Duration(milliseconds: 100), _resumeAccept);
        }
        return; // EAGAIN, or a client that left (ECONNABORTED)
      }
      Uint8List one = Uint8List(4)..[0] = 1;
      c.setsockopt(fd, c.ipprotoTcp, c.tcpNoDelay, one);
      Uint8List peer = _peerAddress();
      Connection conn = Connection(this, fd, peer, now);
      if (_slot != nullptr && _slot.value != _seen) _catchUp();
      TlsContext? context = _tls;
      if (context != null) {
        conn.ssl = context.accept();
        if (conn.ssl == nullptr) {
          c.closeSocket(fd);
          continue;
        }
        conn.shaking = true;
      }
      _conns[fd] = conn;
      _poller.set(fd, c.epollIn, add: true);
      _sweeper ??= Timer.periodic(const Duration(seconds: 1), _sweep);
      // the request often came with the connection: read it now, unless
      // this tick did its share (else a wave of new h2 connections brings
      // 100 requests each in one tick: 18000 live at once, all promoted).
      // A socket not read stays ready: the next tick reads it.
      if (_dispatched < _tickBudget) _serve(conn, c.epollIn);
      // Windows, shared listener: one client per tick, so the accept event
      // (set again by this accept while more wait) wakes an idle server
      // for the next ones. ponytail: one WSAPoll per accept under a burst.
      if (_listener != null && _listener.shared) return;
    }
  }

  /// the peer as family (1 byte), port (2 bytes, big endian), then the
  /// address at 4 (v4) or 8 (v6), like a sockaddr. A v4 client of the
  /// dual-stack socket (::ffff:a.b.c.d) becomes plain v4.
  Uint8List _peerAddress() {
    Uint8List out = Uint8List(24);
    int family = c.familyOf(_peer);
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
    _poller.set(_listenFd, c.epollIn);
    if (_listener != null) {
      _waker.accepting = true;
      // no wake comes for the clients that already wait: poll for them
      _scheduleTick();
    }
  }

  /// For a connection: it closed.
  void removed(Connection conn) {
    if (conn.detached != null) detached--;
    _conns.remove(conn.fd);
    _poller.remove(conn.fd);
    if (!_accepting) _resumeAccept();
    if (_conns.isEmpty) {
      _sweeper?.cancel();
      _sweeper = null;
      _setStuck(0);
      _date = null;
      if (closing) _shutdown();
    } else if (closing && _conns.length == detached) {
      _drainedNow();
    }
  }

  void _sweep(Timer _) {
    _date = null;
    int t = now = _readClock();
    int stuck = 0;
    List<Connection>? stuckOnes;
    for (Connection conn in List<Connection>.of(_conns.values)) {
      try {
        conn.sweep(t);
        if (conn.destroyed) continue;
        int n = conn.stuckAnswers(t);
        if (n > 0) {
          stuck += n;
          (stuckOnes ??= <Connection>[]).add(conn);
        }
      } on Object catch (e, s) {
        connectionFailed(conn, e, s);
      }
    }
    _setStuck(stuck);
    if (stuckOnes != null && full) _dropStuck(stuckOnes);
  }

  /// The server is full and [stuckOnes] hold answers they do not read:
  /// drop them, the biggest first, until the server is not full. Else
  /// they would keep their answers, and every new body would get 503,
  /// until the idle timeout (an HTTP/2 client that gives a byte of window
  /// now and then: forever).
  void _dropStuck(List<Connection> stuckOnes) {
    stuckOnes.sort(_moreStuck);
    for (Connection conn in stuckOnes) {
      if (!full) return;
      conn.destroy();
    }
  }

  static int _moreStuck(Connection a, Connection b) =>
      b.stuckCounted - a.stuckCounted;

  // ---- writes ----

  List<Connection> _dirty = <Connection>[];
  List<Connection> _spare = <Connection>[];
  bool _flushQueued = false;

  /// For a connection: it has bytes to send or requests to go on with.
  /// All such connections flush in one microtask.
  void markDirty(Connection conn) {
    if (!conn.queued) {
      conn.queued = true;
      _dirty.add(conn);
    }
    // a connection queued by [markDirtyLater] still needs the microtask
    if (_flushQueued) return;
    _flushQueued = true;
    scheduleMicrotask(_flush);
  }

  bool _flushTimed = false;

  /// For a part of a streamed answer: the send waits for the end of this
  /// event loop turn. A handler that makes parts in a row (a gRPC stream)
  /// gets one microtask hop per part, and a flush microtask would send
  /// each part alone: one syscall per part.
  void markDirtyLater(Connection conn) {
    if (conn.queued) return;
    conn.queued = true;
    _dirty.add(conn);
    if (_flushQueued || _flushTimed) return;
    _flushTimed = true;
    Timer.run(_flushLater);
  }

  void _flushLater() {
    _flushTimed = false;
    if (!_flushQueued) _flush();
  }

  void _flush() {
    _flushQueued = false;
    now = _readClock();
    List<Connection> list = _dirty;
    _dirty = _spare;
    _spare = list;
    for (Connection conn in list) {
      conn.queued = false;
      try {
        conn.flush();
      } on Object catch (e, s) {
        connectionFailed(conn, e, s);
      }
    }
    list.clear();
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
      _poller.remove(_listenFd);
      SharedListener? listener = _listener;
      if (listener == null) {
        c.closeSocket(_listenFd);
      } else {
        _waker.accepting = false;
        listener.release();
        // a tick that took an accept wake finds no listener now
        listener.giveBack();
      }
      _listenFd = -1;
      _accepting = false;
      _drained = Completer<void>();
    }
    for (Connection conn in List<Connection>.of(_conns.values)) {
      if (force || conn.isIdle) {
        conn.destroy();
      } else if (conn.detached == null) {
        conn.ws?.goingAway();
        conn.h2?.goAway();
      }
    }
    if (_conns.isEmpty) {
      _shutdown();
    } else if (_conns.length == detached) {
      _drainedNow();
    }
    await _drained!.future;
  }

  void _shutdown() {
    if (_closed) return;
    _closed = true;
    _handshakes.clear();
    _ready.clear();
    _sweeper?.cancel();
    _sweeper = null;
    _setStuck(0);
    _waker.stop();
    // a wake the stopped waker took goes to another server
    _listener?.giveBack(close: true);
    _poller.close();
    _tls?.free();
    _tls = null;
    _drainedNow();
  }

  /// [close] is done: only detached sockets may be left
  void _drainedNow() {
    if (!_requests.isClosed) unawaited(_requests.close());
    Completer<void>? drained = _drained;
    if (drained != null && !drained.isCompleted) drained.complete();
  }
}

/// A request (an HTTP/1.1 connection or an HTTP/2 stream) that holds body
/// bytes in [DoxHttpServer.buffered]: the server can drop it to make room
/// (see [DoxHttpServer.makeRoom]).
mixin BodyHolder {
  BodyHolder? _holdPrev;
  BodyHolder? _holdNext;
  bool _holding = false;

  /// the body bytes held for it now
  int get heldBody;

  /// its body still comes in, and it is stalled (see
  /// [DoxHttpServer.bodyStalled])
  bool get bodyStalled;

  /// drops it with 503 (or a reset): its body bytes count no more
  void dropBody();
}
