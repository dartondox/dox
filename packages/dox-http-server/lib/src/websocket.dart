import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;
import 'package:dox_http_server/src/connection.dart';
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
  DoxWebSocket._(this._conn, this.protocol, this._max) {
    _messages
      ..onListen = _resumed
      ..onResume = _resumed
      ..onCancel = _cancelled;
  }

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

  /// sync: [_deliver] gives all messages of a read in one microtask, so
  /// the echoes of a pipelined read go out in one send
  final StreamController<dynamic> _messages = StreamController<dynamic>(
    sync: true,
  );

  /// messages the app did not take yet: [_deliver] gives them only while
  /// it takes them, so the controller never buffers and [_held] is exact
  final ListQueue<Object> _inbox = ListQueue<Object>();
  bool _delivering = false;

  /// bytes of the messages in [_inbox]: over 1 MiB the socket is not
  /// read (backpressure, like dart:io), until the app takes them
  int _held = 0;

  int get _cap => max(4 * _max, 1024 * 1024);

  /// For the connection: true while it must not read. 1 MiB whatever the
  /// message limit: a message in parts goes on when the app takes them.
  bool get holding => _held > 1024 * 1024;

  void _resumed() {
    if (_inbox.isNotEmpty) scheduleMicrotask(_deliver);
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

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _messages.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  /// Sends a [String] as a text message, a `List<int>` as binary. After
  /// [close], or once the socket is closed, the message is dropped.
  @override
  void add(dynamic data) {
    if (data is String) {
      _send(_text, utf8.encode(data));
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
      int m = at + head - 4;
      Uint8List data = Uint8List(len);
      for (int i = 0; i < len; i++) {
        data[i] = b[m + 4 + i] ^ b[m + (i & 3)];
      }
      at += head + len;
      _heard = _conn.server.now;
      _frame(fin, opcode, data);
    }
    return at;
  }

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
          _fragOp = 0;
          _frags = null;
          _message(op, frags.takeBytes());
        }
      case _text || _binary:
        if (_fragOp != 0) {
          return _closeWith(WebSocketStatus.protocolError, '');
        }
        if (fin) return _message(opcode, data);
        _fragOp = opcode;
        _frags = BytesBuilder(copy: false)..add(data);
      case _close:
        _peerClose(data);
      case _ping:
        // through [_send]: a client that sends pings but reads no pongs
        // hits the backlog limit (1008), like one that reads no messages
        _send(_pong, data);
      case _pong:
        break;
      default:
        _closeWith(WebSocketStatus.protocolError, '');
    }
  }

  void _message(int opcode, Uint8List data) {
    if (_state != WebSocket.open) return;
    if (opcode == _binary) return _queue(data);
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
    while (_inbox.isNotEmpty &&
        _messages.hasListener &&
        !_messages.isPaused &&
        !_messages.isClosed) {
      Object message = _inbox.removeFirst();
      _held -= _size(message);
      _messages.add(message);
    }
    _delivering = false;
    if (wasHolding && !holding) _conn.readAgain();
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
    // the listener closed it while it took a message (eg. an echo over
    // the backlog limit): no more messages, like before
    if (_delivering) _inbox.clear();
    if (_inbox.isEmpty) return _finish();
    // the messages of the last read still go to the listener first
    scheduleMicrotask(_finish);
  }

  void _finish() {
    // the messages the app did not take wait in the controller, before
    // the end
    while (_inbox.isNotEmpty && !_messages.isClosed) {
      _messages.add(_inbox.removeFirst());
    }
    _held = 0;
    // not awaited: with no listener the close future never completes
    unawaited(_messages.close());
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
