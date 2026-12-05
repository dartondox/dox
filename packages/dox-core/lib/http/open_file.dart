import 'dart:async';
import 'dart:io';

import 'package:dox_core/server/dox_server.dart';

/// A file the server opened, sent with no byte through Dart: the Rust
/// file pool of dox_http_native, or sendfile of dox_http_server. Each
/// server adapter has its own kind.
abstract base class OpenFile {
  /// true when the server of [res] sends files itself
  static bool supports(HttpResponse res) => DoxServer.adapter.owns(res);

  /// Opens the first of `paths[1..]` that is there, else `paths[0]`.
  /// null when `paths[0]` is not there (or no regular file), a
  /// [FileSystemException] when it can not be opened. Needs [supports].
  static FutureOr<OpenFile?> open(
    HttpRequest req,
    List<String> paths, {
    String folder = '',
  }) => DoxServer.adapter.openFile(req, paths, folder);

  String get path;
  int get length;
  DateTime get modified;

  /// Closes the file when it is not sent.
  void close();

  /// Sends [length] bytes from [start] as the body of [res], and closes it.
  Future<void> send(HttpResponse res, int start, int length);
}
