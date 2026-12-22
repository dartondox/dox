# dox_convert

Fast JSON and UTF-8 for the Dox packages. It gives the same results and the same errors as `dart:convert`.

[![pub package](https://img.shields.io/pub/v/dox_convert.svg)](https://pub.dev/packages/dox_convert)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/dartondox/dox/blob/main/LICENSE)

Part of [Dox](https://dartondox.dev), a web backend framework for Dart.

This package is for the Dox packages. Its API can change in each version. In a Dox app, use the `JSON` class of `dox_core`.

## Libraries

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
