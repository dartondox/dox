// the test gives `utf8` to dart:io on purpose
// ignore_for_file: avoid_redundant_argument_values

import 'dart:convert' as sdk;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_annotation/dox_annotation.dart';
import 'package:dox_convert/dox_convert.dart';
import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_convert/src/native_text.dart';
import 'package:test/test.dart';

/// `package:dox_convert/dox_convert.dart` against `dart:convert`, with random
/// input. The tests of the SDK itself are in `sdk_test.dart`.
void main() {
  group('same as dart:convert |', () {
    late Random random;
    setUp(() => random = Random(7));

    test('jsonDecode and bytes to JSON', () {
      Values values = Values(random);
      inAllModes(20000, (int i) {
        String text = sdk.JsonEncoder.withIndent(
          i % 7 == 0 ? ' ' : null,
          (_) => 'x',
        ).convert(values.any(0, onlyJson: true));
        if (i.isOdd) text = damage(text, random);
        same(() => sdk.jsonDecode(text), () => jsonDecode(text), text);
        Uint8List bytes = sdk.utf8.encode(text);
        if (i % 5 == 0) damageBytes(bytes, random);
        for (bool loose in <bool>[false, true]) {
          sdk.Converter<List<int>, Object?> theirs = sdk.Utf8Decoder(
            allowMalformed: loose,
          ).fuse(const sdk.JsonDecoder());
          sdk.Converter<List<int>, Object?> ours = Utf8Decoder(
            allowMalformed: loose,
          ).fuse(const JsonDecoder());
          same(() => theirs.convert(bytes), () => ours.convert(bytes), text);
          List<int> plain = bytes.toList();
          same(() => theirs.convert(plain), () => ours.convert(plain), text);
        }
        same(
          () => sdk.json.fuse(sdk.utf8).decode(bytes),
          () => json.fuse(utf8).decode(bytes),
          text,
        );
      });
    });

    test('jsonEncode and JSON to bytes', () {
      Values values = Values(random);
      inAllModes(20000, (int i) {
        Object? value = values.any(0);
        same(() => sdk.jsonEncode(value), () => jsonEncode(value), '$i');
        same(
          () => sdk.JsonUtf8Encoder().convert(value),
          () => JsonUtf8Encoder().convert(value),
          '$i',
        );
        same(
          () => sdk.json.fuse(sdk.utf8).encode(value),
          () => json.fuse(utf8).encode(value),
          '$i',
        );
        Object? custom(Object? object) => object is Map
            ? '${object.length} entries'
            : object is double
            ? double.nan
            : <Object?>['custom', object.runtimeType.toString()];
        same(
          () => sdk.jsonEncode(value, toEncodable: custom),
          () => jsonEncode(value, toEncodable: custom),
          '$i',
        );
        same(
          () => sdk.JsonEncoder.withIndent('\t').convert(value),
          () => const JsonEncoder.withIndent('\t').convert(value),
          '$i',
        );
      });
    });

    test('utf8', () {
      Values values = Values(random);
      for (int i = 0; i < 20000; i++) {
        String text = values.text(random.nextInt(i % 100 == 0 ? 5000 : 90));
        Uint8List bytes = sdk.utf8.encode(text);
        expect(utf8.encode(text), bytes);
        int start = random.nextInt(text.length + 2);
        int? end = random.nextBool() ? null : random.nextInt(text.length + 2);
        same(
          () => sdk.utf8.encoder.convert(text, start, end),
          () => utf8.encoder.convert(text, start, end),
          text,
        );
        if (i.isOdd) damageBytes(bytes, random);
        for (bool? loose in <bool?>[null, false, true]) {
          same(
            () => sdk.utf8.decode(bytes, allowMalformed: loose),
            () => utf8.decode(bytes, allowMalformed: loose),
            text,
          );
          same(
            () =>
                const sdk.Utf8Codec(allowMalformed: true)
                    .decode(bytes, allowMalformed: loose),
            () =>
                const Utf8Codec(allowMalformed: true)
                    .decode(bytes, allowMalformed: loose),
            text,
          );
          same(
            () =>
                sdk.Utf8Decoder(allowMalformed: loose ?? false)
                    .convert(bytes, start, end),
            () =>
                Utf8Decoder(allowMalformed: loose ?? false)
                    .convert(bytes, start, end),
            text,
          );
        }
      }
    });

    test('streams', () async {
      Values values = Values(random);
      for (int i = 0; i < 300; i++) {
        String text = sdk.jsonEncode(values.any(0, onlyJson: true));
        Uint8List bytes = sdk.utf8.encode(text);
        List<List<int>> parts = <List<int>>[];
        for (int at = 0; at < bytes.length;) {
          int to = min(bytes.length, at + 1 + random.nextInt(20));
          parts.add(bytes.sublist(at, to));
          at = to;
        }
        Stream<List<int>> body() => Stream<List<int>>.fromIterable(parts);
        Object? value = sdk.jsonDecode(text);
        expect(
          await body().transform(utf8.decoder).transform(json.decoder).single,
          value,
        );
        expect(
          await body().transform(utf8.decoder.fuse(json.decoder)).single,
          value,
        );
        expect(await utf8.decodeStream(body()), text);
        expect(
          await Stream<Object?>.value(value).transform(json.encoder).join(),
          text,
        );
        List<List<int>> out = await Stream<Object?>.value(value)
            .transform(JsonUtf8Encoder(null, null, 16))
            .toList();
        expect(out.expand((List<int> part) => part), bytes);
      }
    });
  });

  group('the edges |', () {
    test('toJson() changes the list that it is in', () {
      String run(String Function(Object?) encode, int at, int length) {
        List<Object?> list = <Object?>[0, 1, 2, 3];
        list[at] = Changes(() => list.length = length);
        return encode(list);
      }

      for (int at = 0; at < 4; at++) {
        for (int length = 0; length < 8; length++) {
          String expected = run(sdk.jsonEncode, at, length);
          expect(run(jsonEncode, at, length), expected);
          String bytes(Object? list) =>
              sdk.utf8.decode(JsonUtf8Encoder().convert(list));
          expect(run(bytes, at, length), expected);
        }
      }
    });

    test('utf8 is the object of dart:convert', () {
      expect(identical(utf8, sdk.utf8), isTrue);
      expect(identical(Encoding.getByName('utf-8'), utf8), isTrue);
      expect(sdk.utf8 is Utf8Codec, isTrue);
      expect(utf8.encoder, isA<sdk.Utf8Encoder>());
      const Map<Encoding, String> names = <Encoding, String>{utf8: 'a'};
      expect(names[sdk.utf8], 'a');
      expect(const Utf8Decoder(allowMalformed: true).convert(<int>[255]), '�');
      File file = File('${Directory.systemTemp.path}/dox_convert_$pid.txt')
        ..writeAsStringSync('é€', encoding: utf8);
      addTearDown(file.deleteSync);
      expect(file.readAsStringSync(encoding: utf8), 'é€');
    });

    test('the utf8 of dart:convert fuses with our json', () {
      expect(json.fuse(sdk.utf8).decode(sdk.utf8.encode('[1]')), <int>[1]);
      expect(
        sdk.utf8.decoder.fuse(json.decoder).convert(sdk.utf8.encode('[1]')),
        <int>[1],
      );
      expect(json.encoder.fuse(sdk.utf8.encoder), isA<JsonUtf8Encoder>());
    });

    test('the reviver and the constructors', () {
      Object? twice(Object? key, Object? value) =>
          value is int ? value * 2 : value;
      expect(jsonDecode('{"a":[1]}', reviver: twice), <String, Object?>{
        'a': <int>[2],
      });
      expect(JsonCodec.withReviver(twice).decode('4'), 8);
      expect(JsonCodec(reviver: twice).fuse(utf8).decode(<int>[0x34]), 8);
      expect(utf8.decoder.fuse(JsonDecoder(twice)).convert(<int>[0x34]), 8);
      const JsonCodec codec = JsonCodec(toEncodable: _name);
      expect(codec.encode(DateTime(2020)), '"DateTime"');
      expect(utf8.decode(codec.fuse(utf8).encode(Uri())), '"_Uri"');
      expect(const JsonEncoder.withIndent(' ').indent, ' ');
    });

    test('a toJson() that encodes JSON', () {
      Nested value = Nested(<Object?>[Nested(1), 'é' * 200]);
      expect(jsonEncode(value), sdk.jsonEncode(value));
      expect(
        JsonUtf8Encoder().convert(value),
        sdk.utf8.encode(jsonEncode(value)),
      );
      expect(jsonEncode(<int>[1]), '[1]');
    });

    test('a JsonWritable goes to toJson() and toEncodable', () {
      expect(jsonEncode(Row()), '"toJson"');
      expect(jsonEncode(Row(), toEncodable: _name), '"Row"');
    });

    test('a cycle, also after an error', () {
      List<Object?> list = <Object?>[1];
      list.add(list);
      for (int i = 0; i < 2; i++) {
        same(() => sdk.jsonEncode(list), () => jsonEncode(list), 'cycle');
        expect(() => jsonEncode(list), throwsA(isA<JsonCyclicError>()));
      }
      expect(jsonEncode(<int>[1, 2]), '[1,2]');
    });

    test('a very large value', () {
      List<Object?> value = List<Object?>.generate(
        60000,
        (int i) => <String, Object?>{'id': i, 'name': 'é$i'},
      );
      String text = sdk.jsonEncode(value);
      expect(jsonEncode(value) == text, isTrue);
      expect(jsonDecode(text), value);
      Uint8List bytes = sdk.utf8.encode(text);
      expect(utf8.decoder.fuse(json.decoder).convert(bytes), value);
    });
  });
}

/// Runs [body] for 0 to [count] with and without the native library, and with
/// and without the functions of the VM.
void inAllModes(int count, void Function(int i) body) {
  bool native = NativeJson.isHere;
  addTearDown(() => NativeJson.isHere = native);
  for (int i = 0; i < count; i++) {
    NativeJson.isHere = native && i % 3 != 0;
    if (i % 4 == 0) {
      DoxUtf8.debugWithoutVm(() => body(i));
    } else {
      body(i);
    }
  }
}

Object? _name(dynamic object) => object.runtimeType.toString();

/// Runs both, and compares the results or the errors.
void same(Object? Function() theirs, Object? Function() ours, String why) {
  Object? expected = _run(theirs);
  Object? actual = _run(ours);
  // NaN is not here, and -0.0 and 1.0 are not 0 and 1
  if (_show(expected) != _show(actual)) {
    fail('$why\nSDK: ${_show(expected)}\ndox: ${_show(actual)}');
  }
}

Object? _run(Object? Function() call) {
  try {
    return call();
  } catch (error) {
    return _Thrown(error);
  }
}

String _show(Object? value) => switch (value) {
  _Thrown(:FormatException error) =>
    'FormatException ${error.message} at ${error.offset} of '
        '${_show(error.source)}',
  _Thrown(:JsonCyclicError error) =>
    'JsonCyclicError ${identityHashCode(error.unsupportedObject)}',
  _Thrown(:JsonUnsupportedObjectError error) =>
    'JsonUnsupportedObjectError ${identityHashCode(error.unsupportedObject)} '
        'of ${error.partialResult} from ${_show(_Thrown(error.cause))}',
  _Thrown(:Object? error) => '${error.runtimeType} $error',
  Uint8List() => 'bytes $value',
  String() => 'String ${value.codeUnits}',
  List<Object?>() => '[${value.map(_show).join(', ')}]',
  Map<Object?, Object?>() =>
    '{${value.entries.map((MapEntry<Object?, Object?> e) => '${_show(e.key)}: ${_show(e.value)}').join(', ')}}',
  _ => '${value.runtimeType} $value',
};

class _Thrown {
  _Thrown(this.error);

  final Object? error;
}

class Nested {
  Nested(this.value);

  final Object? value;

  Object? toJson() => jsonEncode(value);
}

class Row implements JsonWritable {
  @override
  void writeJson(JsonWriter writer) => writer.string('written');

  Object? toJson() => 'toJson';
}

class Failing {
  Object? toJson() => throw StateError('no');
}

class Good {
  Good(this.value);

  final Object? value;

  Object? toJson() => value;
}

/// Random values, with some that are not JSON.
class Values {
  Values(this.random);

  final Random random;

  static const List<String> _parts = <String>[
    'a', 'name', ' plain text ', '"', '\\', '\n', '\u0001', 'é', 'ß', '€', //
    '語', 'дом', '😀', '\ud83d', '\ude00', '\ufeff', '\ufffd', '/', '\u007f',
  ];

  String text(int length) {
    StringBuffer out = StringBuffer();
    int kinds = 1 + random.nextInt(_parts.length);
    int from = random.nextInt(_parts.length);
    while (out.length < length) {
      String part = _parts[(from + random.nextInt(kinds)) % _parts.length];
      out.write(
        part *
            (1 + random.nextInt(random.nextInt(8) == 0 ? length ~/ 4 + 90 : 2)),
      );
    }
    return out.toString();
  }

  Object? any(int depth, {bool onlyJson = false}) {
    int kind = random.nextInt(depth > 3 ? 8 : 14);
    return switch (kind) {
      0 => null,
      1 => random.nextBool(),
      2 => random.nextInt(1 << 32) - (1 << 31),
      3 => random.nextDouble() * pow(10, random.nextInt(40) - 20),
      4 => random.nextInt(100).toDouble(),
      5 || 6 => text(
        random.nextInt(switch (random.nextInt(200)) {
          0 => 6000,
          < 40 => 400,
          _ => 12,
        }),
      ),
      7 =>
        onlyJson || random.nextInt(12) > 0
            ? 1 << random.nextInt(64)
            : _bad(depth),
      8 || 9 || 10 => <Object?>[
        for (int i = random.nextInt(5); i > 0; i--)
          any(depth + 1, onlyJson: onlyJson),
      ],
      _ => <Object?, Object?>{
        for (int i = random.nextInt(5); i > 0; i--)
          onlyJson || random.nextInt(40) > 0
              ? text(random.nextInt(9))
              : random.nextInt(9): any(
            depth + 1,
            onlyJson: onlyJson,
          ),
      },
    };
  }

  Object? _bad(int depth) => switch (random.nextInt(6)) {
    0 => Object(),
    1 => Failing(),
    2 => double.nan,
    3 => Good(double.infinity),
    4 => Good(Good(1)),
    _ => Good(any(depth + 1)),
  };
}

/// [text] with one change.
String damage(String text, Random random) {
  const List<String> odd = <String>[
    '', ' ', '"', '{', ']', ',', ':', '0', '-', '.', 'e', '\\', '\\u12', //
    '\ufeff', '\ud800', '\\ud800', '\n', 'é', '\u0000', 'true', '1e999',
  ];
  int at = random.nextInt(4) == 0 ? 0 : random.nextInt(text.length + 1);
  int to = min(text.length, at + random.nextInt(3));
  return text.replaceRange(at, to, odd[random.nextInt(odd.length)]);
}

void damageBytes(Uint8List bytes, Random random) {
  if (bytes.isEmpty) return;
  bytes[random.nextInt(bytes.length)] = random.nextInt(256);
}

class Changes {
  Changes(this.change);

  final void Function() change;

  Object? toJson() {
    change();
    return 'x';
  }
}
