import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/http_request_body.dart';
import 'package:dox_core/http/request/upload_temp_files.dart';
import 'package:mime/mime.dart';
import 'package:string_scanner/string_scanner.dart';

/// files up to this size stay in memory, bigger ones go to a temp file.
const int multipartMemoryLimit = 1024 * 1024;

/// how many first bytes of a file on disk stay in memory as
/// `RequestFile.head`. The file type is in the first 32 bytes, but a JPEG
/// keeps its image size after the photo metadata (EXIF, up to 64 KB),
/// and `@Dimensions` needs it.
const int fileHeadSize = 128 * 1024;

class FormDataVisitor {
  final HttpRequest request;

  /// request body, already wrapped with the size limit
  final Stream<List<int>> body;

  static final RegExp _token = RegExp(
    r'[^()<>@,;:"\\/[\]?={} \t\x00-\x1F\x7F]+',
  );
  static final RegExp _whitespace = RegExp(r'(?:(?:\r\n)?[ \t]+)*');

  /// a backslash only matches the `\\.` branch. when both branches can
  /// take it, a long run of backslashes backtracks for hours (ReDoS).
  static final RegExp _quotedString = RegExp(r'"(?:[^"\\\x00-\x1F\x7F]|\\.)*"');
  static final RegExp _quotedPair = RegExp(r'\\(.)');

  final Map<String, dynamic> inputs = <String, dynamic>{};

  /// every part in order, also repeated keys (a DTO reads these)
  final List<MapEntry<String, Object>> parts = <MapEntry<String, Object>>[];

  /// the parts with an empty filename (`filename=""`): a file input with no
  /// file. null when there are none, so most forms make no set.
  Set<MapEntry<String, Object>>? unselectedFiles;

  /// fails when the body stream fails (eg. 413). the mime parser only
  /// reports body errors on the outer stream, never on the open part,
  /// so a part reader must also watch this or it waits forever.
  /// made in the zone of [process]: an error of a future does not pass
  /// to a listener in another error zone.
  late final Completer<bool> _failed;

  /// the multipart boundary. read from the request when null.
  final String? boundary;

  /// the most bytes of all text fields and in-memory files of one body
  /// together. The size limit of the body (eg. `maxMultipartSize`) counts
  /// the bytes on disk too, so without this one a body of many small parts
  /// could hold all of them in memory before the app checks the request.
  /// A file that does not fit goes to a temp file. A text field that does
  /// not fit gets 413.
  final int memoryLimit;

  /// bytes of this body in memory so far (see [memoryLimit])
  int _inMemory = 0;

  /// The most parts of one body. More get 413. Each part costs a header
  /// parse and a stream of its own, much more than its few bytes.
  final int maxParts;

  /// parts of this body so far (see [maxParts])
  int _parts = 0;

  FormDataVisitor(
    this.request,
    this.body, {
    this.boundary,
    this.memoryLimit = 10 * 1024 * 1024,
    this.maxParts = 1000,
  });

  /// read the parts one by one. a part must be fully read before the
  /// next one arrives, so the whole body is never held in memory.
  /// A body that is not valid multipart throws a [BadRequestException].
  Future<void> process() async {
    String? separator =
        boundary ?? request.headers.contentType?.parameters['boundary'];
    if (separator == null || separator.isEmpty) {
      throw BadRequestException(message: 'Multipart body has no boundary');
    }

    /// The mime parser throws some errors (eg. a space in a header name)
    /// in its stream callback. No `await` gets such an error: it goes to
    /// the zone, and the parser stops, so the request would wait for
    /// ever. This zone gets the error and fails the body with it, which
    /// ends the open reads. The completer `done` is made outside the
    /// zone, because an error of a future does not leave an error zone.
    Completer<void> done = Completer<void>();
    runZonedGuarded(
      () {
        _failed = Completer<bool>()..future.ignore();
        _process(separator).then(
          done.complete,
          onError: (Object error, StackTrace stackTrace) {
            done.completeError(_badBody(error), stackTrace);
          },
        );
      },
      (Object error, StackTrace stackTrace) {
        _fail(_badBody(error), stackTrace);
      },
    );
    return done.future;
  }

  /// an error of the mime parser is the fault of the client: a 400.
  /// A `FormatException` is a part header that is not UTF-8.
  static Object _badBody(Object error) {
    if (error is MimeMultipartException || error is FormatException) {
      return BadRequestException(message: 'Multipart body is not valid');
    }
    return error;
  }

  Future<void> _process(String separator) async {
    MimeMultipartTransformer transformer = MimeMultipartTransformer(separator);
    _closing = utf8.encode('\r\n--$separator--');

    await for (MimeMultipart formItem in _guard<MimeMultipart>(
      _watch(body).transform(transformer),
    )) {
      if (++_parts > maxParts) HttpBody.tooManyFields(request);
      String? partHeaders = formItem.headers['content-disposition'];
      if (partHeaders == null) {
        throw BadRequestException(
          message: 'Multipart part has no Content-Disposition',
        );
      }
      String? contentType = formItem.headers['content-type'];

      Map<String, String> data;
      try {
        data = _parseFormDataContentDisposition(partHeaders);
      } on FormatException {
        throw BadRequestException(
          message: 'Multipart part has a bad Content-Disposition',
        );
      }

      String? inputName = data['name'];
      if (inputName != null) {
        Object value;
        String? filename = data['filename'];
        if (filename == null || filename.isEmpty) {
          value = await _readText(formItem);
        } else {
          value = await _readFile(formItem, filename, contentType.toString());
        }
        inputs[inputName] = value;
        MapEntry<String, Object> part = MapEntry<String, Object>(
          inputName,
          value,
        );
        parts.add(part);
        if (filename != null && filename.isEmpty) {
          (unselectedFiles ??= Set<MapEntry<String, Object>>.identity()).add(
            part,
          );
        }
      } else {
        await _guard(formItem).drain<void>();
      }
    }
  }

  /// a text field, counted in [memoryLimit]
  Future<String> _readText(MimeMultipart part) async {
    BytesBuilder buffer = BytesBuilder(copy: false);
    await for (List<int> chunk in _guard(part)) {
      _inMemory += chunk.length;
      if (_inMemory > memoryLimit) throw PayloadTooLargeException();
      buffer.add(chunk);
    }
    return DoxUtf8.decode(buffer.takeBytes(), allowMalformed: true);
  }

  /// keep small files in memory. once a file passes
  /// [multipartMemoryLimit], or all parts in memory pass [memoryLimit],
  /// write it to a temp file instead.
  /// the temp file is deleted when the request is handled (see
  /// `releaseTempFiles`).
  Future<RequestFile> _readFile(
    MimeMultipart part,
    String filename,
    String filetype,
  ) async {
    BytesBuilder buffer = BytesBuilder(copy: false);
    RandomAccessFile? raf;
    File? temp;
    int length = 0;
    Uint8List? head;
    try {
      await for (List<int> chunk in _guard(part)) {
        length += chunk.length;
        if (raf != null && head != null && head.length < fileHeadSize) {
          // the first chunks were small: the head takes more of this one
          head = _headOf(head, chunk);
        }
        if (raf == null &&
            (length > multipartMemoryLimit ||
                _inMemory + length > memoryLimit)) {
          temp = File(
            '${Directory.systemTemp.path}/dox-upload-${uuid.v4()}.tmp',
          );
          keepTempFile(request, temp);
          raf = await temp.open(mode: FileMode.write);
          Uint8List first = buffer.takeBytes();
          head = _headOf(first, chunk);
          await raf.writeFrom(first);
        }
        if (raf != null) {
          /// awaiting each write pauses the socket when the disk is slow
          await raf.writeFrom(chunk);
        } else {
          buffer.add(chunk);
        }
      }
    } finally {
      await raf?.close();
    }
    if (temp == null) _inMemory += length;
    return RequestFile(
      filename: filename,
      filetype: filetype,
      length: length,
      bytes: temp == null ? buffer.takeBytes() : null,
      file: temp,
      head: head,
    );
  }

  /// a copy of the first [fileHeadSize] bytes of [first], then [chunk].
  /// a copy, so the 1 MB [first] buffer is not kept alive.
  static Uint8List _headOf(Uint8List first, List<int> chunk) {
    BytesBuilder out = BytesBuilder();
    out.add(
      first.length > fileHeadSize
          ? Uint8List.sublistView(first, 0, fileHeadSize)
          : first,
    );
    int take = fileHeadSize - out.length;
    if (take > 0) out.add(chunk.length > take ? chunk.sublist(0, take) : chunk);
    return out.takeBytes();
  }

  /// `CRLF--boundary--`, the end mark of the body. The parser takes it as
  /// the end only after a line break (or at the start of the body).
  List<int> _closing = const <int>[];

  /// pass the body through up to the end mark, and mark [_failed] when it
  /// fails. A body that ends with no closing boundary (a cut upload) also
  /// fails: the mime parser reports it on the outer stream only, so a
  /// reader that waits for the open part would wait for ever.
  ///
  /// The bytes after the end mark (the epilogue) are read, so the size
  /// limit still counts them, but the parser does not get them. When a
  /// body has no parts, the parser stops at the first byte after the end
  /// mark and never ends, so the request would wait for ever.
  Stream<List<int>> _watch(Stream<List<int>> source) async* {
    bool closed = false;
    try {
      /// `await for`, not `yield*`: yield* forwards errors without throwing
      await for (List<int> chunk in source) {
        if (closed) continue;
        int end = _closingEnd(chunk);
        if (end < 0) {
          yield chunk;
          continue;
        }
        closed = true;
        if (end > 0) yield chunk.sublist(0, end);

        /// the line break that ends the mark, for the parser
        yield const <int>[0x0D, 0x0A];
      }
      if (!closed) {
        _fail(
          BadRequestException(message: 'Multipart body is cut'),
          StackTrace.current,
        );
      }
      _ended = true;
      _failStuckRead();
    } catch (error, stackTrace) {
      _fail(error, stackTrace);
      rethrow;
    }
  }

  void _fail(Object error, StackTrace stackTrace) {
    if (!_failed.isCompleted) _failed.completeError(error, stackTrace);
  }

  /// true when the parser got the whole body
  bool _ended = false;

  /// the reads of [_guard] so far, and true while one waits
  int _reads = 0;
  bool _reading = false;

  /// Fail a read that can never end. When the end mark comes right after
  /// the headers of a part, [_watch] takes it as the end, but the parser
  /// takes it as text of the part and never ends the part.
  /// After [_ended] the parser holds all that a read can get, and gives it
  /// in microtasks. A timer runs after them, so a read that still waits
  /// then gets nothing.
  void _failStuckRead() {
    if (!_reading) return;
    int read = _reads;
    Timer.run(() {
      if (_reading && _reads == read) {
        _fail(
          BadRequestException(message: 'Multipart body is not valid'),
          StackTrace.current,
        );
      }
    });
  }

  /// how many bytes of [_closing] match so far. It stays between the
  /// chunks, because the end mark can be split. It starts at 2: the body
  /// start counts as after a line break.
  int _matched = 2;

  /// where the end mark ends in [chunk], -1 when it does not. Spaces and
  /// tabs before the last `--` are fine, as in the parser: it ends there
  /// too, and never reads the bytes after its end.
  int _closingEnd(List<int> chunk) {
    List<int> mark = _closing;
    int dashes = mark.length - 2;
    int matched = _matched;
    for (int i = 0; i < chunk.length; i++) {
      int byte = chunk[i];
      if (byte == mark[matched]) {
        if (++matched == mark.length) return i + 1;
      } else if (matched != dashes || (byte != 0x20 && byte != 0x09)) {
        /// the mark has a CR only at its start, so a new match can only
        /// start at this byte
        matched = byte == 0x0D ? 1 : 0;
      }
    }
    _matched = matched;
    return -1;
  }

  /// read a part (or the parts), but stop with the body error if the
  /// body fails. a body error cancels the iterator, which ends a waiting
  /// `moveNext`. so there is no race per chunk.
  Stream<T> _guard<T>(Stream<T> part) async* {
    StreamIterator<T> iterator = StreamIterator<T>(part);
    Object? error;
    StackTrace? stackTrace;
    _failed.future
        .then<void>(
          (_) {},
          onError: (Object e, StackTrace s) {
            error = e;
            stackTrace = s;
            return iterator.cancel();
          },
        )
        .ignore();
    try {
      while (true) {
        _reads++;
        _reading = true;
        Future<bool> next = iterator.moveNext();
        if (_ended) _failStuckRead();
        bool more = await next;
        _reading = false;
        if (!more) break;
        yield iterator.current;
      }
    } finally {
      _reading = false;
      await iterator.cancel();
    }
    if (error != null) Error.throwWithStackTrace(error!, stackTrace!);
  }

  /// reference from `shelf_multipart` package
  /// https://pub.dev/packages/shelf_multipart
  Map<String, String> _parseFormDataContentDisposition(String header) {
    StringScanner scanner = StringScanner(header);
    scanner
      ..scan(_whitespace)
      ..expect(_token);

    /// RFC 7578 section 4.2: each part of a form is `form-data`
    if (scanner.lastMatch![0]!.toLowerCase() != 'form-data') {
      throw const FormatException('The disposition type is not form-data');
    }

    Map<String, String> params = <String, String>{};

    while (scanner.scan(';')) {
      /// `expect`, not `scan`: with no name there is no match to read
      scanner
        ..scan(_whitespace)
        ..expect(_token);
      String key = scanner.lastMatch![0]!;
      scanner.expect('=');

      String value;
      if (scanner.scan(_token)) {
        value = scanner.lastMatch![0]!;
      } else {
        scanner.expect(_quotedString, name: 'quoted string');
        String string = scanner.lastMatch![0]!;

        value = string
            .substring(1, string.length - 1)
            .replaceAllMapped(_quotedPair, (Match match) => match[1]!);
      }

      scanner.scan(_whitespace);
      params[key] = value;
    }

    scanner.expectDone();
    return params;
  }
}
