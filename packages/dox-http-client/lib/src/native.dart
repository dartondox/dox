// The native library of the engine: gzip (zlib-ng) and Brotli, see
// tool/native/dox_client.cc. The build hook ships it as the code asset of this
// file. Without it, only answers with a coded body fail. TLS is in the library
// of dox_io.
//
// The leaf calls take Dart typed data, so data goes from and to Dart memory
// with no copy between.
@DefaultAsset('package:dox_http_client/src/native.dart')
library;

import 'dart:ffi';
import 'dart:typed_data';

/// Must match `doxc_version` in tool/native/dox_client.cc.
const int nativeVersion = 2;

/// Whether the library is there. All its names start with `doxc_`, so they
/// are never found in another library. Only a test changes it.
bool hasNative = _load();

bool _load() {
  try {
    return _version() == nativeVersion;
  } on ArgumentError {
    // the build hook had no library for this platform
    return false;
  }
}

/// What a caller gets when [hasNative] is false.
UnsupportedError noNative(String what) => UnsupportedError(
  'dox_http_client: $what needs the native library of the package, and the '
  'build hook has none for this platform. Build it with '
  'tool/build_native.sh (Windows: tool/build_native.ps1) and set the '
  '`lib_path` user define of dox_http_client in pubspec.yaml.',
);

/// Decodes one gzip or Brotli body, in steps.
final class Decoder implements Finalizable {
  Decoder(int coding) : _ptr = _decoderNew(coding) {
    if (_ptr == nullptr) throw StateError('dox_http_client: no native memory');
    _free.attach(this, _ptr, detach: this);
  }

  /// The codings.
  static const int gzip = 1;
  static const int brotli = 2;

  /// The results of [step].
  static const int bad = -1;

  /// all of the input is used: more must come
  static const int wait = 0;

  /// the body is whole
  static const int done = 1;

  /// the output is full: there can be more
  static const int full = 2;

  static final NativeFinalizer _free = NativeFinalizer(
    Native.addressOf<NativeFinalizerFunction>(_decoderFree),
  );

  final Pointer<Void> _ptr;

  /// After [step]: the bytes that it used and made.
  int get used => _counts[0];
  int get made => _counts[1];
  final Int64List _counts = Int64List(2);

  /// [step]: more input comes, this is the last, or it is the last and all
  /// the parts are in one piece. Bytes after the end of a Brotli body are an
  /// error, but not for [whole].
  static const int part = 0;
  static const int last = 1;
  static const int whole = 2;

  /// Decodes data[from, to) into out[at, at + room). [end] is [part], [last]
  /// or [whole].
  int step(
    Uint8List data,
    int from,
    int to,
    int end,
    Uint8List out,
    int at,
    int room,
  ) => _decode(
    _ptr,
    Uint8List.sublistView(data, from, to).address,
    to - from,
    end,
    Uint8List.sublistView(out, at).address,
    room,
    _counts.address,
  );

  void close() {
    _free.detach(this);
    _decoderFree(_ptr);
  }
}

@Native<Int32 Function()>(symbol: 'doxc_version', isLeaf: true)
external int _version();

@Native<Pointer<Void> Function(Int32)>(symbol: 'doxc_decoder_new', isLeaf: true)
external Pointer<Void> _decoderNew(int coding);

@Native<Void Function(Pointer<Void>)>(symbol: 'doxc_decoder_free')
external void _decoderFree(Pointer<Void> decoder);

@Native<
  Int32 Function(
    Pointer<Void>,
    Pointer<Uint8>,
    Int64,
    Int32,
    Pointer<Uint8>,
    Int64,
    Pointer<Int64>,
  )
>(symbol: 'doxc_decode', isLeaf: true)
external int _decode(
  Pointer<Void> decoder,
  Pointer<Uint8> data,
  int length,
  int end,
  Pointer<Uint8> out,
  int room,
  Pointer<Int64> counts,
);
