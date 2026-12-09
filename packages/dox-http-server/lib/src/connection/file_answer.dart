part of 'connection.dart';

/// A file as the answer of an HTTP/1.1 connection: the head goes in the
/// out buffer, then the file bytes go to the socket with sendfile (with
/// TLS, and on Windows, they are read and sent).
///
/// A mixin: its fields stay in the connection object (see [OutBuffer]).
mixin FileAnswer on OutBuffer {
  // what the file answer uses of the connection
  int get fd;
  Pointer<Void> get ssl;
  DoxHttpRequest? get _req;
  set _closeAfter(bool value);
  set _blocked(bool value);
  set lastActive(int value);
  set _wroteAt(int value);
  void destroy();
  bool _owns(DoxHttpResponse res);
  void _writeHead(DoxHttpResponse res, int length);
  bool _tlsWrite(Uint8List bytes);
  void _answered();

  /// the connection has bytes to send (or a file): the server flushes it
  void _dirty();

  /// the file being sent after the out buffer, -1: none
  int _fileFd = -1;
  int _filePos = 0;
  int _fileLeft = 0;
  String _filePath = '';
  Completer<void>? _fileSent;
  static final Int64List _offset = Int64List(1);

  /// The head of [res], then [length] bytes of the file [fd] from [start]
  /// with sendfile. [sent] completes when all is sent.
  void sendFile(
    DoxHttpResponse res,
    int fd,
    String path,
    int start,
    int length,
    Completer<void> sent,
  ) {
    if (!_owns(res)) {
      c.close(fd);
      sent.completeError(
        const HttpException('The client is gone before the file was sent'),
      );
      return;
    }
    int status = res.statusCode;
    bool noBody =
        (status >= 100 && status < 200) || status == 204 || status == 304;
    _writeHead(res, noBody ? -2 : length);
    _fileFd = fd;
    _filePath = path;
    _filePos = start;
    _fileLeft = noBody || res.request.method == 'HEAD' ? 0 : length;
    _fileSent = sent;
    if (_fileLeft == 0) _fileDone(null);
    _dirty();
  }

  /// Sends file bytes until the socket is full. true when the file is
  /// all sent (or failed): the answer is done.
  bool _pumpFile() {
    if (ssl != nullptr || c.isWindows) return _pumpFileTls();
    Int64List offset = _offset;
    while (_fileLeft > 0) {
      offset[0] = _filePos;
      int n = c.sendfile(
        fd,
        _fileFd,
        offset,
        _fileLeft < 1 << 20 ? _fileLeft : 1 << 20,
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
      if (n == 0) {
        // the file got shorter: the client must see a cut answer
        _closeAfter = true;
        _fileDone(FileSystemException('The file could not be sent', _filePath));
        return true;
      }
      _filePos += n;
      _fileLeft -= n;
      lastActive = _wroteAt = server.now;
    }
    _fileDone(null);
    return true;
  }

  /// Windows (no sendfile): sends [part], keeps what did not go in the out
  /// buffer. false when the socket is full (or the connection failed).
  bool _sendPart(Uint8List part) {
    int at = 0;
    while (at < part.length) {
      int n = c.send(fd, Uint8List.sublistView(part, at));
      if (n < 0) {
        int err = c.errno();
        if (err == c.eIntr) continue;
        if (err != c.eAgain) {
          destroy();
          return false;
        }
        _blocked = true;
        addOut(Uint8List.sublistView(part, at));
        return false;
      }
      at += n;
      lastActive = server.now;
    }
    return true;
  }

  /// [_pumpFile] for TLS and Windows: no sendfile, the bytes are read
  /// (and go through BoringSSL with TLS)
  bool _pumpFileTls() {
    Uint8List buf = server.fileBuffer;
    while (_fileLeft > 0) {
      int want = _fileLeft < buf.length ? _fileLeft : buf.length;
      int n = c.pread(_fileFd, buf, want, _filePos);
      if (n < 0 && c.errno() == c.eIntr) continue;
      if (n <= 0) {
        // the file got shorter or can not be read: a cut answer
        _closeAfter = true;
        _fileDone(FileSystemException('The file could not be sent', _filePath));
        return true;
      }
      _filePos += n;
      _fileLeft -= n;
      lastActive = _wroteAt = server.now;
      // the socket is full: the next EPOLLOUT sends the rest
      Uint8List part = Uint8List.sublistView(buf, 0, n);
      if (ssl != nullptr ? !_tlsWrite(part) : !_sendPart(part)) return false;
    }
    _fileDone(null);
    return true;
  }

  void _fileDone(Object? error) {
    if (_fileFd >= 0) c.close(_fileFd);
    _fileFd = -1;
    _fileLeft = 0;
    Completer<void>? sent = _fileSent;
    _fileSent = null;
    if (sent != null) {
      if (error == null) {
        sent.complete();
      } else {
        sent.completeError(error);
      }
    }
    if (_req != null) _answered();
  }
}
