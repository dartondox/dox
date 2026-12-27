// The speed of `package:dox_convert/dox_convert.dart` against `dart:convert`,
// for each fast path and for small, middle and large values.
//
//   dart build cli -t tool/bench.dart -o /tmp/bench
//   /tmp/bench/bundle/bin/bench
//
// `dart compile exe` runs no build hook: the native library is not there.
//
// The last column is the speed of dox_convert divided by that of the SDK:
// below 1.00 the SDK is faster. Each number is the best of 5 rounds, and the
// two sides take turns.
import 'dart:convert' as sdk;
import 'dart:typed_data';

import 'package:dox_convert/dox_convert.dart' as dox;

class Bench {
  Bench(this.roundMicros);

  final int roundMicros;
  Object? sink;

  void compare(
    String name,
    int bytes,
    Object? Function() a,
    Object? Function() b,
  ) {
    _round(a);
    _round(b);
    double sdkBest = double.infinity;
    double doxBest = double.infinity;
    for (int i = 0; i < 5; i++) {
      double time = _round(a);
      if (time < sdkBest) sdkBest = time;
      time = _round(b);
      if (time < doxBest) doxBest = time;
    }
    print(
      '${name.padRight(34)}${'$bytes'.padLeft(9)}'
      '${sdkBest.toStringAsFixed(0).padLeft(12)}'
      '${doxBest.toStringAsFixed(0).padLeft(12)}'
      '${(sdkBest / doxBest).toStringAsFixed(2).padLeft(8)}',
    );
  }

  /// the nanoseconds of one call
  double _round(Object? Function() call) {
    int calls = 0;
    int step = 1;
    Stopwatch watch = Stopwatch()..start();
    while (watch.elapsedMicroseconds < roundMicros) {
      for (int i = 0; i < step; i++) {
        sink = call();
      }
      calls += step;
      if (step < 1024) step *= 2;
    }
    return watch.elapsedMicroseconds * 1000 / calls;
  }
}

Map<String, Object?> item(int i, String text) => <String, Object?>{
  'id': i,
  'name': '$text $i',
  'price': i * 1.25,
  'active': i.isEven,
  'tags': <String>['a$i', 'b'],
  'rating': <String, int>{'score': i % 5, 'count': i * 31},
};

const Map<String, String> articles = <String, String>{
  'English': 'The quick brown fox jumps over the lazy dog, again and again. ',
  'English lines': 'He said: "Look at the fox!"\nThen it was gone.\n',
  'English quotes': 'The fox\u2019s den is \u201cempty\u201d, they say today. ',
  'German': 'Zwölf Boxkämpfer jagen Viktor quer über den großen Sylter Deich. ',
  'Russian': 'Съешь же ещё этих мягких французских булок, да выпей чаю. ',
  'Russian lines': 'Он сказал: "Смотри!"\nИ всё.\n',
  'Chinese': '敏捷的棕色狐狸跳过了懒狗，一次又一次。',
  'emoji': 'Great 😀 work 🎉 today! ',
};

void main(List<String> args) {
  Bench bench = Bench(args.isEmpty ? 40000 : int.parse(args[0]));
  print(
    '${'case'.padRight(34)}${'bytes'.padLeft(9)}'
    '${'SDK ns'.padLeft(12)}${'dox ns'.padLeft(12)}${'speed'.padLeft(8)}',
  );
  Map<String, Object?> values = <String, Object?>{
    'number': 7,
    'empty map': <String, Object?>{},
    'message': <String, String>{'message': 'Hello, World!'},
    'short text': 'Hello, World!',
    for (String text in <String>['Item', 'Größe €', '敏捷的棕色狐狸跳过了懒狗'])
      for (int count in <int>[1, 5, 50, 1000, 10000])
        '$count ${text == 'Item'
            ? 'ASCII'
            : text.length < 10
            ? 'other'
            : 'Chinese'} items': <Map<String, Object?>>[
          for (int i = 0; i < count; i++) item(i, text),
        ],
    'long ASCII text': 'x' * 100000,
    'long other text': 'aé€' * 30000,
    for (int size in <int>[30, 60, 100, 500, 2000, 20000])
      for (MapEntry<String, String> text in articles.entries)
        '$size ${text.key}': <String, Object>{
          'id': 7,
          'body': (text.value * (size ~/ text.value.length + 1)).substring(
            0,
            size,
          ),
        },
  };
  sdk.Converter<List<int>, Object?> sdkIn = const sdk.Utf8Decoder().fuse(
    const sdk.JsonDecoder(),
  );
  sdk.Converter<List<int>, Object?> doxIn = dox.utf8.decoder.fuse(
    dox.json.decoder,
  );
  sdk.JsonUtf8Encoder sdkOut = sdk.JsonUtf8Encoder();
  dox.JsonUtf8Encoder doxOut = dox.JsonUtf8Encoder();
  sdk.Codec<Object?, List<int>> sdkBoth = sdk.json.fuse(sdk.utf8);
  sdk.Codec<Object?, List<int>> doxBoth = dox.json.fuse(dox.utf8);
  values.forEach((String name, Object? value) {
    String text = sdk.jsonEncode(value);
    Uint8List bytes = sdk.utf8.encode(text);
    int size = bytes.length;
    bench
      ..compare(
        '$name: jsonEncode',
        size,
        () => sdk.jsonEncode(value),
        () => dox.jsonEncode(value),
      )
      ..compare(
        '$name: to bytes',
        size,
        () => sdkOut.convert(value),
        () => doxOut.convert(value),
      )
      ..compare(
        '$name: jsonDecode',
        size,
        () => sdk.jsonDecode(text),
        () => dox.jsonDecode(text),
      )
      ..compare(
        '$name: from bytes',
        size,
        () => sdkIn.convert(bytes),
        () => doxIn.convert(bytes),
      )
      ..compare(
        '$name: codec both',
        size,
        () => sdkBoth.decode(sdkBoth.encode(value)),
        () => doxBoth.decode(doxBoth.encode(value)),
      );
  });
  for (String unit in <String>['x', 'aaaaaaaé', 'дом ', '語', '😀']) {
    for (int length in <int>[1, 8, 31, 32, 100, 1000, 100000]) {
      if (length < unit.length) continue;
      String text = unit * (length ~/ unit.length);
      Uint8List bytes = sdk.utf8.encode(text);
      int size = bytes.length;
      bench
        ..compare(
          'utf8.encode $unit',
          size,
          () => sdk.utf8.encode(text),
          () => dox.utf8.encode(text),
        )
        ..compare(
          'utf8.decode $unit',
          size,
          () => sdk.utf8.decode(bytes),
          () => dox.utf8.decode(bytes),
        );
    }
  }
}
