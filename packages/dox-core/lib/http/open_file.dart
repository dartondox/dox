import 'dart:async';
import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart'
    show DoxFile, DoxHttpResponse;
import 'package:dox_http_native/dox_http_native.dart'
    show NativeFile, NativeRequest, NativeResponse;

/// A file the server opened, sent with no byte through Dart: the Rust
/// file pool of dox_http_native, or sendfile of dox_http_server.
sealed class OpenFile {
  /// true when the server of [res] sends files itself
  static bool supports(HttpResponse res) =>
      res is NativeResponse || res is DoxHttpResponse;

  /// Opens the first of `paths[1..]` that is there, else `paths[0]`.
  /// null when `paths[0]` is not there (or no regular file), a
  /// [FileSystemException] when it can not be opened. Needs [supports].
  static FutureOr<OpenFile?> open(
    HttpRequest req,
    List<String> paths, {
    String folder = '',
  }) {
    if (req.response is DoxHttpResponse) {
      DoxFile? file = DoxFile.open(paths);
      return file == null ? null : _Dart(file);
    }
    FutureOr<NativeFile?> opening = NativeFile.open(
      paths,
      folder: folder,
      request: req is NativeRequest ? req : null,
    );
    if (opening is NativeFile?) {
      return opening == null ? null : _Native(opening);
    }
    return opening.then(
      (NativeFile? file) => file == null ? null : _Native(file),
    );
  }

  String get path;
  int get length;
  DateTime get modified;

  /// Closes the file when it is not sent.
  void close();

  /// Sends [length] bytes from [start] as the body of [res], and closes it.
  Future<void> send(HttpResponse res, int start, int length);
}

final class _Native extends OpenFile {
  _Native(this.file);

  final NativeFile file;

  @override
  String get path => file.path;
  @override
  int get length => file.length;
  @override
  DateTime get modified => file.modified;
  @override
  void close() => file.close();
  @override
  Future<void> send(HttpResponse res, int start, int length) =>
      (res as NativeResponse).addOpened(file, start: start, length: length);
}

final class _Dart extends OpenFile {
  _Dart(this.file);

  final DoxFile file;

  @override
  String get path => file.path;
  @override
  int get length => file.length;
  @override
  DateTime get modified => file.modified;
  @override
  void close() => file.close();
  @override
  Future<void> send(HttpResponse res, int start, int length) =>
      (res as DoxHttpResponse).addOpened(file, start: start, length: length);
}
