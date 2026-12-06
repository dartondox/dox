import 'dart:async';
import 'dart:io';

import 'package:dox_core/http/http_cors_handler.dart';
import 'package:dox_core/http/http_response_handler.dart';
import 'package:dox_core/middleware/etag.dart';
import 'package:dox_annotation/server.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:dox_core/utils/request_header.dart';

/// A folder of files served under a path prefix, see `Route.staticFiles`.
class StaticFolder {
  StaticFolder(
    String prefix,
    String folder, {
    this.maxAge,
    String? domain,
    this.precompressed = false,
  }) : domain = domain?.toLowerCase(),
       prefix = Uri(path: prefix).pathSegments
           .where((String s) => s.isNotEmpty)
           .toList(),
       root = p.normalize(p.absolute(folder));

  /// the prefix as path segments: `/assets/` gives `['assets']`
  final List<String> prefix;

  /// the folder as an absolute path
  final String root;

  /// sent as `Cache-Control: public, max-age=...` when set
  final Duration? maxAge;

  /// the host of `Route.domain` (lower case), or null for every host
  final String? domain;

  /// true: when the client accepts it, send `name.br` or `name.gz` that
  /// is next to the file, and not the file
  final bool precompressed;

  /// true when the folder serves [host] (the `Host` header). The domain
  /// may have a port (`localhost:3000`) or not, like a domain route.
  bool servesHost(String? host) {
    String? want = domain;
    if (want == null) return true;
    if (host == null) return false;
    host = host.toLowerCase();
    if (want == host) return true;
    int end = host.startsWith('[') ? host.indexOf(']') + 1 : 0;
    int colon = host.indexOf(':', end);
    return colon != -1 && want == host.substring(0, colon);
  }

  /// the file for [segments] (the decoded request path), or null when the
  /// path is not under [prefix] or is not safe. `..`, `.env` and other
  /// dot names, empty segments (`a//b`, a trailing `/`) and `\` are
  /// refused, so no file outside [root] and no hidden file is sent.
  /// The one dot name allowed is a `.well-known` folder at the top of
  /// [root] (ACME challenges, security.txt). Dot names inside it are
  /// still refused. On Windows, `~` (8.3 short names) and `:` (data
  /// streams) are refused too.
  File? fileFor(List<String> segments) {
    if (segments.length <= prefix.length) return null;
    for (int i = 0; i < prefix.length; i++) {
      if (segments[i] != prefix[i]) return null;
    }
    List<String> rest = segments.sublist(prefix.length);
    for (int i = 0; i < rest.length; i++) {
      String s = rest[i];
      if (i == 0 && s == '.well-known') continue;
      if (s.isEmpty ||
          s.startsWith('.') ||
          s.contains('/') ||
          s.contains('\\') ||
          s.contains('\x00') ||
          // Windows: `ENV~1` is the 8.3 short name of `.env`, and `a:b`
          // names an alternate data stream
          (Platform.isWindows && (s.contains('~') || s.contains(':')))) {
        return null;
      }
    }
    // every segment is checked above (no separator, no dot name, not
    // empty), so the joined path is under [root]: no normalize needed
    return File('$root${p.separator}${rest.join(p.separator)}');
  }
}

/// Sends a file of [folders] for a GET or HEAD request that matched no
/// route. true when a file was sent, false when none of the folders has
/// one (the caller then sends 404).
Future<bool> httpStaticHandler(
  HttpRequest req,
  List<StaticFolder> folders,
) async {
  List<String> segments;
  try {
    segments = req.uri.pathSegments;
  } on FormatException {
    /// `%ff` and other codes that are not UTF-8
    return false;
  } on ArgumentError {
    return false;
  }
  String? host = firstRequestHeader(req.headers, HttpHeaders.hostHeader);
  for (StaticFolder folder in folders) {
    if (!folder.servesHost(host)) continue;
    File? file = folder.fileFor(segments);
    if (file == null) continue;
    if (DoxServer.adapter.owns(req.response)) {
      List<(String, String)> order = folder.precompressed
          ? _packedOrder(req)
          : const <(String, String)>[];
      FutureOr<ServerFile?> opening;
      ServerFile? opened;
      try {
        opening = DoxServer.adapter.openFile(req, <String>[
          file.path,
          for ((String, String) one in order) '${file.path}${one.$2}',
        ], folder.root);
        opened = opening is Future<ServerFile?> ? await opening : opening;
      } on FileSystemException {
        continue;
      }
      if (opened == null) continue;
      String? coding;
      for ((String, String) one in order) {
        if (opened.path == '${file.path}${one.$2}') coding = one.$1;
      }
      _sendWith(
        req,
        file,
        opened.length,
        opened.modified,
        folder,
        coding == null ? null : File(opened.path),
        coding,
        opened,
      );
      return true;
    }

    /// The disk calls here are the blocking ones, like in nginx. An
    /// async call of dart:io goes to another thread and back, and that
    /// costs about ten times the call itself: three of them were most of
    /// the time of a small file.
    FileStat stat = file.statSync();
    if (stat.type != FileSystemEntityType.file) continue;

    /// a file that can not be read (no permission, just deleted) is a
    /// 404, not a 200 with an empty body that a cache could keep
    try {
      file.openSync().closeSync();
    } on FileSystemException {
      continue;
    }
    _Packed? packed = folder.precompressed ? _packedFor(req, file) : null;
    _send(req, file, stat, folder, packed);
    return true;
  }
  return false;
}

/// A file that holds [file] already compressed: `name.br` (brotli) or
/// `name.gz` (gzip), with its content coding.
class _Packed {
  const _Packed(this.file, this.stat, this.coding);

  final File file;
  final FileStat stat;

  /// `br` or `gzip`, the value of `Content-Encoding`
  final String coding;
}

/// The compressed file to send in place of [file], or null: the client
/// does not accept brotli or gzip, or no such file is next to [file].
/// The coding with the higher `q` of `Accept-Encoding` wins, brotli when
/// the two are equal (its files are smaller).
List<(String, String)> _packedOrder(HttpRequest req) {
  List<String>? accept = req.headers[HttpHeaders.acceptEncodingHeader];
  if (accept == null) return const <(String, String)>[];
  String header = accept.join(',');
  double br = acceptedQuality(header, 'br');
  double gzip = acceptedQuality(header, 'gzip');
  return <(String, String)>[
    if (br > 0 && br >= gzip) ('br', '.br'),
    if (gzip > 0) ('gzip', '.gz'),
    if (br > 0 && br < gzip) ('br', '.br'),
  ];
}

_Packed? _packedFor(HttpRequest req, File file) {
  for ((String, String) one in _packedOrder(req)) {
    File packed = File('${file.path}${one.$2}');
    FileStat stat = packed.statSync();
    if (stat.type != FileSystemEntityType.file) continue;

    /// a compressed file that can not be read: the next coding, or the
    /// file itself. Else the client would get a 404 for a file that is
    /// there.
    try {
      packed.openSync().closeSync();
    } on FileSystemException {
      continue;
    }
    return _Packed(packed, stat, one.$1);
  }
  return null;
}

/// The `q` of [coding] (lower case) in the `Accept-Encoding` value
/// [header]: 0 when the client does not accept it. A coding that is not
/// in the list gets the `q` of `*`, or 0 with no `*` (RFC 9110).
double acceptedQuality(String header, String coding) {
  double? any;
  for (String part in header.split(',')) {
    List<String> fields = part.split(';');
    String name = fields.first.trim().toLowerCase();

    /// `x-gzip` is the same coding as `gzip` (RFC 9110)
    if (name == 'x-gzip') name = 'gzip';
    if (name != coding && name != '*') continue;
    double q = 1;
    for (int i = 1; i < fields.length; i++) {
      String field = fields[i].trim().toLowerCase();
      if (field.startsWith('q=')) {
        /// a `q` that is not a number from 0 to 1 means "not accepted"
        double? given = double.tryParse(field.substring(2).trim());
        q = given != null && given >= 0 && given <= 1 ? given : 0;
      }
    }
    if (name == coding) return q;
    any = q;
  }
  return any ?? 0;
}

/// CORS, `ETag`, `Last-Modified` and `Cache-Control`, then 304 when
/// the client has this version, else the file (with Range support).
/// With [packed], the body is that compressed file: its size and change
/// time make the `ETag` and `Last-Modified`.
void _send(
  HttpRequest req,
  File file,
  FileStat stat,
  StaticFolder folder,
  _Packed? packed,
) {
  if (packed != null) stat = packed.stat;
  _sendWith(
    req,
    file,
    stat.size,
    stat.modified,
    folder,
    packed?.file,
    packed?.coding,
    null,
  );
}

void _sendWith(
  HttpRequest req,
  File file,
  int size,
  DateTime changed,
  StaticFolder folder,
  File? packedFile,
  String? coding,
  ServerFile? opened,
) {
  HttpResponse res = req.response;
  Duration? maxAge = folder.maxAge;

  /// the global CORS config, so fonts and `crossorigin` scripts load
  /// from another origin
  httpCorsHandler(null, req);

  _FileMeta meta = _FileMeta.of(file.path, size, changed, coding);
  DateTime modified = meta.modified;
  res.headers.set(HttpHeaders.lastModifiedHeader, meta.lastModified);
  String etag = meta.etag;
  res.headers.set(HttpHeaders.etagHeader, etag);

  /// a shared cache must not give a compressed file to a client that
  /// can not read it, so every file of the folder says it
  if (folder.precompressed) {
    res.headers.add(HttpHeaders.varyHeader, 'Accept-Encoding');
  }

  if (maxAge != null) {
    res.headers.set(
      HttpHeaders.cacheControlHeader,
      'public, max-age=${maxAge.inSeconds}',
    );
  }

  /// set before the 304, so a cache that copies the 304 headers onto
  /// the file it has keeps the right type
  res.headers.contentType = meta.type;
  if (_notModified(req, etag, modified)) {
    res.statusCode = HttpStatus.notModified;
    opened?.close();
    endResponse(res);
    return;
  }

  /// after the 304: an answer with no body has no content coding
  if (coding != null) {
    res.headers.set(HttpHeaders.contentEncodingHeader, coding);
  }
  sendStaticFile(req, packedFile ?? file, size, opened);
}

/// The headers of one version of a file, made once: the type, a weak
/// `ETag` from the size and the change time (like nginx) and
/// `Last-Modified`. A new size or change time makes them again.
class _FileMeta {
  _FileMeta(this.path, this.size, this.changed, this.coding)
    : modified = DateTime.fromMillisecondsSinceEpoch(
        // HTTP dates have whole seconds
        changed ~/ 1000 * 1000,
        isUtc: true,
      ),
      etag =
          'W/"${size.toRadixString(16)}-${changed.toRadixString(16)}'
          '${coding == null ? '' : '-$coding'}"',
      type = ContentType.parse(
        lookupMimeType(path) ?? 'application/octet-stream',
      ) {
    lastModified = HttpDate.format(modified);
  }

  final String path;
  final int size;
  final int changed;
  final String? coding;
  final DateTime modified;
  final String etag;
  final ContentType type;
  late final String lastModified;

  // ponytail: cleared when full, an LRU if apps serve more files than this
  static const int _max = 1024;
  static final Map<String, _FileMeta> _cache = <String, _FileMeta>{};

  static _FileMeta of(String path, int size, DateTime when, String? coding) {
    int changed = when.millisecondsSinceEpoch;
    String key = coding == null ? path : '$path\x00$coding';
    _FileMeta? meta = _cache[key];
    if (meta != null && meta.size == size && meta.changed == changed) {
      return meta;
    }
    if (_cache.length >= _max) _cache.clear();
    return _cache[key] = _FileMeta(path, size, changed, coding);
  }
}

/// true when the client already has this version. `If-None-Match` wins
/// over `If-Modified-Since` when both are sent (RFC 9110).
bool _notModified(HttpRequest req, String etag, DateTime modified) {
  /// a list header: a client may send it on more than one line
  List<String>? match = req.headers[HttpHeaders.ifNoneMatchHeader];
  if (match != null) return ETag.matches(match.join(','), etag);

  /// sent more than once: ignored, not a 500
  String? header = singleHeader(req.headers, HttpHeaders.ifModifiedSinceHeader);
  DateTime? since = header == null ? null : _parseDate(header);

  /// a date in the future is not valid, and is ignored (RFC 9110)
  return since != null &&
      !since.isAfter(DateTime.now()) &&
      !modified.isAfter(since);
}

/// null when [value] is not an HTTP date
DateTime? _parseDate(String value) {
  try {
    return HttpDate.parse(value);
  } on HttpException {
    return null;
  } on FormatException {
    return null;
  }
}
