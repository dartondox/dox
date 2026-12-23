import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/form_data_visitor.dart';
import 'package:dox_core/http/request/http_request_body.dart';
import 'package:test/test.dart';

/// the temp files are kept by request, so all tests use one
final _Request _request = _Request();

class _Request implements HttpRequest {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// [body] in chunks of [size] bytes
Stream<List<int>> _chunks(Uint8List body, int size) async* {
  for (int i = 0; i < body.length; i += size) {
    yield body.sublist(i, i + size > body.length ? body.length : i + size);
  }
}

Future<Map<String, dynamic>> _read(String body, int size) async {
  FormDataVisitor visitor = FormDataVisitor(
    _request,
    _chunks(utf8.encode(body), size),
    boundary: 'B',
  );
  await visitor.process().timeout(const Duration(seconds: 5));
  return visitor.inputs;
}

void main() {
  const String field = 'Content-Disposition: form-data; name=';

  /// The end mark comes right after the blank line of the part headers.
  /// The parser reads it as text of the part, so the part never ended.
  Map<String, String> noEnd = <String, String>{
    'a field': '--B\r\n$field"a"\r\n\r\n--B--\r\n',
    'a file':
        '--B\r\n$field"a"; filename="a.txt"\r\n'
        'Content-Type: text/plain\r\n\r\n--B--\r\n',
    'a part with no name':
        '--B\r\nContent-Disposition: form-data\r\n\r\n--B--\r\n',
    'the second field':
        '--B\r\n$field"a"\r\n\r\nv\r\n--B\r\n$field"b"\r\n\r\n--B--\r\n',
    'text after the mark':
        '--B\r\n$field"a"\r\n\r\n--B--B\r\n$field"n"\r\n\r\nv\r\n\r\n--B--\r\n',
  };

  for (int size in <int>[1, 7, 100000]) {
    for (MapEntry<String, String> entry in noEnd.entries) {
      test('end mark right after the headers, ${entry.key}, '
          'chunks of $size: 400', () async {
        await expectLater(
          _read(entry.value, size),
          throwsA(isA<BadRequestException>()),
        );
      });
    }

    /// the parser ends at a mark with spaces, and never reads more
    for (String space in <String>[' ', '\t', ' ' * 50]) {
      test('${space.length} spaces in the end mark, then text, '
          'chunks of $size', () async {
        expect(await _read('--B$space--\r\nx', size), isEmpty);
        expect(
          await _read(
            '--B\r\n$field"a"\r\n\r\nv\r\n--B$space--\r\nx\r\n--B--\r\n',
            size,
          ),
          <String, dynamic>{'a': 'v'},
        );
      });
    }

    test('an empty field and a value that ends with line breaks, '
        'chunks of $size', () async {
      expect(
        await _read(
          '--B\r\n$field"a"\r\n\r\n\r\n'
          '--B\r\n$field"b"\r\n\r\nv\r\n\r\n\r\n--B--\r\n',
          size,
        ),
        <String, dynamic>{'a': '', 'b': 'v\r\n\r\n'},
      );
    });
  }

  /// the parser pauses the body in other places for each split
  test('a usual body, split at random places', () async {
    Uint8List body = utf8.encode(
      '--B\r\n$field"a"\r\n\r\nhello\r\n--B\r\n$field"b"\r\n\r\nv\r\n'
      '--B\r\n$field"c"\r\n\r\nw\r\n--B--\r\n',
    );
    Random random = Random(1);
    for (int i = 0; i < 10000; i++) {
      List<int> cuts = <int>[
        0,
        for (int k = 0; k < 3; k++) random.nextInt(body.length),
        body.length,
      ]..sort();
      FormDataVisitor visitor = FormDataVisitor(
        _request,
        // like a request: the limit changes when the chunks arrive
        HttpBody.limit(
          Stream<List<int>>.fromIterable(<List<int>>[
            for (int k = 1; k < cuts.length; k++)
              body.sublist(cuts[k - 1], cuts[k]),
          ]),
          1024 * 1024,
        ),
        boundary: 'B',
      );
      await visitor.process().timeout(
        const Duration(seconds: 5),
        onTimeout: () => fail('split at $cuts: no end'),
      );
      expect(visitor.inputs, <String, dynamic>{
        'a': 'hello',
        'b': 'v',
        'c': 'w',
      });
    }
  });

  test('a big last file is complete', () async {
    String text = 'x' * (3 * 1024 * 1024);
    Map<String, dynamic> inputs = await _read(
      '--B\r\n$field"a"; filename="a.txt"\r\n\r\n$text\r\n'
      '--B\r\n$field"b"; filename="b.txt"\r\n\r\n$text\r\n--B--\r\n',
      64 * 1024,
    );
    for (String name in <String>['a', 'b']) {
      RequestFile file = inputs[name] as RequestFile;
      expect(file.length, text.length);
      expect(
        await file.stream().expand((List<int> c) => c).length,
        text.length,
      );

      /// the test deletes its files itself. `releaseTempFiles` does not
      /// wait for the delete, and the test isolate can end before it.
      await file.file!.delete();
    }
  });
}
