import 'dart:ffi';
import 'dart:typed_data';

/// Fast native functions that change the encoding of text.
///
/// Each convert function takes the address of the input, its length in units,
/// and the address of the output, which must have room for the longest result
/// (3 bytes for a UTF-16 unit, one unit for a byte). It gives the length of
/// the result, or 0 when the input is not valid, or does not fit the encoding.
final class TextCodec {
  const TextCodec({
    required this.utf16ToUtf8,
    required this.utf8ToUtf16,
    required this.utf8ToLatin1,
    required this.isAscii,
  });

  final int Function(int from, int length, int to) utf16ToUtf8;
  final int Function(int from, int length, int to) utf8ToUtf16;
  final int Function(int from, int length, int to) utf8ToLatin1;

  /// True when each byte is under 0x80.
  final bool Function(Uint8List bytes) isAscii;
}

/// The functions of libdox_convert (tool/dox_text.cpp). Null when there is no
/// library: the Dart code does the work then.
abstract final class NativeText {
  static final TextCodec? codec = _load();

  static TextCodec? _load() {
    try {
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

/// The functions of libdox_convert for the text of a JSON string. All take
/// addresses. Call them only when [isHere].
abstract final class NativeJson {
  /// False when there is no library. Tests can set it to false.
  static bool isHere = _find();

  static bool _find() {
    try {
      Native.addressOf<NativeFunction<_ConvertC>>(_jsonEscape);
      Native.addressOf<NativeFunction<_ConvertC>>(_jsonEscapeUnits);
      Native.addressOf<NativeFunction<_PlainC>>(_jsonPlainBytes);
      Native.addressOf<NativeFunction<_ConvertC>>(_jsonUnescape);
      return true;
    } on Object {
      return false;
    }
  }

  /// Writes [length] UTF-16 units as UTF-8 with escapes, 6 bytes for a unit
  /// at most. Gives the count of bytes.
  @pragma('vm:prefer-inline')
  static int escape(int from, int length, int to) =>
      _jsonEscape(from, length, to);

  /// Writes [length] UTF-16 units with escapes as UTF-16, 6 units for a unit
  /// at most. The low 32 bits of the result are the count, the high ones have
  /// the bits of all units.
  @pragma('vm:prefer-inline')
  static int escapeUnits(int from, int length, int to) =>
      _jsonEscapeUnits(from, length, to);

  /// How many bytes need no escape, from the first one on.
  @pragma('vm:prefer-inline')
  static int plainBytes(int from, int length) => _jsonPlainBytes(from, length);

  /// Reads the UTF-8 text of a JSON string up to its quote, [length] bytes at
  /// most, and writes it as UTF-16, one unit for a byte at most. The result
  /// is 0 for bad text. Else the high 32 bits are the count of bytes with
  /// the quote, and the low 31 the count of units. Bit 31: the text is
  /// Latin-1, and is there as bytes and not as units.
  @pragma('vm:prefer-inline')
  static int unescape(int from, int length, int to) =>
      _jsonUnescape(from, length, to);
}

/// from, the length in units
typedef _PlainC = Size Function(IntPtr, Size);

@Native<_ConvertC>(symbol: 'dox_json_escape', isLeaf: true)
external int _jsonEscape(int from, int length, int to);

@Native<_ConvertC>(symbol: 'dox_json_escape_units', isLeaf: true)
external int _jsonEscapeUnits(int from, int length, int to);

@Native<_PlainC>(symbol: 'dox_json_plain_bytes', isLeaf: true)
external int _jsonPlainBytes(int from, int length);

@Native<_ConvertC>(symbol: 'dox_json_unescape', isLeaf: true)
external int _jsonUnescape(int from, int length, int to);

/// from, the length in units, to
typedef _ConvertC = Size Function(IntPtr, Size, IntPtr);
typedef _ConvertD = int Function(int, int, int);

@Native<_ConvertC>(symbol: 'dox_utf16_to_utf8')
external int _utf16ToUtf8(int from, int length, int to);

@Native<_ConvertC>(symbol: 'dox_utf8_to_utf16')
external int _utf8ToUtf16(int from, int length, int to);

@Native<_ConvertC>(symbol: 'dox_utf8_to_latin1')
external int _utf8ToLatin1(int from, int length, int to);

typedef _AsciiC = Int Function(Pointer<Uint8>, Size);

@Native<_AsciiC>(symbol: 'dox_is_ascii', isLeaf: true)
external int _ascii(Pointer<Uint8> from, int length);
