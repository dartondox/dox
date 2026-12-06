import 'dart:io';

/// The value of the request header [name], or null. A header sent on
/// two lines gives both values joined by `, `: RFC 9110 5.3 says the
/// two forms mean the same. `HttpHeaders.value` throws on two lines, so
/// a client could turn any read into a 500.
String? requestHeader(HttpHeaders headers, String name) {
  List<String>? values = headers[name];
  if (values == null || values.isEmpty) return null;
  return values.length == 1 ? values.first : values.join(', ');
}

/// The first value of the request header [name], or null. For a header
/// with one value only, like `Content-Type`: two lines can not be
/// joined into one valid value, so the first wins, like the
/// `contentType` getter of `dart:io`.
String? firstRequestHeader(HttpHeaders headers, String name) {
  List<String>? values = headers[name];
  return values == null || values.isEmpty ? null : values.first;
}
