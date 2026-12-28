import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/upload_temp_files.dart';
import 'package:dox_core/http/request_state.dart';

/// Answers `503 Service Unavailable` when the rest of the middleware
/// and the controller take longer than [duration].
///
/// ```
/// Route.get('report', <dynamic>[
///   RequestTimeout(Duration(seconds: 30)),
///   reportController.show,
/// ]);
/// Route.get('report', reportController.show).timeout(Duration(seconds: 30));
/// ```
///
/// For every route, add it to `globalMiddleware`. The error is a normal
/// `HttpStatusException(503)` with the code `request_timeout`, so the
/// `ExceptionHandler` renders it, and reports it like every 5xx.
///
/// Dart can not stop a running Future. The controller keeps running in
/// the background, and its late result is dropped. It can not write to
/// the answer any more. `AfterResponse` work may run while it still
/// runs. The upload temp files stay until it ends.
class RequestTimeout implements IDoxNextMiddleware {
  const RequestTimeout(this.duration);

  /// the longest time the request may take
  final Duration duration;

  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    Future<DoxResponse> work = next();
    try {
      return await work.timeout(duration);
    } on TimeoutException {
      RequestState.of(req.httpRequest).timedOut = true;

      /// the late handler may still read the upload temp files
      keepTempFilesUntil(req.httpRequest, work.then((_) {}, onError: (_) {}));
      throw HttpStatusException(
        HttpStatus.serviceUnavailable,
        message: 'The request took too long',
        errorCode: 'request_timeout',
      );
    }
  }
}
