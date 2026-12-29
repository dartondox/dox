# dox_convert

Fast JSON and UTF-8 for the Dox packages. It gives the same results and the same errors as `dart:convert`.

[![pub package](https://img.shields.io/pub/v/dox_convert.svg)](https://pub.dev/packages/dox_convert)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/dartondox/dox/blob/main/LICENSE)

Part of [Dox](https://dartondox.dev), a web backend framework for Dart.

## Use it in place of dart:convert

Change the import. The code stays the same:

```dart
// before: import 'dart:convert';
import 'package:dox_convert/dox_convert.dart';

void main() {
  String text = jsonEncode({'name': 'Dox'});
  List<int> bytes = json.fuse(utf8).encode({'name': 'Dox'});
  print(jsonDecode(text));
  print(utf8.decode(bytes));
}
```

These parts have faster code:

- `jsonEncode` and `jsonDecode`.
- JSON from bytes: `utf8.decoder.fuse(json.decoder)`.
- JSON to bytes: `json.fuse(utf8)` and `JsonUtf8Encoder`.
- `utf8.encode` and `utf8.decode`.

All other parts are the code of `dart:convert`. Examples are streams, an indent and a `reviver`.

### What is different

- The JSON classes (`JsonCodec`, `JsonEncoder`, `JsonDecoder`, `JsonUtf8Encoder`) are classes of this package. You can use them as a `Codec` or a `Converter`. A function that asks for the `JsonEncoder` of `dart:convert` does not accept them.
- `utf8` is the same object as the `utf8` of `dart:convert`. `Encoding.getByName('utf-8')` gives this object too. You can give it to `dart:io` and to all packages.
- The compiler selects the faster UTF-8 code from the type of the variable. If the type is `Encoding`, `Codec`, `Converter` or `dynamic`, the code of `dart:convert` runs. The result is the same.
- If a map has a key that is not a `String`, `toJson()` of the values before that key can run. In `dart:convert`, it does not run.
- Do not change a map while the encoder writes it, for example in `toJson()`. `dart:convert` writes the initial entries. This package writes the new values. If you add or remove a key, it throws a `ConcurrentModificationError`.
- The maximum depth of nested maps in `jsonEncode` is smaller: approximately 1000 levels are safe. More levels can cause a `JsonUnsupportedObjectError` with the text `nested too deep`. `dart:convert` gives a `StackOverflowError`.
- The package uses `dart:ffi`, thus it does not operate on the web.

## Run the code of dart:convert

You can make this package run the JSON and UTF-8 code of `dart:convert`. Use this to compare the two, or when the Dart SDK becomes faster. You do not change an import.

Add `-Ddox.convert.default=true` to `dart run`:

```sh
dart run -Ddox.convert.default=true bin/server.dart
```

`dart build cli` has no option for a `-D` value, thus the switch does not operate in a compiled program.

- The switch is a constant of the compiler. It has no cost when the program runs.
- You cannot change it while the program runs.
- The results are those of `dart:convert`. Three items of "What is different" do not apply: the key that is not a `String`, the changed map and the depth.
- `JsonReader.decode` and `JsonReader.decodeBody` run the code of `dart:convert` too.
- `JsonReader` as a reader for a DTO and `JsonBytesEncoder` have no equal code in `dart:convert`. They do not change. In a Dox app, JSON responses thus use the code of this package. Set `CoreFlags.sdkJsonEncoder` for them.
- `dart test` does not give a `-D` value to a test. To test with the switch, use `dart run -Ddox.convert.default=true test/<file>.dart`.

## Libraries for the Dox packages

These libraries are only for the Dox packages. Their API can change in each version.

- `package:dox_convert/json_reader.dart`: reads JSON from bytes.
- `package:dox_convert/json_bytes_encoder.dart` and `package:dox_convert/json_block_writer.dart`: write JSON as bytes.
- `package:dox_convert/dox_utf8.dart` and `package:dox_convert/utf8_into.dart`: change text to UTF-8 bytes. `DoxUtf8` also does the opposite.
- `package:dox_convert/native_buffer.dart`: a buffer in native memory.

## The native library

For long text, a small native library (`libdox_convert`, with simdutf) changes UTF-8 with the vector instructions of the CPU. If the library is not there, Dart code does the same work and gives the same results.

A build hook (`hook/build.dart`) gets the library. It tries these sources in this order:

1. A path that you set in the `pubspec.yaml` of your app: `hooks: user_defines: dox_convert: lib_path: ...`.
2. A local build in `build/convert/` of this package (`tool/build_convert.sh`, or `tool/build_convert.ps1` on Windows).
3. A ready-built library from the GitHub release. The hook checks its sha256. There are builds for macOS (arm64, x64), Linux (x64, arm64) and Windows (x64).

Use `dart run`, `dart test` or `dart build cli`. `dart compile exe` does not run build hooks.

## License

MIT
