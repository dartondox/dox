import 'dart:io';

import 'package:dox_http_server/src/libc.dart' as c;

/// A file that is open, with its size and change time, ready for
/// `DartResponse.addOpened`. The bytes go from the page cache to the
/// socket with `sendfile`: none come through Dart. Windows has no
/// `sendfile`, so there the bytes come through Dart.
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
    ({int fd, int size, int ms})? f = c.openFile(path);
    if (f == null) {
      int err = c.openFileError;
      if (err == 0) return null;
      throw FileSystemException(
        'Can not open the file',
        path,
        OSError('', err),
      );
    }
    return DartFile._(path, f.fd, f.size, f.ms);
  }
}
