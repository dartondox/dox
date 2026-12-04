/// Plain path and query of a request target, without a [Uri]. The same
/// rules as `NativeRequest` of dox_http_native (copied: the packages do not
/// depend on each other).
library;

/// ASCII characters that a [Uri] path keeps as they are: letters,
/// digits, `-._~`, `!$&'()*+,;=`, `:@` and `/` (RFC 3986 pchar).
final List<bool> _pathSafe = List<bool>.generate(128, _safe);

bool _safe(int c) {
  if (c >= 0x30 && c <= 0x39) return true;
  if (c >= 0x41 && c <= 0x5a) return true;
  if (c >= 0x61 && c <= 0x7a) return true;
  return "-._~!\$&'()*+,;=:@/".codeUnits.contains(c);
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
  bool plain =
      target.startsWith('/') &&
      !target.startsWith('//') &&
      !target.contains('?') &&
      !target.contains('#');
  return plain ? Uri(path: target) : Uri.parse(target);
}
