import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' show calloc, malloc;

/// gzip of response bodies through a system library: libdeflate when it
/// is installed (`libdeflate0`, the fastest, levels 1 to 12, like
/// dox_http_native), else zlib (`libz.so.1`, on every Linux, levels 1 to
/// 9). dart:io gzip only when neither loads (always on Windows).
///
/// [compress] writes into one native buffer of the isolate that is reused,
/// so a gzip makes no garbage on the Dart heap.
abstract final class Gzip {
  static final _Lib? _lib = _Deflate.load() ?? _Zlib.load();

  /// the library in use: `libdeflate`, `zlib` or `dart:io`
  static String get library => _lib?.name ?? 'dart:io';

  /// The gzip of [body] at [level] (1 to 12). The result is a view of a
  /// native buffer: valid until the next call, copy it out at once.
  static Uint8List compress(Uint8List body, int level) {
    _Lib? lib = _lib;
    if (lib == null) {
      return Uint8List.fromList(
        GZipCodec(level: level > 9 ? 9 : level).encode(body),
      );
    }
    return lib.compress(body, level);
  }
}

sealed class _Lib {
  String get name;
  Uint8List compress(Uint8List body, int level);

  /// the out buffer, grown as needed and never freed (one per isolate)
  Pointer<Uint8> _out = nullptr;
  int _outSize = 0;

  Pointer<Uint8> _in = nullptr;
  int _inSize = 0;

  /// [body] copied to the native in buffer (a looked-up function can not
  /// take Dart memory)
  Pointer<Uint8> input(Uint8List body) {
    int n = body.length;
    if (n > _inSize) {
      if (_inSize > 0) malloc.free(_in);
      _inSize = n < 64 * 1024 ? 64 * 1024 : n;
      _in = malloc<Uint8>(_inSize);
    }
    _in.asTypedList(n).setAll(0, body);
    return _in;
  }

  Pointer<Uint8> outFor(int size) {
    if (size > _outSize) {
      if (_outSize > 0) malloc.free(_out);
      _outSize = size < 64 * 1024 ? 64 * 1024 : size;
      _out = malloc<Uint8>(_outSize);
    }
    return _out;
  }
}

typedef _AllocC = Pointer<Void> Function(Int32);
typedef _AllocD = Pointer<Void> Function(int);
typedef _BoundC = Size Function(Pointer<Void>, Size);
typedef _BoundD = int Function(Pointer<Void>, int);
typedef _GzipC = Size Function(
  Pointer<Void>,
  Pointer<Uint8>,
  Size,
  Pointer<Uint8>,
  Size,
);
typedef _GzipD = int Function(
  Pointer<Void>,
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  int,
);

/// a system library: lib.so.N on Linux, lib.N.dylib on macOS (zlib is in
/// the system, libdeflate comes from Homebrew)
String _name(String lib, String n) =>
    Platform.isMacOS ? '$lib.$n.dylib' : '$lib.so.$n';

/// libdeflate: one call with the in and out buffers, no state.
final class _Deflate extends _Lib {
  _Deflate(DynamicLibrary lib)
    : _alloc = lib.lookupFunction<_AllocC, _AllocD>(
        'libdeflate_alloc_compressor',
        isLeaf: true,
      ),
      _bound = lib.lookupFunction<_BoundC, _BoundD>(
        'libdeflate_gzip_compress_bound',
        isLeaf: true,
      ),
      _gzip = lib.lookupFunction<_GzipC, _GzipD>(
        'libdeflate_gzip_compress',
        isLeaf: true,
      );

  static _Deflate? load() {
    try {
      return _Deflate(DynamicLibrary.open(_name('libdeflate', '0')));
    } on Object {
      return null;
    }
  }

  final _AllocD _alloc;
  final _BoundD _bound;
  final _GzipD _gzip;

  /// one compressor per level, made on first use, kept for the isolate
  final List<Pointer<Void>> _byLevel = List<Pointer<Void>>.filled(13, nullptr);

  @override
  String get name => 'libdeflate';

  @override
  Uint8List compress(Uint8List body, int level) {
    Pointer<Void> c = _byLevel[level];
    if (c == nullptr) c = _byLevel[level] = _alloc(level);
    int bound = _bound(c, body.length);
    Pointer<Uint8> out = outFor(bound);
    int n = _gzip(c, input(body), body.length, out, bound);
    if (n == 0) throw StateError('libdeflate: gzip failed');
    return out.asTypedList(n);
  }
}

typedef _InitC = Int32 Function(
  Pointer<Uint8>,
  Int32,
  Int32,
  Int32,
  Int32,
  Int32,
  Pointer<Uint8>,
  Int32,
);
typedef _InitD = int Function(
  Pointer<Uint8>,
  int,
  int,
  int,
  int,
  int,
  Pointer<Uint8>,
  int,
);
typedef _ZBoundC = UnsignedLong Function(Pointer<Uint8>, UnsignedLong);
typedef _ZBoundD = int Function(Pointer<Uint8>, int);
typedef _DeflateC = Int32 Function(Pointer<Uint8>, Int32);
typedef _DeflateD = int Function(Pointer<Uint8>, int);
typedef _ResetC = Int32 Function(Pointer<Uint8>);
typedef _ResetD = int Function(Pointer<Uint8>);
typedef _VersionC = Pointer<Uint8> Function();

/// zlib: a `z_stream` per level, reset per body.
final class _Zlib extends _Lib {
  _Zlib(DynamicLibrary lib)
    : _init = lib.lookupFunction<_InitC, _InitD>('deflateInit2_'),
      _bound = lib.lookupFunction<_ZBoundC, _ZBoundD>(
        'deflateBound',
        isLeaf: true,
      ),
      _deflate = lib.lookupFunction<_DeflateC, _DeflateD>(
        'deflate',
        isLeaf: true,
      ),
      _reset = lib.lookupFunction<_ResetC, _ResetD>(
        'deflateReset',
        isLeaf: true,
      ),
      _version = lib.lookupFunction<_VersionC, _VersionC>('zlibVersion')();

  static _Zlib? load() {
    try {
      return _Zlib(DynamicLibrary.open(_name('libz', '1')));
    } on Object {
      return null;
    }
  }

  final _InitD _init;
  final _ZBoundD _bound;
  final _DeflateD _deflate;
  final _ResetD _reset;
  final Pointer<Uint8> _version;

  // z_stream on 64-bit Linux: next_in 0, avail_in 8, next_out 24,
  // avail_out 32, total_out 40; 112 bytes
  static const int _size = 112;

  final List<Pointer<Uint8>> _byLevel = List<Pointer<Uint8>>.filled(
    10,
    nullptr,
  );

  @override
  String get name => 'zlib';

  @override
  Uint8List compress(Uint8List body, int level) {
    if (level > 9) level = 9;
    Pointer<Uint8> z = _byLevel[level];
    if (z == nullptr) {
      z = calloc<Uint8>(_size);
      // 8: deflate, 31: gzip wrapper, 8: memLevel, 0: default strategy
      if (_init(z, level, 8, 31, 8, 0, _version, _size) != 0) {
        throw StateError('zlib: deflateInit2 failed');
      }
      _byLevel[level] = z;
    }
    int n = body.length;
    Pointer<Uint8> from = input(body);
    int bound = _bound(z, n);
    Pointer<Uint8> out = outFor(bound);
    (z + 0).cast<IntPtr>().value = from.address;
    (z + 8).cast<Uint32>().value = n;
    (z + 24).cast<IntPtr>().value = out.address;
    (z + 32).cast<Uint32>().value = bound;
    int rc = _deflate(z, 4); // Z_FINISH
    int written = (z + 40).cast<UnsignedLong>().value;
    _reset(z);
    if (rc != 1) throw StateError('zlib: deflate failed ($rc)'); // Z_STREAM_END
    return out.asTypedList(written);
  }
}
