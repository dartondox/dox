/// [get], [post] and the other functions of `package:http`, for one request
/// with no client of your own.
///
/// Import it with a prefix. The names are short, so they are not in
/// `dox_http_client.dart`, where they would clash with those of your app.
/// This library also gives all names of `dox_http_client.dart`:
///
/// ```dart
/// import 'package:dox_http_client/functions.dart' as http;
///
/// http.DoxHttpClientResponse res = await http.get(url);
/// ```
///
/// Each function makes a [DoxHttpClient] with no timeout, like
/// `package:http`, and closes it after the answer. For more than one
/// request, make one [DoxHttpClient]: it keeps its connections open.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'dox_http_client.dart';
import 'src/client.dart' show sendWithBody;

export 'dox_http_client.dart';

/// Sends a GET request, see [DoxHttpClient.get].
Future<DoxHttpClientResponse> get(Uri url, {Map<String, String>? headers}) {
  return _send('GET', url, headers, null, null);
}

/// Sends a HEAD request, see [DoxHttpClient.head].
Future<DoxHttpClientResponse> head(Uri url, {Map<String, String>? headers}) {
  return _send('HEAD', url, headers, null, null);
}

/// Sends a POST request, see [DoxHttpClient.post].
Future<DoxHttpClientResponse> post(
  Uri url, {
  Map<String, String>? headers,
  Object? body,
  Encoding? encoding,
}) {
  return _send('POST', url, headers, body, encoding);
}

/// Sends a PUT request, see [DoxHttpClient.put].
Future<DoxHttpClientResponse> put(
  Uri url, {
  Map<String, String>? headers,
  Object? body,
  Encoding? encoding,
}) {
  return _send('PUT', url, headers, body, encoding);
}

/// Sends a PATCH request, see [DoxHttpClient.patch].
Future<DoxHttpClientResponse> patch(
  Uri url, {
  Map<String, String>? headers,
  Object? body,
  Encoding? encoding,
}) {
  return _send('PATCH', url, headers, body, encoding);
}

/// Sends a DELETE request, see [DoxHttpClient.delete].
Future<DoxHttpClientResponse> delete(
  Uri url, {
  Map<String, String>? headers,
  Object? body,
  Encoding? encoding,
}) {
  return _send('DELETE', url, headers, body, encoding);
}

/// Gives the body of a GET request as text, see [DoxHttpClient.read].
Future<String> read(Uri url, {Map<String, String>? headers}) async {
  DoxHttpClient client = DoxHttpClient(timeout: Duration.zero);
  try {
    return await client.read(url, headers: headers);
  } finally {
    client.close();
  }
}

/// Gives the body of a GET request as bytes, see [DoxHttpClient.readBytes].
Future<Uint8List> readBytes(Uri url, {Map<String, String>? headers}) async {
  DoxHttpClient client = DoxHttpClient(timeout: Duration.zero);
  try {
    return await client.readBytes(url, headers: headers);
  } finally {
    client.close();
  }
}

Future<DoxHttpClientResponse> _send(
  String method,
  Uri url,
  Map<String, String>? headers,
  Object? body,
  Encoding? encoding,
) async {
  DoxHttpClient client = DoxHttpClient(timeout: Duration.zero);
  try {
    return await sendWithBody(
      client,
      method,
      url,
      headers,
      body,
      encoding,
      null,
      null,
    );
  } finally {
    client.close();
  }
}
