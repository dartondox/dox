import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;
import 'package:dox_convert/dox_convert.dart';
import 'package:dox_http_server/src/connection/connection.dart';
import 'package:dox_http_server/src/exchange.dart';
import 'package:dox_http_server/src/headers.dart' show checkBytes;
import 'package:dox_http_server/src/request.dart';

/// A WebSocket on the epoll server.
///
/// [upgrade] sends the `101` answer, and the connection then speaks the
/// WebSocket protocol in Dart: ping and pong, the close handshake, the
/// UTF-8 check of text and the size limit. A message or frame over
/// `maxMessageSize` bytes closes the socket with 1009. Compression
/// (permessage-deflate) is never agreed.
///
/// Messages to a client wait in the connection until it reads them. Over
/// 4 times `maxMessageSize` (at least 1 MiB) the socket drops (1008). A
/// write that makes no progress for 30 seconds, or a close handshake that
/// does not finish in 5 seconds, drops the socket (1006).
///
/// It implements the `dart:io` [WebSocket] API, the same as
/// `NativeWebSocket` of dox_http_native.
class DoxWebSocket extends Stream<dynamic> implements WebSocket {
  DoxWebSocket._(this._conn, this.protocol, this._max);

  /// true when [request] asks for a WebSocket upgrade: GET, HTTP/1.1,
  /// `Upgrade: websocket`, `Connection: upgrade`, version 13 and a key.
  static bool isUpgradeRequest(HttpRequest request) {
    if (request.method != 'GET' || request.protocolVersion != '1.1') {
      return false;
    }
    HttpHeaders h = request.headers;
    return _hasToken(h[HttpHeaders.upgradeHeader], 'websocket') &&
        _hasToken(h[HttpHeaders.connectionHeader], 'upgrade') &&
        h.value('sec-websocket-version') == '13' &&
        _keyOk(h.value('sec-websocket-key')?.trim());
  }

  static bool _hasToken(List<String>? lines, String token) {
    if (lines == null) return false;
    for (String line in lines) {
      for (String part in line.split(',')) {
        if (part.trim().toLowerCase() == token) return true;
      }
    }
    return false;
  }

  /// Accepts the WebSocket upgrade of [request]. [protocol] is the
  /// subprotocol to answer with, if the client offered it. A message or
  /// frame over [maxMessageSize] bytes closes the socket with 1009.
  ///
  /// A request that is not an upgrade gets 400 and the future fails with a
  /// [WebSocketException], like `WebSocketTransformer.upgrade`.
  static Future<WebSocket> upgrade(
    DoxHttpRequest request, {
    String? protocol,
    int maxMessageSize = 16 * 1024 * 1024,
  }) async {
    if (!isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      throw WebSocketException('Invalid WebSocket upgrade request');
    }
    if (protocol != null) {
      // RFC 6455 4.2.2: only a protocol that the client offered
      List<String> offered = <String>[
        for (String line
            in request.headers['sec-websocket-protocol'] ?? <String>[])
          for (String part in line.split(','))
            if (part.trim().isNotEmpty) part.trim(),
      ];
      if (offered.isEmpty) {
        protocol = null;
      } else if (!offered.contains(protocol)) {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
        throw WebSocketException(
          'Selected protocol is not in the list of available protocols',
        );
      }
    }
    Exchange exchange = request.connection;
    if (exchange is! Connection) {
      // HTTP/2 has no upgrade (RFC 8441 is not supported)
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      throw WebSocketException('Invalid WebSocket upgrade request');
    }
    String key = request.headers.value('sec-websocket-key')!.trim();
    String accept = base64.encode(
      sha1.convert(ascii.encode('$key$_guid')).bytes,
    );
    Connection conn = exchange;
    DoxWebSocket ws = DoxWebSocket._(conn, protocol, maxMessageSize);
    request.response.upgraded();
    conn.upgrade(request, ws, accept, protocol);
    return ws;
  }

  /// RFC 6455 4.2.1: the key is base64 of 16 bytes (a non-ASCII key
  /// would make the accept value throw)
  static bool _keyOk(String? key) {
    if (key == null || key.length != 24) return false;
    try {
      return base64.decode(key).length == 16;
    } on FormatException {
      return false;
    }
  }

  static const String _guid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

  static const int _text = 1;
  static const int _binary = 2;
  static const int _close = 8;
  static const int _ping = 9;
  static const int _pong = 10;

  final Connection _conn;
  final int _max;

  /// The one listener. Messages go straight to its handler: no
  /// StreamController, whose zone hop and checks cost more than the echo.
  _Listener? _sub;
  bool _listened = false;

  /// the socket is closed: after the messages that wait, the listener
  /// gets done
  bool _ended = false;
  bool _doneSent = false;

  /// messages the app did not take yet (no listener, or it is paused)
  final ListQueue<Object> _inbox = ListQueue<Object>();
  bool _delivering = false;

  /// true when a message can go to the listener now
  bool get _taking {
    _Listener? sub = _sub;
    return sub != null && !sub.cancelled && sub.pauses == 0;
  }

  /// bytes of the messages in [_inbox]: over 1 MiB the socket is not
  /// read (backpressure, like dart:io), until the app takes them
  int _held = 0;

  int get _cap => max(4 * _max, 1024 * 1024);

  /// Unsent bytes past which only one pong waits behind the data (see
  /// [drained]): a client that reads no pongs holds little memory, a busy
  /// client that reads still gets a pong for its keepalive.
  static const int pongCap = 16 * 1024;

  /// a pong waits past [pongCap] unsent bytes: the next pings are kept
  bool _pongOut = false;

  /// the payload of the last kept ping with no pong yet: [_pongLen]
  /// bytes, -1 for none
  Uint8List? _pongDue;
  int _pongLen = -1;

  /// For the connection: bytes went out. Under [pongCap] the pong that
  /// waited is out, so the last kept ping gets its pong.
  void drained() {
    if (!_pongOut || _conn.destroyed || _conn.unsent > pongCap) return;
    _pongOut = false;
    int n = _pongLen;
    if (n < 0) return;
    _pongLen = -1;
    _pong1(Uint8List.sublistView(_pongDue!, 0, n));
  }

  void _pong1(List<int> data) {
    _send(_pong, data);
    if (_conn.unsent > pongCap) _pongOut = true;
  }

  /// For the connection: true while it must not read. 1 MiB whatever the
  /// message limit: a message in parts goes on when the app takes them.
  bool get holding => _held > 1024 * 1024;

  /// The listener came, or it is not paused any more.
  void _resumed() {
    if (_inbox.isNotEmpty || _ended) scheduleMicrotask(_deliver);
  }

  /// the app cancelled: messages are dropped, the socket reads on (so a
  /// close of the client is still seen)
  bool _dropping = false;

  void _cancelled() {
    _dropping = true;
    _inbox.clear();
    bool wasHolding = holding;
    _held = 0;
    if (wasHolding) _conn.readAgain();
  }

  static int _size(Object message) =>
      message is String ? message.length : (message as Uint8List).length;

  final Completer<void> _done = Completer<void>();
  int _state = WebSocket.open;
  int? _closeCode;
  String? _closeReason;

  /// server ms when our close frame went out, 0: not sent
  int closingSince = 0;

  /// the opcode of a fragmented message being read, 0: none
  int _fragOp = 0;
  BytesBuilder? _frags;

  /// bytes of [_frags] in `DoxHttpServer.bodiesHeld`: the parts of a
  /// message count in `requestBodyBudget` until the message is whole
  int _fragHeld = 0;

  /// [n] more bytes of a message in parts are kept. False when the budget
  /// of the server is full: the parts are dropped and the socket closes
  /// with 1013 (try again later). Each socket may keep `maxMessageSize`,
  /// but many sockets together could fill the memory.
  bool _holdFrag(int n) {
    _fragHeld += n;
    int held = _conn.server.bodiesHeld += n;
    int budget = _conn.server.requestBodyBudget;
    if (budget <= 0 || held <= budget) return true;
    _dropFrags();
    _closeWith(1013, '');
    return false;
  }

  /// The parts are a message now, or they are dropped.
  void _dropFrags() {
    _conn.server.bodiesHeld -= _fragHeld;
    _fragHeld = 0;
    _fragOp = 0;
    _frags = null;
  }

  @override
  final String? protocol;

  /// Always empty: no extension (like compression) is agreed.
  @override
  String get extensions => '';

  @override
  int get readyState => _state;

  @override
  int? get closeCode => _closeCode;

  @override
  String? get closeReason => _closeReason;

  Duration? _pingInterval;
  Timer? _pinger;
  bool _pinged = false;
  int _heard = 0;

  /// When the client sent nothing for this long, a ping goes out. When it
  /// still sends nothing for one more interval, the socket closes with
  /// 1001 (going away), like `dart:io`. Off (null) by default.
  @override
  Duration? get pingInterval => _pingInterval;

  @override
  set pingInterval(Duration? interval) {
    _pingInterval = interval;
    _pinger?.cancel();
    _pinger = null;
    if (_state == WebSocket.closed ||
        interval == null ||
        interval <= Duration.zero) {
      return;
    }
    _heard = _conn.server.now;
    _pinged = false;
    _pinger = Timer.periodic(interval, (Timer _) => _checkAlive(interval));
  }

  void _checkAlive(Duration interval) {
    if (_state != WebSocket.open) return;
    int quiet = _conn.server.now - _heard;
    if (quiet < interval.inMilliseconds) {
      _pinged = false;
      return;
    }
    if (_pinged) {
      _closeWith(WebSocketStatus.goingAway, '');
      return;
    }
    _pinged = true;
    _conn.wsFrame(_ping, const <int>[]);
  }

  /// The socket gives no error events: [onError] is never called.
  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    if (_listened) throw StateError('Stream has already been listened to.');
    _listened = true;
    _Listener sub = _Listener(this, onData, onDone);
    _sub = sub;
    _resumed();
    return sub;
  }

  /// Sends a [String] as a text message, a `List<int>` as binary. After
  /// [close], or once the socket is closed, the message is dropped.
  @override
  void add(dynamic data) {
    if (data is String) {
      if (_state != WebSocket.open) return;
      // encoded straight into the out buffer, no encoded copy
      if (!_conn.wsText(data, _cap)) {
        // the client does not read: drop it (policy violation)
        _closeCode = WebSocketStatus.policyViolation;
        _conn.destroy();
      }
    } else if (data is List<int>) {
      // a value that is not a byte would go out cut to 8 bits
      checkBytes(data);
      _send(_binary, data);
    } else {
      throw ArgumentError.value(data, 'data', 'must be a String or List<int>');
    }
  }

  @override
  void addUtf8Text(List<int> bytes) {
    checkBytes(bytes);
    _send(_text, bytes);
  }

  /// An error is not sent to the client, like `dart:io`.
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<dynamic> stream) async {
    await for (dynamic data in stream) {
      add(data);
    }
  }

  /// Starts the close handshake with [code] and [reason]. The future
  /// completes when the socket is closed.
  @override
  Future<void> close([int? code, String? reason]) {
    if (_reserved(code)) {
      throw WebSocketException('Reserved status code $code');
    }
    List<int> text = utf8.encode(reason ?? '');
    if (text.length > 123) {
      throw WebSocketException('Reason is longer than 123 bytes');
    }
    if (_state == WebSocket.open) {
      _state = WebSocket.closing;
      _sendClose(code, text);
    }
    return done;
  }

  @override
  Future<void> get done => _done.future;

  /// For the server: it stops, the client gets 1001 (going away).
  void goingAway() {
    if (_state != WebSocket.open) return;
    _state = WebSocket.closing;
    _sendClose(WebSocketStatus.goingAway, const <int>[]);
  }

  void _send(int opcode, List<int> data) {
    if (_state != WebSocket.open) return;
    if (_conn.unsent + data.length > _cap) {
      // the client does not read: drop it (policy violation)
      _closeCode = WebSocketStatus.policyViolation;
      _conn.destroy();
      return;
    }
    _conn.wsFrame(opcode, data);
  }

  void _sendClose(int? code, List<int> reason) {
    closingSince = max(1, _conn.server.now);
    if (code == null) {
      _conn.wsFrame(_close, const <int>[]);
      return;
    }
    _conn.wsFrame(_close, <int>[code >> 8, code & 0xff, ...reason]);
  }

  /// A protocol error: close with [code], then the connection closes.
  void _closeWith(int code, String reason) {
    _closeCode ??= code;
    _closeReason ??= reason;
    if (_state == WebSocket.open) {
      _state = WebSocket.closing;
      _sendClose(code, utf8.encode(reason));
    }
    _conn.closeAfterSend();
  }

  // ---- frames from the client ----

  /// Parses frames from b[at, end). Returns where it stopped: a frame that
  /// is not whole waits for more bytes.
  int parse(Uint8List b, int at, int end) {
    while (end - at >= 2 && _state != WebSocket.closed) {
      int b0 = b[at];
      int b1 = b[at + 1];
      bool fin = b0 & 0x80 != 0;
      int opcode = b0 & 0x0f;
      if (b0 & 0x70 != 0 || b1 & 0x80 == 0) {
        // no extension is agreed, and a client must mask
        _closeWith(WebSocketStatus.protocolError, '');
        return end;
      }
      int len = b1 & 0x7f;
      int head = 6;
      if (len == 126) {
        if (end - at < 4) return at;
        len = b[at + 2] << 8 | b[at + 3];
        head = 8;
      } else if (len == 127) {
        if (end - at < 10) return at;
        if (b[at + 2] & 0x80 != 0) {
          _closeWith(WebSocketStatus.protocolError, '');
          return end;
        }
        len = 0;
        for (int i = 2; i < 10; i++) {
          len = len << 8 | b[at + i];
        }
        head = 14;
      }
      bool control = opcode >= 8;
      if (control && (!fin || len > 125)) {
        _closeWith(WebSocketStatus.protocolError, '');
        return end;
      }
      if (len > _max || (_frags?.length ?? 0) + len > _max) {
        _closeWith(WebSocketStatus.messageTooBig, '');
        return end;
      }
      if (end - at < head + len) return at;
      int start = at + head;
      _unmask(b, start, start + len, start - 4);
      at = start + len;
      _heard = _conn.server.now;
      if (fin && _fragOp == 0 && (opcode == _text || opcode == _binary)) {
        // a whole message in one frame: decoded or copied from the read
        // buffer, with no view in between
        _whole(opcode, b, start, at);
      } else {
        // a view of the read buffer: it is only good until parse returns
        _frame(fin, opcode, Uint8List.sublistView(b, start, at));
      }
    }
    return at;
  }

  /// A message in one frame, at b[start, end).
  void _whole(int opcode, Uint8List b, int start, int end) {
    if (_state != WebSocket.open) return;
    if (opcode == _binary) return _queue(b.sublist(start, end));
    if (end - start <= 32) {
      // short ASCII text (most chat-like messages): no decoder call
      int all = 0;
      for (int i = start; i < end; i++) {
        all |= b[i];
      }
      if (all < 0x80) return _queue(String.fromCharCodes(b, start, end));
    }
    String text;
    try {
      text = end - start < _long
          ? _utf8.convert(b, start, end)
          : utf8.decode(Uint8List.sublistView(b, start, end));
    } on FormatException {
      return _closeWith(WebSocketStatus.invalidFramePayloadData, '');
    }
    _queue(text);
  }

  static const Utf8Decoder _utf8 = Utf8Decoder();

  /// From this size, the decoder of dox_convert is faster than the one of
  /// the SDK, also with the view that it needs.
  static const int _long = 64;

  /// Unmasks b[start, end) in place with the 4 mask bytes at [mask]. The
  /// frame is whole and its bytes are read only once, so the read buffer
  /// can hold the payload: no copy for a text message.
  static void _unmask(Uint8List b, int start, int end, int mask) {
    int i = start;
    if (end - start >= 32) {
      // 8 bytes a step once i is 8-aligned in the buffer
      int to = start + (-(b.offsetInBytes + start) & 7);
      for (; i < to; i++) {
        b[i] ^= b[mask + ((i - start) & 3)];
      }
      // the mask as a little endian word, turned to start at byte i
      int r = ((i - start) & 3) * 8;
      int k32 =
          b[mask] | b[mask + 1] << 8 | b[mask + 2] << 16 | b[mask + 3] << 24;
      if (r != 0) k32 = (k32 >> r | k32 << (32 - r)) & 0xffffffff;
      int k = k32 | k32 << 32;
      int words = (end - i) >> 3;
      Uint64List w = Uint64List.view(b.buffer, b.offsetInBytes + i, words);
      for (int j = 0; j < words; j++) {
        w[j] ^= k;
      }
      i += words << 3;
    }
    // a plain loop: a switch on the mask byte compiles to much slower code
    for (; i < end; i++) {
      b[i] ^= b[mask + ((i - start) & 3)];
    }
  }

  /// [data] is a view of the read buffer: what is kept after this call
  /// is copied.
  void _frame(bool fin, int opcode, Uint8List data) {
    switch (opcode) {
      case 0:
        BytesBuilder? frags = _frags;
        if (_fragOp == 0 || frags == null) {
          return _closeWith(WebSocketStatus.protocolError, '');
        }
        frags.add(data);
        if (fin) {
          int op = _fragOp;
          _dropFrags();
          _message(op, frags.takeBytes(), owned: true);
        } else if (!_holdFrag(data.length)) {
          return;
        }
      case _text || _binary:
        if (_fragOp != 0) {
          return _closeWith(WebSocketStatus.protocolError, '');
        }
        if (fin) return _message(opcode, data);
        _fragOp = opcode;
        // copy: true, the view is not good after parse returns
        _frags = BytesBuilder()..add(data);
        _holdFrag(data.length);
      case _close:
        _peerClose(data);
      case _ping:
        // a client that sends pings but reads no pongs: while one pong
        // waits past [pongCap] unsent bytes, only the last ping is kept,
        // and its pong goes out once the unsent bytes are under the cap
        // (RFC 6455 5.5.3: a pong may answer only the last ping), so
        // pongs can not fill the memory
        if (_pongOut) {
          // a control frame holds at most 125 bytes
          (_pongDue ??= Uint8List(125)).setRange(0, data.length, data);
          _pongLen = data.length;
          break;
        }
        _pong1(data);
      case _pong:
        break;
      default:
        _closeWith(WebSocketStatus.protocolError, '');
    }
  }

  /// [data] is a view of the read buffer unless [owned]: then a binary
  /// message is copied.
  void _message(int opcode, Uint8List data, {bool owned = false}) {
    if (_state != WebSocket.open) return;
    if (opcode == _binary) {
      return _queue(owned ? data : Uint8List.fromList(data));
    }
    String text;
    try {
      text = utf8.decode(data);
    } on FormatException {
      return _closeWith(WebSocketStatus.invalidFramePayloadData, '');
    }
    _queue(text);
  }

  void _queue(Object message) {
    if (_dropping) return;
    if (_inbox.isEmpty && !_delivering && _taking) {
      // the app takes messages and none waits: to the listener at once,
      // no queue and no microtask. The echoes of a read still go out in
      // one send (the flush is a microtask after the read).
      // finally: a zone whose error handler throws must not leave the
      // socket stuck in delivering
      _delivering = true;
      try {
        _sub!.data(message);
      } finally {
        _delivering = false;
      }
      if (_ended) _maybeDone();
      return;
    }
    _held += _size(message);
    if (_inbox.isEmpty) scheduleMicrotask(_deliver);
    _inbox.add(message);
  }

  /// Gives the messages that wait, all of a read in one microtask, while
  /// the app takes them: a listener that pauses in its handler stops it
  /// at once (the controller is sync).
  void _deliver() {
    if (_delivering) return;
    _delivering = true;
    bool wasHolding = holding;
    // messages that came before a close still count, like dart:io;
    // [_finish] runs after this microtask. The listener may have closed
    // the socket (eg. an echo over the backlog limit): then the stream is
    // closed, no more messages
    try {
      while (_inbox.isNotEmpty && _taking) {
        Object message = _inbox.removeFirst();
        _held -= _size(message);
        _sub!.data(message);
      }
    } finally {
      _delivering = false;
    }
    if (wasHolding && !holding) _conn.readAgain();
    _maybeDone();
  }

  /// done for the listener, once: the socket is closed and it took all
  /// messages
  void _maybeDone() {
    if (!_ended || _doneSent || _inbox.isNotEmpty || !_taking) return;
    _doneSent = true;
    _sub!.done();
  }

  void _peerClose(Uint8List data) {
    if (data.length == 1) {
      return _closeWith(WebSocketStatus.protocolError, '');
    }
    int code = WebSocketStatus.noStatusReceived;
    String reason = '';
    if (data.length >= 2) {
      code = data[0] << 8 | data[1];
      if (_reserved(code) || code > 4999) {
        return _closeWith(WebSocketStatus.protocolError, '');
      }
      try {
        reason = utf8.decode(Uint8List.sublistView(data, 2));
      } on FormatException {
        return _closeWith(WebSocketStatus.invalidFramePayloadData, '');
      }
    }
    _closeCode ??= code;
    _closeReason ??= reason;
    if (_state == WebSocket.open) {
      // echo the code and reason (like dart:io), then the server closes
      // the TCP connection
      _state = WebSocket.closing;
      _sendClose(
        code == WebSocketStatus.noStatusReceived ? null : code,
        data.length > 2 ? Uint8List.sublistView(data, 2) : const <int>[],
      );
    }
    _conn.closeAfterSend();
  }

  /// For the connection: it is gone. The socket is closed.
  void gone() {
    if (_state == WebSocket.closed) return;
    _state = WebSocket.closed;
    _closeCode ??= WebSocketStatus.abnormalClosure;
    _closeReason ??= '';
    _pinger?.cancel();
    _pinger = null;
    if (_fragHeld != 0) _dropFrags();
    // the listener closed it while it took a message (eg. an echo over
    // the backlog limit): no more messages, like before
    if (_delivering) _inbox.clear();
    if (_inbox.isEmpty) return _finish();
    // the messages of the last read still go to the listener first
    scheduleMicrotask(_finish);
  }

  void _finish() {
    // the messages the app did not take go first, then done: now if the
    // listener takes them, else when it comes or resumes
    _ended = true;
    _deliver();
    _held = 0;
    _done.complete();
  }

  /// Codes a server may not send, the same as `dart:io`.
  static bool _reserved(int? code) {
    return code != null &&
        (code < WebSocketStatus.normalClosure ||
            code == WebSocketStatus.reserved1004 ||
            code == WebSocketStatus.noStatusReceived ||
            code == WebSocketStatus.abnormalClosure ||
            (code > WebSocketStatus.internalServerError && code < 3000) ||
            code > 4999);
  }
}

/// The subscription of a [DoxWebSocket]: the socket calls the handlers
/// directly, in the zone of [DoxWebSocket.listen].
class _Listener implements StreamSubscription<dynamic> {
  _Listener(
    this._ws,
    void Function(dynamic data)? handleData,
    void Function()? handleDone,
  ) : _zone = Zone.current {
    onData(handleData);
    onDone(handleDone);
  }

  final DoxWebSocket _ws;
  final Zone _zone;
  void Function(dynamic data)? _onData;
  void Function()? _onDone;

  /// pause calls not resumed yet
  int pauses = 0;

  /// cancelled, or done was sent: no more events
  bool cancelled = false;

  static final Future<void> _cancelled = Future<void>.value();

  @override
  void onData(void Function(dynamic data)? handleData) {
    _onData = handleData == null
        ? null
        : _zone.registerUnaryCallback<void, dynamic>(handleData);
  }

  /// The socket gives no error events: the handler is never called.
  @override
  void onError(Function? handleError) {}

  @override
  void onDone(void Function()? handleDone) {
    _onDone = handleDone == null
        ? null
        : _zone.registerCallback<void>(handleDone);
  }

  @override
  void pause([Future<void>? resumeSignal]) {
    if (cancelled) return;
    pauses++;
    resumeSignal?.whenComplete(resume);
  }

  @override
  void resume() {
    if (cancelled || pauses == 0) return;
    pauses--;
    if (pauses == 0) _ws._resumed();
  }

  @override
  bool get isPaused => pauses > 0;

  @override
  Future<void> cancel() {
    if (!cancelled) {
      cancelled = true;
      _onData = null;
      _onDone = null;
      _ws._cancelled();
    }
    return _cancelled;
  }

  @override
  Future<E> asFuture<E>([E? futureValue]) {
    if (futureValue == null && null is! E) {
      throw ArgumentError.notNull('futureValue');
    }
    E value = futureValue as E;
    Completer<E> completer = Completer<E>();
    _onDone = () => completer.complete(value);
    return completer.future;
  }

  /// A message for the handler.
  void data(Object message) {
    void Function(dynamic data)? handler = _onData;
    if (handler != null) _zone.runUnaryGuarded<dynamic>(handler, message);
  }

  /// The socket is closed and every message was given: the last event.
  void done() {
    void Function()? handler = _onDone;
    cancelled = true;
    _onData = null;
    _onDone = null;
    if (handler != null) _zone.runGuarded(handler);
  }
}
