import 'dart:io';

import 'package:dox_core/utils/request_header.dart';
import 'package:test/test.dart';

/// request headers with fixed values; `value` throws on two, like dart:io
class _Headers implements HttpHeaders {
  _Headers(this.map);

  final Map<String, List<String>> map;

  @override
  List<String>? operator [](String name) => map[name];

  @override
  String? value(String name) {
    List<String>? v = map[name];
    if (v != null && v.length > 1) {
      throw HttpException('More than one value for header $name');
    }
    return v?.first;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  _Headers h = _Headers(<String, List<String>>{
    'x-forwarded-for': <String>['1.1.1.1', '2.2.2.2'],
    'content-type': <String>['text/plain', 'application/json'],
    'origin': <String>['https://a.com'],
  });

  test('a header on two lines: the values joined, no throw', () {
    expect(requestHeader(h, 'x-forwarded-for'), '1.1.1.1, 2.2.2.2');
    expect(requestHeader(h, 'origin'), 'https://a.com');
    expect(requestHeader(h, 'missing'), isNull);
  });

  test('a header with one value only: the first, no throw', () {
    expect(firstRequestHeader(h, 'content-type'), 'text/plain');
    expect(firstRequestHeader(h, 'missing'), isNull);
  });
}
