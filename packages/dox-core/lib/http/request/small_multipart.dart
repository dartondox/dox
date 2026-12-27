import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_core/dox_core.dart';

/// Reads a multipart body that is in memory already, with no stream.
///
/// It only takes the form that browsers and the usual clients send: each
/// part has `Content-Disposition: form-data; name="..."`, then a `filename`
/// and a `Content-Type` for a file, in ASCII. For anything else it gives
/// null, and `FormDataVisitor` reads the body. That one also makes all the
/// errors, so they come from one place.
final class SmallMultipart {
  SmallMultipart._(this._body, this._mark);

  final Uint8List _body;

  /// `CRLF--boundary`
  final Uint8List _mark;

  late final ByteData _data = ByteData.sublistView(_body);

  /// every part in order, also repeated keys
  final List<MapEntry<String, Object>> parts = <MapEntry<String, Object>>[];

  /// the parts with an empty filename (`filename=""`): a file input with no
  /// file. null when there are none, so most forms make no set.
  Set<MapEntry<String, Object>>? unselectedFiles;

  /// the last value of each key
  final Map<String, dynamic> inputs = <String, dynamic>{};

  static final Uint8List _name = ascii.encode(
    'Content-Disposition: form-data; name="',
  );
  static final Uint8List _filename = ascii.encode('; filename="');
  static final Uint8List _type = ascii.encode('Content-Type: ');

  static SmallMultipart? parse(
    Uint8List body,
    String? boundary, {
    required int maxParts,
  }) {
    if (boundary == null || boundary.isEmpty) return null;
    for (int i = 0; i < boundary.length; i++) {
      if (boundary.codeUnitAt(i) > 0x7E) return null;
    }
    SmallMultipart form = SmallMultipart._(
      body,
      ascii.encode('\r\n--$boundary'),
    );
    return form._read(maxParts) ? form : null;
  }

  bool _read(int maxParts) {
    // the body starts with the mark, but with no line break before it
    int n = _mark.length;
    if (!_has(0, _mark, 2) || !_lineEnd(n - 2)) return false;
    int at = n;
    while (true) {
      if (parts.length >= maxParts) return false;
      if (!_has(at, _name)) return false;
      at += _name.length;
      int end = _quoted(at);
      if (end < 0) return false;
      String name = String.fromCharCodes(_body, at, end);
      at = end + 1;
      String? filename;
      if (_has(at, _filename)) {
        at += _filename.length;
        end = _quoted(at);
        if (end < 0) return false;
        filename = String.fromCharCodes(_body, at, end);
        at = end + 1;
      }
      if (!_lineEnd(at)) return false;
      at += 2;
      String? type;
      if (_has(at, _type)) {
        at += _type.length;
        end = _line(at);
        if (end < 0) return false;
        type = String.fromCharCodes(_body, at, end);
        at = end + 2;
      }
      if (!_lineEnd(at)) return false;
      at += 2;
      end = _nextMark(at);
      if (end < 0) return false;
      Object value;
      if (filename == null || filename.isEmpty) {
        value = DoxUtf8.decode(
          Uint8List.sublistView(_body, at, end),
          allowMalformed: true,
        );
      } else {
        // a copy: the body is a part of a buffer of the server
        value = RequestFile(
          filename: filename,
          filetype: type.toString(),
          length: end - at,
          bytes: _body.sublist(at, end),
        );
      }
      inputs[name] = value;
      MapEntry<String, Object> part = MapEntry<String, Object>(name, value);
      parts.add(part);
      if (filename != null && filename.isEmpty) {
        (unselectedFiles ??= Set<MapEntry<String, Object>>.identity()).add(
          part,
        );
      }
      at = end + n;
      if (_lineEnd(at)) {
        at += 2;
        continue;
      }
      // the end mark: what comes after it is no part of the form
      return at + 2 <= _body.length &&
          _body[at] == 0x2D &&
          _body[at + 1] == 0x2D;
    }
  }

  bool _lineEnd(int at) =>
      at + 2 <= _body.length && _body[at] == 0x0D && _body[at + 1] == 0x0A;

  /// true when [text], from its byte [skip] on, is at [at]
  bool _has(int at, Uint8List text, [int skip = 0]) {
    int n = text.length - skip;
    if (at + n > _body.length) return false;
    for (int i = 0; i < n; i++) {
      if (_body[at + i] != text[skip + i]) return false;
    }
    return true;
  }

  /// The place of the `"` after plain ASCII text, else -1.
  int _quoted(int at) {
    for (; at < _body.length; at++) {
      int c = _body[at];
      if (c == 0x22) return at;
      if (c < 0x20 || c > 0x7E || c == 0x5C) return -1;
    }
    return -1;
  }

  /// The end of a header value of plain ASCII, else -1.
  int _line(int at) {
    int from = at;
    for (; at < _body.length; at++) {
      int c = _body[at];
      if (c == 0x0D) return at > from && _lineEnd(at) ? at : -1;
      if (c < 0x20 || c > 0x7E || c == 0x20 && at == from) return -1;
    }
    return -1;
  }

  /// The place of the next mark, or -1. It looks for the CR of the mark, 8
  /// bytes at a time.
  int _nextMark(int at) {
    int last = _body.length - _mark.length;
    while (at <= last) {
      if (at + 8 <= _body.length) {
        int w = _data.getInt64(at, Endian.little) ^ 0x0D0D0D0D0D0D0D0D;
        // the lowest top bit is at the first byte that is now 0
        int zero =
            (w - 0x0101010101010101) & ~w & (0x8080808080808080 - (1 << 64));
        if (zero == 0) {
          at += 8;
          continue;
        }
        at += zero.trailingZeroBitCount >> 3;
        if (at > last) return -1;
      }
      if (_body[at] == 0x0D && _has(at, _mark)) return at;
      at++;
    }
    return -1;
  }
}
