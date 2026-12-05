/// Plain path and query of a request target, without a [Uri]. The same
/// rules as `NativeRequest` of dox_http_native (copied: the packages do not
/// depend on each other).
library;

import 'dart:typed_data';

/// ASCII characters that a [Uri] path keeps as they are: letters,
/// digits, `-._~`, `!$&'()*+,;=`, `:@` and `/` (RFC 3986 pchar).
final List<bool> _pathSafe = List<bool>.generate(128, _safe);

bool _safe(int c) {
  if (c >= 0x30 && c <= 0x39) return true;
  if (c >= 0x41 && c <= 0x5a) return true;
  if (c >= 0x61 && c <= 0x7a) return true;
  return "-._~!\$&'()*+,;=:@/".codeUnits.contains(c);
}

/// [_pathSafe] as bytes, for [plainScan]
final Uint8List _safeBytes = _safeTable();

Uint8List _safeTable() {
  Uint8List t = Uint8List(128);
  for (int c = 0; c < 128; c++) {
    if (_safe(c)) t[c] = 1;
  }
  return t;
}

/// set in a [plainScan] result when the query is plain too
const int plainQueryBit = 1 << 30;

/// For a parser: [plainPathEnd] and the query test of [plainQueryOf] in
/// one pass over the target bytes b[at, end): the path end (from [at]) or
/// -1, with [plainQueryBit] set when the query is plain (no query is).
int plainScan(Uint8List b, int at, int end) {
  int n = end - at;
  if (n == 0 || b[at] != 0x2f) return -1;
  Uint8List safe = _safeBytes;
  int prev = 0x2f;
  for (int i = 1; i < n; i++) {
    int c = b[at + i];
    if (c == 0x3f) {
      int plain = plainQueryBit;
      for (int j = i + 1; j < n; j++) {
        int d = b[at + j];
        if (d == 0x23) return -1;
        if (d >= 128 || (d != 0x3f && safe[d] == 0)) plain = 0;
      }
      return i | plain;
    }
    if (c >= 128 || safe[c] == 0) return -1;
    if (prev == 0x2f && (c == 0x2f || c == 0x2e)) return -1;
    prev = c;
  }
  return n | plainQueryBit;
}

/// The end of the plain path of [target], -1 when it is not plain: it
/// starts with one `/`, has no `//`, no `#`, no segment that starts with
/// `.`, and only characters that a path keeps as they are.
int plainPathEnd(String target) {
  int n = target.length;
  if (n == 0 || target.codeUnitAt(0) != 0x2f) return -1;
  int prev = 0x2f;
  for (int i = 1; i < n; i++) {
    int c = target.codeUnitAt(i);
    if (c == 0x3f) {
      for (int j = i + 1; j < n; j++) {
        if (target.codeUnitAt(j) == 0x23) return -1;
      }
      return i;
    }
    if (c >= 128 || !_pathSafe[c]) return -1;
    if (prev == 0x2f && (c == 0x2f || c == 0x2e)) return -1;
    prev = c;
  }
  return n;
}

/// The part of [target] before `?`, when [Uri] gives it back unchanged as
/// the path. Else null.
String? plainPath(String target) {
  int end = plainPathEnd(target);
  if (end < 0) return null;
  return end == target.length ? target : target.substring(0, end);
}

/// The query of [target] (`''` for none), when it is the same text as
/// `uri.query`. Else null.
String? plainQueryOf(String target) {
  int end = plainPathEnd(target);
  if (end < 0) return null;
  if (end == target.length) return '';
  for (int i = end + 1; i < target.length; i++) {
    int c = target.codeUnitAt(i);
    if (c >= 128 || !(c == 0x3f || _pathSafe[c])) return null;
  }
  return target.substring(end + 1);
}

/// A plain path (no query) skips the full parse. Same result.
Uri targetUri(String target) {
  if (!target.startsWith('/')) return Uri.parse(target);
  bool plain =
      !target.startsWith('//') &&
      !target.contains('?') &&
      !target.contains('#') &&
      // Uri.parse reads `\` as `/`
      !target.contains('\\');
  if (plain) return Uri(path: target);
  if (!target.startsWith('//')) {
    Uri uri = Uri.parse(target);
    if (!uri.hasAuthority) return uri;
  }
  // origin-form is always a path (RFC 9112 3.2.1): `//admin/x` and
  // `/\admin/x` are paths, not the host admin (Uri.parse and dart:io read
  // a host there)
  Uri p = Uri.parse('http://a$target');
  return Uri(
    path: p.path,
    query: p.hasQuery ? p.query : null,
    fragment: p.hasFragment ? p.fragment : null,
  );
}
