import 'dart:ffi';
import 'dart:typed_data';

import 'package:dox_annotation/server.dart' show TextCodec;

/// The text functions of libdox_tls (tool/dox_text.cpp), for
/// `ServerAdapter.textCodec`. Null when there is no library, or one that is
/// older than these functions: Dox then uses its Dart code.
abstract final class NativeText {
  static final TextCodec? codec = _load();

  static TextCodec? _load() {
    try {
      // an older library does not have it
      Native.addressOf<NativeFunction<_AsciiC>>(_ascii);
      return TextCodec(
        utf16ToUtf8: Native.addressOf<NativeFunction<_ConvertC>>(_utf16ToUtf8)
            .asFunction<_ConvertD>(isLeaf: true),
        utf8ToUtf16: Native.addressOf<NativeFunction<_ConvertC>>(_utf8ToUtf16)
            .asFunction<_ConvertD>(isLeaf: true),
        utf8ToLatin1: Native.addressOf<NativeFunction<_ConvertC>>(_utf8ToLatin1)
            .asFunction<_ConvertD>(isLeaf: true),
        isAscii: _isAscii,
      );
    } on Object {
      return null;
    }
  }

  static bool _isAscii(Uint8List bytes) =>
      _ascii(bytes.address, bytes.length) != 0;
}

/// from, the length in units, to
typedef _ConvertC = Size Function(IntPtr, Size, IntPtr);
typedef _ConvertD = int Function(int, int, int);

const String _asset = 'package:dox_http_server/src/tls.dart';

@Native<_ConvertC>(symbol: 'dox_utf16_to_utf8', assetId: _asset)
external int _utf16ToUtf8(int from, int length, int to);

@Native<_ConvertC>(symbol: 'dox_utf8_to_utf16', assetId: _asset)
external int _utf8ToUtf16(int from, int length, int to);

@Native<_ConvertC>(symbol: 'dox_utf8_to_latin1', assetId: _asset)
external int _utf8ToLatin1(int from, int length, int to);

typedef _AsciiC = Int Function(Pointer<Uint8>, Size);

@Native<_AsciiC>(symbol: 'dox_is_ascii', assetId: _asset, isLeaf: true)
external int _ascii(Pointer<Uint8> from, int length);
