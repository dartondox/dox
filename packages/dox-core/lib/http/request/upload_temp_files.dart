import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';

/// the temp files of each request that has big uploads. a request with no
/// upload never gets an entry.
final Expando<List<File>> _temps = Expando<List<File>>();

/// handler Futures that still run after the answer was given (a request
/// timeout). The files stay until they end.
final Expando<List<Future<void>>> _late = Expando<List<Future<void>>>();

/// the temp files of this isolate that are not deleted yet. A stop deletes
/// them (see [deleteTempFilesNow]).
final Set<File> _live = <File>{};

/// the name that `FormDataVisitor` gives to a temp file
final RegExp _tempName = RegExp(
  r'^dox-upload-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\.tmp$',
);

/// [work] still runs although the request got its answer (see
/// `RequestTimeout`). The temp files of [req] are kept until it ends. Does
/// nothing for a request with no temp file. A [work] that never ends keeps
/// the files for ever, like a handler that never ends.
void keepTempFilesUntil(HttpRequest req, Future<void> work) {
  if (_temps[req] == null) return;
  (_late[req] ??= <Future<void>>[]).add(work);
}

/// remember a temp file of [req]. it is deleted by [releaseTempFiles].
void keepTempFile(HttpRequest req, File file) {
  (_temps[req] ??= <File>[]).add(file);
  _live.add(file);
}

/// call this when the handler of [req] has ended (or failed). the files are
/// deleted when the response is done and the `AfterResponse` work has run
/// (`AfterResponse` work that never ends keeps them for ever).
/// The response can be done early (the client left), so `done` alone is
/// not a safe time: the handler may still read the files.
/// safe to call many times.
void releaseTempFiles(HttpRequest req) {
  List<File>? files = _temps[req];
  if (files == null) return;
  _temps[req] = null;
  _deleteLater(req, files, _late[req]);
}

Future<void> _deleteLater(
  HttpRequest req,
  List<File> files,
  List<Future<void>>? late,
) async {
  try {
    await req.response.done;
  } catch (_) {
    /// the answer failed (eg. the client left)
  }
  await AfterResponse.flushed();
  if (late != null) {
    for (Future<void> work in late) {
      try {
        await work;
      } catch (_) {
        /// an error of the late handler is not ours
      }
    }
  }
  for (File file in files) {
    try {
      await file.delete();
    } catch (_) {
      /// already moved by `store()`/`moveTo()`, or already gone
    }
    _live.remove(file);
  }
}

/// delete each temp file of this isolate that is still there. The last step
/// of a stop: the process can exit right after it, so it does not wait for
/// [releaseTempFiles], and a handler or `AfterResponse` work that still runs
/// loses its files. Sync, so nothing runs between the deletes.
void deleteTempFilesNow() {
  for (File file in _live) {
    try {
      file.deleteSync();
    } catch (_) {
      /// moved, or already gone
    }
  }
  _live.clear();
}

/// delete the temp files that a process left when it was killed: a crash,
/// no memory left, SIGKILL. Only files with the exact name of a temp file,
/// last written more than 24 hours ago: other processes share the folder.
/// A link is never followed. It gives no error.
///
/// Sync on purpose. Never list a folder with the async `Directory.list()`:
/// when the isolate ends while it runs (a `dox serve` reload, the end of a
/// test file), the Dart VM uses memory that is freed, and the process
/// crashes.
void sweepOldTempFiles() {
  try {
    DateTime limit = DateTime.now().subtract(const Duration(hours: 24));
    for (FileSystemEntity entity in Directory.systemTemp.listSync(
      followLinks: false,
    )) {
      // the plain check first: a `Uri` for each file of a big folder is slow
      if (entity is! File ||
          !entity.path.contains('dox-upload-') ||
          !_tempName.hasMatch(entity.uri.pathSegments.last)) {
        continue;
      }
      try {
        if (entity.statSync().modified.isBefore(limit)) {
          entity.deleteSync();
        }
      } catch (_) {
        /// gone, or of another user
      }
    }
  } catch (_) {
    /// the folder can not be read
  }
}
