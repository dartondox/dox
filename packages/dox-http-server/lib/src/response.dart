import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/src/detached.dart';
import 'package:dox_http_server/src/exchange.dart';
import 'package:dox_http_server/src/file.dart';
import 'package:dox_io/libc.dart' as c;
import 'package:dox_http_server/src/headers.dart';
import 'package:dox_http_server/src/request.dart';

/// [HttpResponse] of the epoll server.
///
/// The body is kept in memory and sent on [close]. A [flush], or an
/// [addStream] that passes [streamAt] bytes, sends the head: the body then
/// goes out in parts (chunked, or up to the content length). At most
/// [window] bytes wait in the connection: [flush] and [addStream] wait
/// for room, so a big body never sits in memory.
class DoxHttpResponse implements HttpResponse {
  DoxHttpResponse(this.request)
    : headers = DoxHttpHeaders.response(
        request.connection.server.defaultResponseHeaders,
      );

  final DoxHttpRequest request;

  Exchange get _conn => request.connection;

  @override
  final DoxHttpHeaders headers;

  /// [addStream] starts a streamed answer from this many body bytes
  static const int streamAt = 64 * 1024;

  /// most bytes that wait in the connection while a body streams
  static const int window = 1024 * 1024;

  int _statusCode = HttpStatus.ok;
  String _reasonPhrase = '';

  @override
  int get statusCode => _statusCode;

  @override
  /// 100 to 999, like dart:io (a code that is not 3 digits would break the
  /// status line). A 1xx answer closes the connection after it (the
  /// client still waits for a final answer). `101` is only for a head that
  /// [detachSocket] writes (dart:io's `WebSocketTransformer` does that):
  /// as a normal answer it would make a proxy open a tunnel, so it goes
  /// out as 500. HTTP/2 has no 1xx final answer: 200 to 999. Else
  /// [ArgumentError].
  set statusCode(int code) {
    if (headers.sent) return;
    int min = request.protocolVersion == '2.0' ? 200 : 100;
    if (code < min || code > 999) {
      throw ArgumentError.value(code, 'statusCode', 'must be $min to 999');
    }
    _statusCode = code;
  }

  /// a 101 that is not a [detachSocket]: 500 (see [statusCode])
  void _no101() {
    if (_statusCode == HttpStatus.switchingProtocols) {
      _statusCode = HttpStatus.internalServerError;
    }
  }

  @override
  String get reasonPhrase => _reasonPhrase;

  @override
  set reasonPhrase(String phrase) {
    if (headers.sent) return;
    _reasonPhrase = checkHeaderValue(phrase);
  }

  @override
  bool bufferOutput = true;

  @override
  Duration? deadline;

  List<Cookie>? _cookies;

  @override
  List<Cookie> get cookies => _cookies ??= <Cookie>[];

  /// true when a cookie was added
  bool get hasCookies => _cookies?.isNotEmpty ?? false;

  Encoding? _encoding;

  @override
  Encoding get encoding {
    Encoding? set = _encoding;
    if (set != null) return set;
    ContentType? type = headers.contentType;
    if (identical(type, _encodingOf)) return _encodingFor;
    String? charset = type?.charset;
    Encoding found = charset == null
        ? latin1
        : Encoding.getByName(charset) ?? latin1;
    _encodingOf = type;
    return _encodingFor = found;
  }

  /// the encoding of the last [ContentType] asked: most answers share one
  static ContentType? _encodingOf;
  static Encoding _encodingFor = latin1;

  @override
  set encoding(Encoding value) => _encoding = value;

  @override
  int get contentLength => headers.contentLength;

  @override
  set contentLength(int length) => headers.contentLength = length;

  @override
  bool get persistentConnection => headers.persistentConnection;

  @override
  set persistentConnection(bool keep) => headers.persistentConnection = keep;

  @override
  HttpConnectionInfo? get connectionInfo => request.connectionInfo;

  /// The buffered body: most answers are one part, kept as it came (no
  /// builder). [_more] takes over from the second part.
  Uint8List? _one;
  BytesBuilder? _more;

  int get _bodyLength => _more?.length ?? _one?.length ?? 0;

  void _bodyAdd(List<int> data) {
    BytesBuilder? more = _more;
    if (more != null) return more.add(data);
    Uint8List? one = _one;
    if (one == null && data is Uint8List) {
      _one = data;
      return;
    }
    more = _more = BytesBuilder(copy: false);
    if (one != null) more.add(one);
    _one = null;
    more.add(data);
  }

  /// no body (shared: a Uint8List(0) can not change). dox takes the body
  /// again after each JSON answer, to give its buffer back.
  static final Uint8List _empty = Uint8List(0);

  Uint8List _bodyTake() {
    Uint8List? one = _one;
    if (one != null) {
      _one = null;
      return one;
    }
    BytesBuilder? more = _more;
    return more == null ? _empty : more.takeBytes();
  }

  void _bodyClear() {
    _one = null;
    _more = null;
  }

  bool _closed = false;
  bool _gone = false;
  bool _streaming = false;

  /// bytes a streamed body with a content length may still have (-1: no
  /// content length)
  int _left = -1;

  Completer<HttpResponse>? _done;

  /// Stops the source of [addStream], null when none runs. The client left:
  /// the Future of [addStream] ends when the source stopped, with the error
  /// of its cancel.
  void Function()? _stopSource;

  /// true after [close]
  bool get isClosed => _closed;

  /// true once the status and the headers went out
  bool get headSent => headers.sent;

  /// true when a streamed answer has room for more, so a [flush] would
  /// complete at once. Before the first [flush] it is false.
  bool get hasRoom => _streaming && !_gone && _conn.unsent <= window;

  /// true once the client is gone before the answer was sent
  bool get isGone => _gone;

  Completer<void>? _goneWait;

  /// For the server: called like [gone] completes, with no Future
  void Function()? onGone;

  /// Completes when the client is gone (it reset the stream, or the
  /// connection died) before the answer was sent. Never completes for an
  /// answer that ends normally.
  Future<void> get gone {
    if (_gone) return Future<void>.value();
    return (_goneWait ??= Completer<void>()).future;
  }

  bool _readEnded = false;
  Completer<void>? _leftWait;

  /// Completes when the client closed its side of the connection, and at
  /// the latest with [done]. A half close counts too: the answer can still
  /// reach that client.
  Future<void> get clientLeft {
    if (_readEnded) return Future<void>.value();
    Completer<void> left = _leftWait ??= Completer<void>();
    return Future.any(<Future<void>>[left.future, done]);
  }

  /// For the connection: the client sends nothing more.
  void markReadEnded() {
    _readEnded = true;
    Completer<void>? left = _leftWait;
    if (left != null && !left.isCompleted) left.complete();
  }

  DoxHttpHeaders? _trailers;

  /// Trailers: HTTP/2 sends them after the body (gRPC puts its status
  /// there). HTTP/1.1 drops them. Set them before [close].
  DoxHttpHeaders get trailers => _trailers ??= DoxHttpHeaders.empty();

  /// For the server: [name] is [value] in the trailers. With no trailer
  /// set yet, they share the lines of [shared] until a change (the same
  /// OK status of every gRPC call), and nothing new is made.
  void setTrailer(String name, String value, DoxHttpHeaders shared) {
    DoxHttpHeaders? t = _trailers;
    if (t == null || t.lines.isEmpty) {
      _trailers = DoxHttpHeaders.response(shared);
    } else {
      t.set(name, value);
    }
  }

  /// the trailers when one was set, for the connection
  DoxHttpHeaders? get trailersOrNull {
    DoxHttpHeaders? t = _trailers;
    return t == null || t.lines.isEmpty ? null : t;
  }

  /// Sends [length] bytes of [file] from [start] as the body, with
  /// `sendfile`: no file byte comes through Dart, and only as fast as the
  /// client reads (on Windows the bytes come through Dart). Closes the
  /// response. The Future completes when all is
  /// sent. It fails with an [HttpException] when the client leaves first,
  /// and with a [FileSystemException] when the file got shorter (the
  /// answer is then cut).
  ///
  /// With `autoCompress`, a file of more than 256 bytes and less than
  /// [streamAt] bytes (not a 206 or a `content-range`) is read and sent
  /// like a buffered body, so it gets gzip under the same rules, like
  /// dox_http_native.
  Future<void> addOpened(DoxFile file, {int start = 0, int? length}) {
    if (_closed) throw StateError('StreamSink is closed');
    if (_streaming || _bodyLength > 0) {
      throw StateError('addOpened after a body was written');
    }
    int n = length ?? file.length - start;
    RangeError.checkValueInInterval(start, 0, file.length, 'start');
    RangeError.checkValueInInterval(n, 0, file.length - start, 'length');
    _checkCookies();
    _no101();
    Uint8List? kept = file.bytes;
    if (kept != null) return _addKept(kept, start, n);
    int fd = file.take();
    _closed = true;
    if (_gone) {
      c.close(fd);
      _complete();
      return Future<void>.error(
        const HttpException('The client is gone before the file was sent'),
      );
    }
    // gzip is decided before a read: only a file that gets it comes into
    // Dart, the others go out with sendfile
    if (_conn.server.autoCompress &&
        n > 256 &&
        n < streamAt &&
        _conn.gzipFile(this)) {
      Uint8List bytes = Uint8List(n);
      int got = c.pread(fd, bytes, n, start);
      c.close(fd);
      if (got != n) {
        _closed = false;
        return Future<void>.error(
          FileSystemException('The file could not be sent', file.path),
        );
      }
      _closed = false;
      // the connection gzips it like any buffered body
      add(bytes);
      _end();
      return Future<void>.value();
    }
    headers.contentLength = n;
    Completer<void> sent = Completer<void>();
    _conn.sendFile(this, fd, file.path, start, n, sent);
    return sent.future.whenComplete(_complete);
  }

  /// A file from memory ([DoxFile.openCached]): a buffered body, so the
  /// head and the body go out in one write. gzip follows the rules of a
  /// file: only under [streamAt] bytes.
  Future<void> _addKept(Uint8List kept, int start, int n) {
    if (_gone) {
      _closed = true;
      _complete();
      return Future<void>.error(
        const HttpException('The client is gone before the file was sent'),
      );
    }
    noGzip =
        !(_conn.server.autoCompress &&
            n > 256 &&
            n < streamAt &&
            _conn.gzipFile(this));
    headers.contentLength = n;
    if (n > 0) _bodyAdd(Uint8List.sublistView(kept, start, start + n));
    _end();
    return Future<void>.value();
  }

  /// For the connection: this body is a file that must not get gzip.
  bool noGzip = false;

  /// A WebSocket upgrade took the connection: this answer is done.
  void upgraded() {
    _closed = true;
    _bodyClear();
    _complete();
  }

  /// the body so far, for the connection
  Uint8List takeBody() => _bodyTake();

  /// For the connection: the client is gone (or the server closed).
  /// Writes are dropped from now on, [addStream] cancels its source and
  /// [done] completes (with no error).
  void markGone() {
    if (_gone) return;
    _gone = true;
    Completer<void>? goneWait = _goneWait;
    if (goneWait != null && !_closed) goneWait.complete();
    void Function()? goneCall = onGone;
    onGone = null;
    if (goneCall != null && !_closed) goneCall();
    _bodyClear();
    _endSource();
    _complete();
  }

  void _endSource() {
    void Function()? stop = _stopSource;
    _stopSource = null;
    stop?.call();
  }

  void _complete() {
    Completer<HttpResponse>? done = _done;
    if (done != null && !done.isCompleted) done.complete(this);
  }

  @override
  void add(List<int> data) {
    if (_closed) throw StateError('StreamSink is closed');
    if (data.isEmpty || _gone) return;
    checkBytes(data);
    if (!_streaming) {
      _bodyAdd(data);
      // like dart:io: with bufferOutput false each part goes out now
      if (!bufferOutput) _startStream();
      return;
    }
    if (_left >= 0) {
      if (data.length > _left) {
        throw HttpException(
          'Content size exceeds specified contentLength. '
          '${headers.contentLength - _left + data.length} bytes written '
          'while expected ${headers.contentLength}.',
        );
      }
      _left -= data.length;
    }
    _conn.streamPart(this, data);
  }

  @override
  void write(Object? object) {
    String text = '$object';
    if (text.isEmpty) return;
    Encoding to = encoding;
    // ASCII is the same in UTF-8 and latin1: one buffer (the encoder
    // makes a worst-case buffer and then a copy)
    Uint8List? bytes = identical(to, utf8) || identical(to, latin1)
        ? _ascii(text)
        : null;
    add(bytes ?? to.encode(text));
  }

  /// [text] as bytes when it is all ASCII, else null. It checks first
  /// and makes no buffer for other text (it stops at the first non-ASCII
  /// character), so that text costs no more than the encoder alone.
  static Uint8List? _ascii(String text) {
    int n = text.length;
    for (int i = 0; i < n; i++) {
      if (text.codeUnitAt(i) > 0x7f) return null;
    }
    Uint8List out = Uint8List(n);
    for (int i = 0; i < n; i++) {
      out[i] = text.codeUnitAt(i);
    }
    return out;
  }

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      write(objects.join(separator));

  @override
  void writeln([Object? object = '']) => write('$object\n');

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void addError(Object error, [StackTrace? stackTrace]) {
    Completer<HttpResponse>? done = _done;
    if (done == null || done.isCompleted) return;
    done.completeError(error, stackTrace);
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) {
    if (_closed) throw StateError('StreamSink is closed');
    Completer<void> finished = Completer<void>();
    late StreamSubscription<List<int>> sub;
    sub = stream.listen(
      (List<int> chunk) {
        try {
          add(chunk);
          if (!_streaming && _bodyLength >= streamAt) _startStream();
        } catch (e, s) {
          _stopSource = null;
          cancelSource(sub).ignore();
          _failed();
          finished.completeError(e, s);
          return;
        }
        if (_streaming && _conn.unsent > window && !_gone) {
          sub.pause(_conn.room());
        }
      },
      onError: (Object e, StackTrace s) {
        _stopSource = null;
        cancelSource(sub).ignore();
        _failed();
        finished.completeError(e, s);
      },
      onDone: () {
        _stopSource = null;
        if (!finished.isCompleted) finished.complete();
      },
    );
    // In the zone of the caller: an error can not go from the zone of the
    // connection to a zone with its own error handler.
    _stopSource = Zone.current.bindCallback(
      () => finished.complete(cancelSource(sub)),
    );
    // the client left before the body
    if (_gone) _endSource();
    return finished.future;
  }

  /// Cancels [source]. All errors are in the Future, also one that
  /// `cancel()` throws. A source that waits (eg. an `async*` function) can
  /// fail long after the cancel.
  static Future<void> cancelSource(
    StreamSubscription<List<int>> source,
  ) async => await source.cancel();

  /// [addStream] failed: a started body is cut, else 500 is sent
  void _failed() {
    if (_gone || _closed) return;
    if (_streaming) {
      _closed = true;
      _conn.endStream(this, ok: false);
      _complete();
      return;
    }
    _bodyClear();
    _statusCode = HttpStatus.internalServerError;
    headers.contentLength = -1;
    headers.removeAll(HttpHeaders.contentTypeHeader);
    _end();
  }

  /// the app asked for chunked (shelf sets `transfer-encoding: chunked`):
  /// a body with no length then goes chunked, like dart:io, not with a
  /// content-length. HTTP/1.1 only, not for an answer with no body.
  bool _chunkedAsked() =>
      headers.chunkedTransferEncoding &&
      headers.contentLength < 0 &&
      request.protocolVersion == '1.1' &&
      request.method != 'HEAD' &&
      _statusCode >= 200 &&
      _statusCode != 204 &&
      _statusCode != 304;

  void _startStream() {
    _checkCookies();
    _no101();
    int length = headers.contentLength;
    // a HEAD answer has no body: its length is only a header
    if (request.method == 'HEAD') length = -1;
    if (length >= 0 && _bodyLength > length) {
      throw HttpException(
        'Content size exceeds specified contentLength. '
        '$_bodyLength bytes written while expected $length.',
      );
    }
    _left = length < 0 ? -1 : length - _bodyLength;
    _streaming = true;
    _conn.startStream(this, _bodyTake());
    headers.sent = true;
  }

  void _checkCookies() {
    if (!hasCookies) return;
    for (Cookie cookie in cookies) {
      checkHeaderValue(cookie.toString());
    }
  }

  @override
  Future<void> flush() {
    if (_closed || _gone || _stopSource != null) return Future<void>.value();
    if (!_streaming) {
      try {
        _startStream();
      } catch (e, s) {
        return Future<void>.error(e, s);
      }
    }
    if (_gone || _conn.unsent <= window) return Future<void>.value();
    return _conn.room();
  }

  @override
  Future<HttpResponse> close() {
    _end();
    return done;
  }

  /// [close] with no Future: nothing waits for it, so the request is not
  /// kept alive until a microtask runs. Errors go to [done].
  void end() => _end();

  void _end() {
    if (_closed) return;
    if (!_streaming) {
      try {
        _checkCookies();
      } catch (_) {
        // nothing went out: the body is dropped, so an error answer that
        // follows does not carry it
        _bodyClear();
        rethrow;
      }
    }
    _closed = true;
    if (_gone) return _complete();
    _no101();
    // no throw here: cookies are checked above, and there is no length
    if (!_streaming && _chunkedAsked()) _startStream();
    if (!_streaming) {
      _conn.finish(this);
    } else if (_left > 0) {
      // fewer bytes than the content length: the client sees a cut body
      _conn.endStream(this, ok: false);
      _done ??= Completer<HttpResponse>();
      addError(
        HttpException(
          'Content size below specified contentLength. '
          '${headers.contentLength - _left} bytes written but expected '
          '${headers.contentLength}.',
        ),
      );
      return;
    } else {
      _conn.endStream(this, ok: true);
    }
    _complete();
  }

  @override
  Future<HttpResponse> get done {
    Completer<HttpResponse>? done = _done;
    if (done == null) {
      if (_closed || _gone) {
        // complete now: Future.value completes in a microtask (a callback
        // entry, a closure and a context on every answer)
        return (Completer<HttpResponse>.sync()..complete(this)).future;
      }
      done = _done = Completer<HttpResponse>();
    }
    return done.future;
  }

  @override
  Future<void> redirect(
    Uri location, {
    int status = HttpStatus.movedTemporarily,
  }) {
    statusCode = status;
    headers.set(HttpHeaders.locationHeader, location.toString());
    return close();
  }

  /// The app takes the connection: see [DoxDetachedSocket]. A buffered
  /// body that was not sent is dropped.
  @override
  Future<Socket> detachSocket({bool writeHeaders = true}) =>
      DoxDetachedSocket.detach(this, writeHeaders);
}
