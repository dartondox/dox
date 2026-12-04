import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/src/libc.dart' as c;

/// A file that is open, with its size and change time, ready for
/// `DartResponse.addOpened`. The bytes go from the page cache to the
/// socket with `sendfile`: none come through Dart.
final class DartFile {
  DartFile._(this.path, this._fd, this.length, this._changed) {
    _finalizer.attach(this, _fd, detach: this);
  }

  static final Finalizer<int> _finalizer = Finalizer<int>(c.close);

  final String path;
  final int length;
  final int _changed;
  int _fd;

  DateTime get modified => DateTime.fromMillisecondsSinceEpoch(_changed);

  /// Closes the file when it is not sent.
  void close() {
    if (_fd < 0) return;
    c.close(take());
  }

  /// The file descriptor for the connection, which closes it.
  int take() {
    int fd = _fd;
    if (fd < 0) throw StateError('The file is closed or sent');
    _fd = -1;
    _finalizer.detach(this);
    return fd;
  }

  static final Uint8List _stat = Uint8List(c.statSize);

  /// Opens the first of `paths[1..]` that is there, else `paths[0]`.
  /// `paths[0]` must be there: null when it is not (or is no regular
  /// file), a [FileSystemException] when it can not be opened.
  static DartFile? open(List<String> paths) {
    for (String path in paths) {
      if (path.contains('\x00')) return null;
    }
    DartFile? main = _one(paths[0]);
    if (main == null || paths.length == 1) return main;
    for (int i = 1; i < paths.length; i++) {
      DartFile? other;
      try {
        other = _one(paths[i]);
      } on FileSystemException {
        continue;
      }
      if (other != null) {
        main.close();
        return other;
      }
    }
    return main;
  }

  static DartFile? _one(String path) {
    Uint8List name = Uint8List.fromList(<int>[...utf8.encode(path), 0]);
    int fd = c.open(name.address, c.oRdOnly | c.oCloExec);
    if (fd < 0) {
      int err = c.errno();
      if (err == c.eNoEnt || err == c.eNotDir) return null;
      throw FileSystemException(
        'Can not open the file',
        path,
        OSError('', err),
      );
    }
    ByteData st = ByteData.sublistView(_stat);
    if (c.fstat(fd, _stat.address) != 0 ||
        st.getUint32(c.statModeAt, Endian.host) & 0xf000 != 0x8000) {
      c.close(fd);
      return null;
    }
    int size = st.getInt64(c.statSizeAt, Endian.host);
    int ms =
        st.getInt64(c.statMtimeAt, Endian.host) * 1000 +
        st.getInt64(c.statMtimeAt + 8, Endian.host) ~/ 1000000;
    return DartFile._(path, fd, size, ms);
  }
}
