// The native library of the Dart engine: TLS (BoringSSL), gzip (zlib-ng) and
// Brotli, see tool/native/dox_client.cc. The build hook ships it as the code
// asset of this file. Plain `http://` works without it.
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
/// are never found in another library.
final bool hasNative = _load();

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
  '`client_lib_path` user define of dox_http_client in pubspec.yaml.',
);

/// The results of the calls of [Tls] that give no bytes.
abstract final class TlsResult {
  /// the server closed TLS: the end of the data
  static const int closed = 0;

  /// the socket must be ready first
  static const int wait = -1;

  /// the connection ended with no close of TLS
  static const int cut = -2;

  /// the socket failed
  static const int broken = -3;

  /// a bad certificate, a bad record or an alert of the server
  static const int failed = -4;

  /// the socket failed before one byte went out
  static const int unreached = -5;
}

/// The TLS setup of a client: the certificates it trusts, and the sessions
/// that its servers gave. With a session the next handshake with the same name
/// and port is short: the certificate was checked in the first one.
final class TlsContext implements Finalizable {
  TlsContext._(this._ptr) {
    _free.attach(this, _ptr, detach: this);
  }

  /// Trusts the roots of Mozilla and the certificates in [pem]. Null: [pem]
  /// has text that is not certificates. With [http2] the server can choose
  /// HTTP/2.
  static TlsContext? create(Uint8List pem, bool http2) {
    Pointer<Void> ptr = _contextNew(pem.address, pem.length, http2 ? 1 : 0);
    return ptr == nullptr ? null : TlsContext._(ptr);
  }

  static final NativeFinalizer _free = NativeFinalizer(
    Native.addressOf<NativeFinalizerFunction>(_contextFree),
  );

  final Pointer<Void> _ptr;

  void close() {
    _free.detach(this);
    _contextFree(_ptr);
  }
}

/// TLS on one connected socket. It reads and writes the socket itself. No
/// byte of a request goes out before [handshake] checked the certificate.
final class Tls implements Finalizable {
  Tls._(this._ptr) {
    _free.attach(this, _ptr, detach: this);
  }

  /// The certificate must be for [name]: a DNS name as ASCII, or, with [ip],
  /// the bytes of an address. Null: it can not be the name of a certificate.
  static Tls? create(
    TlsContext context,
    int fd,
    Uint8List name,
    bool ip,
    int port,
  ) {
    Pointer<Void> ptr = _tlsNew(
      context._ptr,
      fd,
      name.address,
      name.length,
      ip ? 1 : 0,
      port,
    );
    return ptr == nullptr ? null : Tls._(ptr);
  }

  static final NativeFinalizer _free = NativeFinalizer(
    Native.addressOf<NativeFinalizerFunction>(_tlsFree),
  );

  final Pointer<Void> _ptr;

  /// Over 0 when it is done and the certificate is good, else a [TlsResult].
  /// Then [write] must come next: the last bytes of the handshake go with it.
  int handshake() => _tlsHandshake(_ptr);

  /// In the result of [handshake]: the server chose HTTP/2, and bytes came
  /// after the handshake (no event says it).
  static const int h2 = 2;
  static const int held = 4;

  /// The handshake used a session. For the tests.
  bool get resumed => _tlsResumed(_ptr) != 0;

  /// Reads into buf[from, from + n): the count, or a [TlsResult]. [raw] is for
  /// the records, only during the call. See [more].
  int read(Uint8List raw, Uint8List buf, int from, int n) {
    int got = _tlsRead(
      _ptr,
      raw.address,
      raw.length,
      Uint8List.sublistView(buf, from).address,
      n,
    );
    more = got >= _more;
    return more ? got - _more : got;
  }

  /// The last [read] has more to give, and no event of the socket says it.
  bool more = false;
  static const int _more = 1 << 40;

  /// Encrypts and sends bytes of data[from, to): the count it took, or a
  /// [TlsResult]. It takes none while [waits].
  int write(Uint8List data, int from, int to) =>
      _tlsWrite(_ptr, Uint8List.sublistView(data, from, to).address, to - from);

  /// Bytes that it took wait for the socket.
  bool get waits => _tlsWaits(_ptr) != 0;

  void close() {
    _free.detach(this);
    _tlsFree(_ptr);
  }
}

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

/// how many root certificates the library has
@Native<Int32 Function()>(symbol: 'doxc_root_count')
external int nativeRootCount();

/// The first call of the process parses the roots.
@Native<Pointer<Void> Function(Pointer<Uint8>, Int64, Int32)>(
  symbol: 'doxc_context_new',
  isLeaf: true,
)
external Pointer<Void> _contextNew(Pointer<Uint8> pem, int length, int http2);

@Native<Void Function(Pointer<Void>)>(symbol: 'doxc_context_free')
external void _contextFree(Pointer<Void> context);

@Native<
  Pointer<Void> Function(
    Pointer<Void>,
    Int64,
    Pointer<Uint8>,
    Int64,
    Int32,
    Int32,
  )
>(symbol: 'doxc_tls_new', isLeaf: true)
external Pointer<Void> _tlsNew(
  Pointer<Void> context,
  int fd,
  Pointer<Uint8> name,
  int length,
  int ip,
  int port,
);

/// Not a leaf call: a signature and a chain of certificates take their time.
@Native<Int32 Function(Pointer<Void>)>(symbol: 'doxc_tls_handshake')
external int _tlsHandshake(Pointer<Void> tls);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'doxc_tls_resumed', isLeaf: true)
external int _tlsResumed(Pointer<Void> tls);

@Native<
  Int64 Function(Pointer<Void>, Pointer<Uint8>, Int64, Pointer<Uint8>, Int64)
>(symbol: 'doxc_tls_read', isLeaf: true)
external int _tlsRead(
  Pointer<Void> tls,
  Pointer<Uint8> raw,
  int rawLength,
  Pointer<Uint8> out,
  int length,
);

@Native<Int64 Function(Pointer<Void>, Pointer<Uint8>, Int64)>(
  symbol: 'doxc_tls_write',
  isLeaf: true,
)
external int _tlsWrite(Pointer<Void> tls, Pointer<Uint8> data, int length);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'doxc_tls_waits', isLeaf: true)
external int _tlsWaits(Pointer<Void> tls);

@Native<Void Function(Pointer<Void>)>(symbol: 'doxc_tls_free')
external void _tlsFree(Pointer<Void> tls);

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
