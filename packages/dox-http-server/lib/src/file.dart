import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_http_server/src/libc.dart' as c;

/// A file that is open, with its size and change time, ready for
/// `DoxHttpResponse.addOpened`. The bytes go from the page cache to the
/// socket with `sendfile`: none come through Dart. Windows has no
/// `sendfile`, so there the bytes come through Dart.
final class DoxFile {
  DoxFile._(this.path, this._fd, this.length, this._changed) : bytes = null {
    _finalizer.attach(this, _fd, detach: this);
  }

  DoxFile._kept(this.path, Uint8List this.bytes, this._changed)
    : length = bytes.length,
      _fd = -1;

  static final Finalizer<int> _finalizer = Finalizer<int>(c.close);

  final String path;
  final int length;
  final int _changed;
  int _fd;

  /// The whole file when it comes from memory ([openCached]): there is no
  /// file descriptor then, and [take] throws.
  final Uint8List? bytes;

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
  static DoxFile? open(List<String> paths) {
    for (String path in paths) {
      if (path.contains('\x00')) return null;
    }
    String key = paths.length == 1 ? paths[0] : paths.join('\x00');
    int now = _clock.elapsedMilliseconds;
    _Found? found = _found[key];
    if (found != null && found.until > now && _mainThere(paths, found)) {
      DoxFile? hit;
      try {
        hit = _one(paths[found.index]);
      } on FileSystemException {
        hit = null;
      }
      if (hit != null) return hit;
      // the file it found went away: look again
      _found.remove(key);
    }
    DoxFile? file = _scan(paths);
    if (file != null) {
      // ponytail: clear when full, an LRU if many paths churn
      if (_found.length >= _max) _found.clear();
      _found[key] = _Found(paths.indexOf(file.path), now + _ttl);
    }
    return file;
  }

  /// Like [open], but a file of at most [maxCached] bytes is kept in
  /// memory, and a later call gives it from there: one `stat` checks that
  /// it is still the same file (device, size, inode, change and modify
  /// time), and there is no open, read or close. A file is kept only when
  /// it did not change in the last 2 seconds, so a file that is being
  /// written is not kept half done. At most 16 MB per isolate; a full
  /// cache is cleared. Not on Windows.
  static DoxFile? openCached(List<String> paths) {
    if (c.isWindows) return open(paths);
    for (String path in paths) {
      if (path.contains('\x00')) return null;
    }
    String key = paths.length == 1 ? paths[0] : paths.join('\x00');
    _Found? found = _found[key];
    if (found != null &&
        found.until > _clock.elapsedMilliseconds &&
        _mainThere(paths, found)) {
      DoxFile? hit = _fromMemory(paths[found.index]);
      if (hit != null) return hit;
    }
    DoxFile? file = open(paths);
    return file == null ? null : _keep(file);
  }

  /// the largest file that [openCached] keeps in memory
  static const int maxCached = 128 * 1024;
  static const int _maxTotal = 16 << 20;
  static const int _settleNs = 2000000000;
  static final Map<String, _Content> _memory = <String, _Content>{};
  static int _total = 0;

  static DoxFile? _fromMemory(String path) {
    _Content? kept = _memory[path];
    if (kept == null) return null;
    if (c.statFile(path) != kept.version) {
      _drop(path);
      return null;
    }
    return DoxFile._kept(path, kept.bytes, kept.changed);
  }

  /// [file], or the same file from memory when it may be kept
  static DoxFile _keep(DoxFile file) {
    int n = file.length;
    c.FileVersion? version = n > maxCached ? null : c.fstatFile(file._fd);
    _Content? old = _memory[file.path];
    if (old != null && version != null && old.version == version) {
      // the same file still: no read again
      file.close();
      return DoxFile._kept(file.path, old.bytes, old.changed);
    }
    _drop(file.path);
    if (version == null || version.size != n) return file;
    int nowNs = DateTime.now().microsecondsSinceEpoch * 1000;
    if (nowNs - max(version.mtime, version.ctime) < _settleNs) return file;
    Uint8List bytes = Uint8List(n);
    if (n > 0 && c.pread(file._fd, bytes, n, 0) != n) return file;
    // ponytail: clear when full (entries or bytes), an LRU if many files
    // churn. Clear, not stop: files that nobody asks for any more (an old
    // build, uploads) must not hold the room for ever.
    if (_memory.length >= _max || _total + n > _maxTotal) {
      _memory.clear();
      _total = 0;
    }
    _memory[file.path] = _Content(bytes, version, file._changed);
    _total += n;
    file.close();
    return DoxFile._kept(file.path, bytes, file._changed);
  }

  static void _drop(String path) {
    _Content? old = _memory.remove(path);
    if (old != null) _total -= old.bytes.length;
  }

  /// Which of the paths [open] found, for [_ttl] ms. A hit opens that one
  /// path only: no open and stat of the other paths, no close of the
  /// first. A file that gets a `.br` or `.gz` next to it is seen at the
  /// latest after [_ttl] ms.
  static final Map<String, _Found> _found = <String, _Found>{};
  static final Stopwatch _clock = Stopwatch()..start();
  static const int _ttl = 1000;
  static const int _max = 1024;

  /// `paths[0]` must be there, also when a `.br` or `.gz` was found: one
  /// `stat` for it then. Windows has no [c.statFile]: it looks again.
  static bool _mainThere(List<String> paths, _Found found) =>
      found.index == 0 || (!c.isWindows && c.statFile(paths[0]) != null);

  static DoxFile? _scan(List<String> paths) {
    DoxFile? main = _one(paths[0]);
    if (main == null || paths.length == 1) return main;
    for (int i = 1; i < paths.length; i++) {
      DoxFile? other;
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

  static DoxFile? _one(String path) {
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
    return DoxFile._(path, f.fd, f.size, f.ms);
  }
}

final class _Found {
  _Found(this.index, this.until);

  final int index;
  final int until;
}

final class _Content {
  _Content(this.bytes, this.version, this.changed);

  final Uint8List bytes;
  final c.FileVersion version;
  final int changed;
}
