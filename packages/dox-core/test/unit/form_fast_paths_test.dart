import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/form_data_visitor.dart';
import 'package:dox_core/http/request/small_multipart.dart';
import 'package:dox_core/http/request/url_encoded.dart';
import 'package:test/test.dart';

/// [body] as `Uri.splitQueryString` reads it, or null when it can not.
Map<String, dynamic>? _sdkForm(Uint8List body) {
  try {
    return Uri.splitQueryString(utf8.decode(body, allowMalformed: true));
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

/// true when the fast reader took [body]
bool _checkForm(Uint8List body) {
  Map<String, dynamic>? got = UrlEncoded.parse(body);
  if (got == null) return false;
  Map<String, dynamic>? want = _sdkForm(body);
  // the entries as text: also their order
  if (want == null || jsonEncode(got) != jsonEncode(want)) {
    fail('$body: $got, SDK: $want');
  }
  return true;
}

class _Request implements HttpRequest {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<String> _show(List<MapEntry<String, Object>> parts) async {
  StringBuffer out = StringBuffer();
  for (MapEntry<String, Object> part in parts) {
    Object value = part.value;
    out.write('${jsonEncode(part.key)}=');
    if (value is RequestFile) {
      out.write(
        'file ${jsonEncode(value.filename)} ${jsonEncode(value.filetype)} '
        '${value.length} ${await value.bytes} ${value.head}\n',
      );
    } else {
      out.write('${jsonEncode(value)}\n');
    }
  }
  return out.toString();
}

/// the places in [parts] of the file inputs with no file
List<int> _unselected(
  List<MapEntry<String, Object>> parts,
  Set<MapEntry<String, Object>>? unselected,
) {
  return <int>[
    for (int i = 0; i < parts.length; i++)
      if (unselected?.contains(parts[i]) ?? false) i,
  ];
}

/// true when the fast reader took [body]
Future<bool> _checkMultipart(Uint8List body, String boundary) async {
  SmallMultipart? got = SmallMultipart.parse(body, boundary, maxParts: 5);
  if (got == null) return false;
  FormDataVisitor want = FormDataVisitor(
    _Request(),
    Stream<List<int>>.value(body),
    boundary: boundary,
    maxParts: 5,
  );
  try {
    await want.process().timeout(
      const Duration(seconds: 2),
      onTimeout: () =>
          fail('usual reader hangs: ${jsonEncode(latin1.decode(body))}'),
    );
  } catch (error) {
    fail('${latin1.decode(body)}: taken, but the usual reader: $error');
  }
  expect(await _show(got.parts), await _show(want.parts));
  expect(got.inputs.keys.toList(), want.inputs.keys.toList());
  expect(
    _unselected(got.parts, got.unselectedFiles),
    _unselected(want.parts, want.unselectedFiles),
  );
  return true;
}

void main() {
  group('urlencoded |', () {
    test('usual forms', () {
      for (String text in <String>[
        '', 'a=1', 'a=1&b=2', 'a=1&a=2', 'a=&b', 'a==b=c', '&&a=1&&', //
        'q=hello+world%21', 'n=%E6%97%A5%E6%9C%AC&x=%f0%9F%98%80', '%61=%62',
        'tags[]=a&tags[]=b', 'a%5B%5D=1', 'b=%00', 'a=%26%3D%2B%25',
        'bom=%EF%BB%BFx', 'long=${'abc+' * 5000}',
      ]) {
        expect(_checkForm(utf8.encode(text)), true, reason: text);
      }
    });

    test('leaves the rest to the SDK', () {
      for (String text in <String>[
        'a=%', 'a=%4', 'a=%4&b=1', 'a=%zz', 'a=%4g', 'a=é', '=1', 'a=%ff', //
        'a=%E6%97', 'a=%-1', 'a=% 1',
      ]) {
        expect(_checkForm(utf8.encode(text)), false, reason: text);
      }
    });

    test('random forms give the result of the SDK', () {
      Random random = Random(3);
      List<String> pieces = <String>[
        'a', 'key', '=', '&', '+', '%20', '%C3%A9', '%E6%97%A5', '%', '%4', //
        '%zz', '%ff', '[', ']', 'é', '%2B', '%F0%9F%98%80', '0', '%00', ' ',
      ];
      int taken = 0;
      for (int i = 0; i < 100000; i++) {
        int kinds = i.isEven ? pieces.length : 8;
        String text = <String>[
          for (int k = random.nextInt(14); k > 0; k--)
            pieces[random.nextInt(kinds)],
        ].join();
        if (_checkForm(utf8.encode(text))) taken++;
      }
      expect(taken, greaterThan(20000));
    });
  });

  group('multipart |', () {
    String field(String name, String value) =>
        '--B\r\nContent-Disposition: form-data; name="$name"\r\n\r\n$value\r\n';

    test('usual forms', () async {
      String file =
          '--B\r\nContent-Disposition: form-data; name="f"; '
          'filename="a b.txt"\r\nContent-Type: text/plain\r\n\r\n'
          'x\r\n--b\r\r\n-\r\n';
      for (String text in <String>[
        '${field('a', '1')}--B--\r\n',
        '${field('a', '1')}--B--',
        '${field('a', '')}${field('a', '日本 é')}--B--\r\nafter --B\r\n',
        '${field('tags[]', 'x')}$file${field('z', '\r\n\r\n')}--B--\r\n',
        '${file.replaceFirst('a b.txt', '')}--B--\r\n',
        '${file.replaceFirst('Content-Type: text/plain\r\n', '')}--B--\r\n',
      ]) {
        expect(
          await _checkMultipart(utf8.encode(text), 'B'),
          true,
          reason: text,
        );
      }
    });

    test('leaves the rest to the usual reader', () async {
      for (String text in <String>[
        '', '--B', '--B--', '--B--\r\n', field('a', '1'), //
        'before\r\n${field('a', '1')}--B--', '${field('a"b', '1')}--B--',
        '${field(r'a\"b', '1')}--B--', '${field('é', '1')}--B--',
        '${field('a', '1')}--Bx\r\n--B--', '${field('a', '1')}--B \r\n--B--',
        '${field('a', '1') * 6}--B--',
        field('a', '1').replaceFirst('form-data;', 'form-data ;'),
      ]) {
        expect(
          SmallMultipart.parse(utf8.encode(text), 'B', maxParts: 5),
          isNull,
          reason: text,
        );
      }
    });

    test('random bodies give the result of the usual reader', () async {
      Random random = Random(4);
      List<String> pieces = <String>[
        '\r\n', '--B', '\r\n--B', '--', '\r', '\n', 'abc', '日', '\r\n--', //
        field('n', 'v'), '\r\n${field('m', '')}',
        '\r\n--B\r\nContent-Disposition: form-data; name="f"; '
            'filename="x"\r\nContent-Type: a/b\r\n\r\n',
        '\r\n--B\r\nContent-Disposition: form-data; name="f"; '
            'filename=""\r\n\r\n',
      ];
      int taken = 0;
      for (int i = 0; i < 6000; i++) {
        String text =
            field('a', '').substring(0, field('a', '').length - 2) +
            <String>[
              for (int k = random.nextInt(8); k > 0; k--)
                pieces[random.nextInt(pieces.length)],
            ].join() +
            (random.nextInt(5) > 0 ? '\r\n--B--\r\n' : '');
        // the usual reader refuses an end mark right after the headers
        if (text.contains('\r\n\r\n--B--')) continue;
        Uint8List bytes = utf8.encode(text);
        if (random.nextInt(6) == 0) {
          bytes[random.nextInt(bytes.length)] = random.nextInt(256);
        }
        if (await _checkMultipart(bytes, 'B')) taken++;
      }
      expect(taken, greaterThan(1000));
    });
  });

  test('UTF-8 is the same in a program without the VM functions', () {
    for (String text in <String>[
      'abc' * 400, 'é' * 700, '日本 ab' * 300, '😀\uD800x' * 200, //
      '${'a' * 600}日',
    ]) {
      DoxUtf8.debugWithoutVm(() {
        expect(DoxUtf8.encode(text), utf8.encode(text));
        expect(
          DoxUtf8.decode(utf8.encode(text)),
          utf8.decode(utf8.encode(text)),
        );
      });
    }
  });
}
