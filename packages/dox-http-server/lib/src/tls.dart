// TLS of DoxHttpServer: BoringSSL (libdox_tls, dox_tls.dll on Windows; see
// tool/build_tls.sh and .ps1) through dart:ffi. No dart:io TLS and no system
// OpenSSL.
//
// BoringSSL never touches the socket: it reads records from one memory
// BIO and writes records to another, and the connection does the socket
// I/O. So one recv brings many records and one send takes many (BoringSSL
// on a socket makes 2 reads per record and 1 write per 16 KiB record).
// The two BIOs are shared by all connections of the isolate: one thread
// uses them, and they are empty after each call (see Connection).
//
// SSL_read, SSL_write and the BIO calls are leaf calls on Dart memory.
// The handshake is not a leaf call: it calls the ALPN callback, a Dart
// function.
@DefaultAsset('package:dox_http_server/src/tls.dart')
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/src/libc.dart' as c;
import 'package:ffi/ffi.dart' show StringUtf8Pointer, Utf8, Utf8Pointer, malloc;

/// The certificate and key files of an HTTPS port (PEM). Linux, macOS and
/// Windows. Windows on arm64 has no ready-built TLS library: set the
/// `lib_path` user define of dox_http_server to a library for that CPU.
final class DoxTlsOptions {
  const DoxTlsOptions({required this.certificatePath, required this.keyPath});

  /// A PEM file: the certificate first, then the intermediate certificates
  /// (eg. `fullchain.pem` of certbot).
  final String certificatePath;

  /// A PEM file with the private key of the certificate (eg. `privkey.pem`).
  final String keyPath;

  /// Reads the two files as `DoxHttpServer.bind` does, and throws a
  /// [TlsException] when a file is bad or the key does not fit the
  /// certificate. It opens no port.
  void check() {
    Pointer<Int64> pem = Tls.readFiles(this);
    try {
      Tls.context(this, pem, Tls.noFlag).free();
    } finally {
      malloc.free(pem);
    }
  }
}

/// an SSL, SSL_CTX or SSL_METHOD of BoringSSL
typedef SslPtr = Pointer<Void>;
typedef _AlpnC = Int Function(
  SslPtr ssl,
  Pointer<Pointer<Uint8>> out,
  Pointer<Uint8> outLen,
  Pointer<Uint8> client,
  UnsignedInt clientLen,
  SslPtr arg,
);

/// One SSL_CTX: the certificate of a server. Each SSL holds a reference,
/// so [free] after a reload leaves open connections as they are.
final class TlsContext {
  TlsContext._(this.ctx);
  final SslPtr ctx;

  /// a new TLS connection on the BIOs of the isolate, nullptr when out
  /// of memory
  SslPtr accept() {
    SslPtr ssl = _sslNew(ctx);
    if (ssl == nullptr) return ssl;
    // SSL_set_bio takes one reference of each
    _bioUpRef(Tls._in);
    _bioUpRef(Tls._out);
    _setBio(ssl, Tls._in, Tls._out);
    _acceptState(ssl);
    return ssl;
  }

  void free() => _ctxFree(ctx);
}

/// The calls of the server. [read], [write] and [handshake] give a byte
/// count or one of [wait], [waitWrite], [closed], [failed].
abstract final class Tls {
  /// the socket must be readable first
  static const int wait = -1;

  /// the client closed the connection (close_notify)
  static const int closed = 0;
  static const int failed = -3;

  /// true when the hook bundled the library, else a [TlsException]
  static void _ensureLoaded() {
    if (_loaded) return;
    if (!bundled()) {
      String lib = c.isWindows
          ? 'dox_tls.dll'
          : (c.isMac ? 'libdox_tls.dylib' : 'libdox_tls.so');
      String tool = c.isWindows ? 'tool/build_tls.ps1' : 'tool/build_tls.sh';
      throw TlsException(
        'dox_http_server: no TLS library ($lib). Build it with $tool, or '
        'set the lib_path user define of dox_http_server in the root '
        'pubspec.yaml.',
      );
    }
    _clearError();
    _loaded = true;
  }

  static bool _loaded = false;

  /// True when the SSL names come from the libdox_tls code asset.
  ///
  /// With no asset the SSL names resolve to the BoringSSL of the Dart VM
  /// (other structs: a crash), or to nothing. So SSL_CTX_new must be in
  /// the image that also has libdeflate of the asset: libdox_tls has both,
  /// the VM has BoringSSL and no libdeflate, a system libdeflate has no
  /// BoringSSL. (The address of SSL_CTX_new in DynamicLibrary.process()
  /// tells nothing: on macOS that lookup searches every loaded image, also
  /// libdox_tls, so the address is the same with the asset. Issue 661.)
  ///
  /// Windows: the VM exports no SSL names, so with no asset the lookup
  /// throws, and there is no dladdr.
  static bool bundled() {
    Pointer<Void> ssl;
    try {
      ssl = Native.addressOf<NativeFunction<SslPtr Function(SslPtr)>>(_ctxNew)
          .cast<Void>();
    } on ArgumentError {
      return false;
    }
    if (c.isWindows) return true;
    Pointer<Void>? marker;
    try {
      marker = Native.addressOf<NativeFunction<SslPtr Function(Int)>>(
        _deflateMarker,
      ).cast<Void>();
    } on ArgumentError {
      marker = null;
    }
    return sameImage(ssl, marker);
  }

  /// True when [ssl] and [marker] are in one loaded image (the executable
  /// or one shared library). False when [marker] is null (not found) or
  /// [ssl] is in no image. Linux and macOS.
  static bool sameImage(Pointer<Void> ssl, Pointer<Void>? marker) {
    if (marker == null) return false;
    int image = c.imageOf(ssl);
    return image != 0 && image == c.imageOf(marker);
  }

  /// The ALPN choice of all servers of the isolate: `h2` when the flag of
  /// the context ([arg], one byte) is 1 and the client offers it, else
  /// `http/1.1`. Never closed: a handshake may run until the isolate ends.
  static final Pointer<NativeFunction<_AlpnC>> _alpn =
      NativeCallable<_AlpnC>.isolateLocal(
        _selectAlpn,
        exceptionalReturn: 3,
      ).nativeFunction;

  /// the records that came, for SSL_read and the handshake
  static final SslPtr _in = _memBio();

  /// the records BoringSSL made, for the socket
  static final SslPtr _out = _memBio();

  static SslPtr _memBio() {
    _ensureLoaded();
    SslPtr bio = _bioNew(_bioSMem());
    if (bio == nullptr) throw TlsException('dox_http_server: out of memory');
    return bio;
  }

  /// gives buf[0, n) (records from the socket) to the next SSL call
  static void feed(Uint8List buf, int n) => _bioWrite(_in, buf.address, n);

  /// drops what the last connection left in the in BIO (a connection that
  /// failed in the middle): the next one must not read it
  static void dropIn() {
    if (_bioPending(_in) > 0) _bioReset(_in);
  }

  /// The BUF_MEM of the out BIO: {size_t length; char *data; size_t max}.
  /// The socket sends the records straight from it, no copy out.
  static final Pointer<IntPtr> _outMem = () {
    Pointer<Pointer<IntPtr>> p = malloc<Pointer<IntPtr>>();
    _bioMemPtr(_out, p);
    Pointer<IntPtr> mem = p.value;
    malloc.free(p);
    return mem;
  }();

  /// bytes of records in the out BIO
  static int get outLength => _outMem[0];

  /// the records in the out BIO: valid until the next SSL call
  static Pointer<Uint8> get outData => Pointer<Uint8>.fromAddress(_outMem[1]);

  /// empties the out BIO (its buffer stays)
  static void outClear() => _outMem[0] = 0;

  /// a flag that is always 0 (no h2), for [DoxTlsOptions.check]
  static final Pointer<Uint8> noFlag = malloc<Uint8>()..value = 0;

  static int _selectAlpn(
    SslPtr ssl,
    Pointer<Pointer<Uint8>> out,
    Pointer<Uint8> outLen,
    Pointer<Uint8> client,
    int clientLen,
    SslPtr arg,
  ) {
    bool h2 = arg.cast<Uint8>().value == 1;
    int pick = -1;
    int pickLen = 0;
    for (int at = 0; at < clientLen;) {
      int n = client[at];
      if (at + 1 + n > clientLen) break;
      if (h2 && n == 2 && client[at + 1] == 0x68 && client[at + 2] == 0x32) {
        pick = at + 1;
        pickLen = 2;
        break;
      }
      if (pick < 0 && n == 8 && _isHttp11(client, at + 1)) {
        pick = at + 1;
        pickLen = 8;
      }
      at += 1 + n;
    }
    // SSL_TLSEXT_ERR_NOACK: no ALPN, the connection speaks HTTP/1.1
    if (pick < 0) return 3;
    out.value = client + pick;
    outLen.value = pickLen;
    return 0; // SSL_TLSEXT_ERR_OK
  }

  static const List<int> _http11 = <int>[
    0x68, 0x74, 0x74, 0x70, 0x2f, 0x31, 0x2e, 0x31, // http/1.1
  ];

  static bool _isHttp11(Pointer<Uint8> p, int at) {
    for (int i = 0; i < 8; i++) {
      if (p[at + i] != _http11[i]) return false;
    }
    return true;
  }

  /// The files of [options] in one native block: [certificate length,
  /// key length] (2 Int64), then the bytes. Throws a [TlsException] when
  /// a file can not be read.
  static Pointer<Int64> readFiles(DoxTlsOptions options) {
    Uint8List cert;
    Uint8List key;
    try {
      cert = File(options.certificatePath).readAsBytesSync();
    } on FileSystemException {
      throw TlsException(
        'dox_http_server: can not read the file ${options.certificatePath}',
      );
    }
    try {
      key = File(options.keyPath).readAsBytesSync();
    } on FileSystemException {
      throw TlsException(
        'dox_http_server: can not read the file ${options.keyPath}',
      );
    }
    Pointer<Int64> pem = malloc<Uint8>(16 + cert.length + key.length).cast();
    pem[0] = cert.length;
    pem[1] = key.length;
    (pem + 2).cast<Uint8>().asTypedList(cert.length + key.length)
      ..setAll(0, cert)
      ..setAll(cert.length, key);
    return pem;
  }

  /// A context with the PEM bytes [pem] (see [readFiles]) of [options]: TLS 1.2
  /// and 1.3, ALPN from [flag] (1: h2 is on). Throws a [TlsException]
  /// for a bad certificate or key.
  static TlsContext context(
    DoxTlsOptions options,
    Pointer<Int64> pem,
    Pointer<Uint8> flag,
  ) {
    _ensureLoaded();
    _clearError();
    SslPtr ctx = _ctxNew(_method());
    if (ctx == nullptr) throw TlsException('dox_http_server: ${_lastError()}');
    Pointer<Uint8> cert = (pem + 2).cast<Uint8>();
    Pointer<Uint8> key = cert + pem[0];
    try {
      if (!_useChain(ctx, cert, pem[0])) {
        throw TlsException(
          'dox_http_server: no PEM certificate in '
          '${options.certificatePath}: ${_lastError()}',
        );
      }
      SslPtr bio = _bioMem(key, pem[1]);
      SslPtr pkey = _readKey(bio, nullptr, nullptr, nullptr);
      _bioFree(bio);
      if (pkey == nullptr) {
        throw TlsException(
          'dox_http_server: no PEM private key in ${options.keyPath}: '
          '${_lastError()}',
        );
      }
      int used = _useKey(ctx, pkey);
      _pkeyFree(pkey);
      if (used != 1 || _checkKey(ctx) != 1) {
        throw TlsException(
          'dox_http_server: the key in ${options.keyPath} does not fit '
          'the certificate',
        );
      }
      _minVersion(ctx, 0x0303); // TLS 1.2
      // SSL_MODE_RELEASE_BUFFERS: an idle connection holds no buffer. A
      // write never waits (memory BIO): no partial write mode
      _setMode(ctx, 0x10);
      _setAlpn(ctx, _alpn, flag.cast());
    } catch (_) {
      _ctxFree(ctx);
      rethrow;
    }
    return TlsContext._(ctx);
  }

  /// the certificate, then the chain, from PEM bytes into [ctx]
  static bool _useChain(SslPtr ctx, Pointer<Uint8> pem, int n) {
    SslPtr bio = _bioMem(pem, n);
    try {
      SslPtr leaf = _readX509(bio, nullptr, nullptr, nullptr);
      if (leaf == nullptr) return false;
      int ok = _useCert(ctx, leaf);
      _x509Free(leaf);
      if (ok != 1) return false;
      while (true) {
        SslPtr more = _readX509(bio, nullptr, nullptr, nullptr);
        if (more == nullptr) break;
        ok = _addChain(ctx, more);
        _x509Free(more);
        if (ok != 1) return false;
      }
      _clearError(); // the end of the PEM is an error
      return true;
    } finally {
      _bioFree(bio);
    }
  }

  /// The PEM bytes the servers of the process with the files of
  /// [options] use now: the address of a [readFiles] block, 0 for none yet. A
  /// reload puts a new block in; every isolate (and isolate group) sees
  /// it and loads it before its next handshake, so all of them have the
  /// same certificate, also when the files change again.
  ///
  /// The process environment is the one place all isolates share, so it
  /// holds the address of the slot: setenv with no overwrite keeps the
  /// first one. Windows has no setenv: a named file mapping is the slot
  /// there ([c.sharedWord]).
  // ponytail: slots and blocks are never freed, another isolate may read
  // them at any time (some KB per reload)
  static Pointer<IntPtr> slot(DoxTlsOptions options) {
    int hash = 0xcbf29ce484222325;
    for (int unit
        in '${options.certificatePath}\n${options.keyPath}'.codeUnits) {
      hash = ((hash ^ unit) * 0x100000001b3) & 0x7fffffffffffffff;
    }
    String key = 'DOX_TLS_${hash.toRadixString(16)}';
    if (c.isWindows) {
      // the session namespace: the pid keeps other processes out
      Pointer<IntPtr> word = c.sharedWord('Local\\${key}_$pid');
      if (word == nullptr) {
        throw TlsException('dox_http_server: no shared memory for $key');
      }
      return word;
    }
    Pointer<Utf8> name = key.toNativeUtf8();
    Pointer<IntPtr> mine = malloc<IntPtr>()..value = 0;
    Pointer<Utf8> value = '${mine.address}'.toNativeUtf8();
    try {
      c.setenv(name.cast(), value.cast(), 0);
      int shared = int.parse(c.getenv(name.cast()).cast<Utf8>().toDartString());
      if (shared != mine.address) malloc.free(mine);
      return Pointer<IntPtr>.fromAddress(shared);
    } finally {
      malloc.free(name);
      malloc.free(value);
    }
  }

  static String _lastError() {
    int code = _errGet();
    if (code == 0) return 'unknown error';
    Pointer<Utf8> buf = malloc<Uint8>(256).cast();
    try {
      _errString(code, buf, 256);
      return buf.toDartString();
    } finally {
      malloc.free(buf);
    }
  }

  /// Runs the handshake on what [feed] gave: 1 when done, else [wait] or
  /// [failed]. Its records are in the out BIO.
  static int handshake(SslPtr ssl) {
    int rc = _doHandshake(ssl);
    if (rc == 1) return 1;
    return _status(ssl, rc);
  }

  /// For a handshake that sent [flights] flights: true while a step to
  /// come can still do costly crypto. TLS 1.3 is cheap after the flight
  /// that answers the last ClientHello (the second one after a
  /// HelloRetryRequest). TLS 1.2 stays costly to the end: a static RSA
  /// key exchange decrypts in the second step.
  static bool costlyAhead(SslPtr ssl, int flights) {
    if (flights == 0 || _version(ssl) != _tls13) return true;
    return flights < (_usedRetry(ssl) != 0 ? 2 : 1);
  }

  static const int _tls13 = 0x0304;

  /// Decrypted bytes into buf[0, n): the count, or [wait] (the in BIO is
  /// empty), [closed] or [failed].
  static int read(SslPtr ssl, Uint8List buf, int n) {
    int rc = _read(ssl, buf.address, n);
    return rc > 0 ? rc : _status(ssl, rc);
  }

  /// Encrypts all of [bytes] into the out BIO: true, or false when the
  /// connection failed.
  static bool write(SslPtr ssl, Uint8List bytes) {
    if (_write(ssl, bytes.address, bytes.length) == bytes.length) return true;
    _clearError();
    return false;
  }

  /// close_notify into the out BIO
  static void shutdown(SslPtr ssl) {
    _shutdown(ssl);
    _clearError();
  }

  static void free(SslPtr ssl) => _sslFree(ssl);

  /// The error queue stays empty: SSL_get_error needs that, and clearing
  /// it before every call costs a free per slot. Only a failure fills it,
  /// so a failure clears it.
  static int _status(SslPtr ssl, int rc) {
    int code = _getError(ssl, rc);
    if (code == 2) return wait; // SSL_ERROR_WANT_READ
    _clearError();
    // 6 SSL_ERROR_ZERO_RETURN: close_notify; 5 SSL_ERROR_SYSCALL with rc 0:
    // an EOF with no close_notify
    return code == 6 || (code == 5 && rc == 0) ? closed : failed;
  }
}

// ---- BoringSSL (libdox_tls, bundled by hook/build.dart) ----

@Native<SslPtr Function()>(symbol: 'TLS_server_method')
external SslPtr _method();

@Native<SslPtr Function(SslPtr)>(symbol: 'SSL_CTX_new')
external SslPtr _ctxNew(SslPtr method);

/// a libdeflate name of libdox_tls, only for its address (see Tls.bundled):
/// the Dart VM has no libdeflate
@Native<SslPtr Function(Int)>(symbol: 'libdeflate_alloc_compressor')
external SslPtr _deflateMarker(int level);

@Native<Void Function(SslPtr)>(symbol: 'SSL_CTX_free')
external void _ctxFree(SslPtr ctx);

@Native<SslPtr Function(Pointer<Uint8>, IntPtr)>(symbol: 'BIO_new_mem_buf')
external SslPtr _bioMem(Pointer<Uint8> buf, int n);

@Native<Int Function(SslPtr)>(symbol: 'BIO_free')
external int _bioFree(SslPtr bio);

@Native<SslPtr Function(SslPtr, SslPtr, SslPtr, SslPtr)>(
  symbol: 'PEM_read_bio_X509',
)
external SslPtr _readX509(SslPtr bio, SslPtr out, SslPtr cb, SslPtr arg);

@Native<SslPtr Function(SslPtr, SslPtr, SslPtr, SslPtr)>(
  symbol: 'PEM_read_bio_PrivateKey',
)
external SslPtr _readKey(SslPtr bio, SslPtr out, SslPtr cb, SslPtr arg);

@Native<Void Function(SslPtr)>(symbol: 'X509_free')
external void _x509Free(SslPtr x509);

@Native<Void Function(SslPtr)>(symbol: 'EVP_PKEY_free')
external void _pkeyFree(SslPtr pkey);

@Native<Int Function(SslPtr, SslPtr)>(symbol: 'SSL_CTX_use_certificate')
external int _useCert(SslPtr ctx, SslPtr x509);

@Native<Int Function(SslPtr, SslPtr)>(symbol: 'SSL_CTX_add1_chain_cert')
external int _addChain(SslPtr ctx, SslPtr x509);

@Native<Int Function(SslPtr, SslPtr)>(symbol: 'SSL_CTX_use_PrivateKey')
external int _useKey(SslPtr ctx, SslPtr pkey);

@Native<Int Function(SslPtr)>(symbol: 'SSL_CTX_check_private_key')
external int _checkKey(SslPtr ctx);

@Native<Int Function(SslPtr, Uint16)>(symbol: 'SSL_CTX_set_min_proto_version')
external int _minVersion(SslPtr ctx, int version);

@Native<Uint32 Function(SslPtr, Uint32)>(symbol: 'SSL_CTX_set_mode')
external int _setMode(SslPtr ctx, int mode);

@Native<Void Function(SslPtr, Pointer<NativeFunction<_AlpnC>>, SslPtr)>(
  symbol: 'SSL_CTX_set_alpn_select_cb',
)
external void _setAlpn(
  SslPtr ctx,
  Pointer<NativeFunction<_AlpnC>> cb,
  SslPtr arg,
);

@Native<SslPtr Function(SslPtr)>(symbol: 'SSL_new')
external SslPtr _sslNew(SslPtr ctx);

@Native<Void Function(SslPtr)>(symbol: 'SSL_free')
external void _sslFree(SslPtr ssl);

@Native<Void Function(SslPtr, SslPtr, SslPtr)>(symbol: 'SSL_set_bio')
external void _setBio(SslPtr ssl, SslPtr rbio, SslPtr wbio);

@Native<SslPtr Function()>(symbol: 'BIO_s_mem')
external SslPtr _bioSMem();

@Native<SslPtr Function(SslPtr)>(symbol: 'BIO_new')
external SslPtr _bioNew(SslPtr method);

@Native<Int Function(SslPtr)>(symbol: 'BIO_up_ref')
external int _bioUpRef(SslPtr bio);

@Native<Int Function(SslPtr, Pointer<Uint8>, Int)>(
  symbol: 'BIO_write',
  isLeaf: true,
)
external int _bioWrite(SslPtr bio, Pointer<Uint8> buf, int n);

@Native<Int Function(SslPtr, Pointer<Pointer<IntPtr>>)>(
  symbol: 'BIO_get_mem_ptr',
  isLeaf: true,
)
external int _bioMemPtr(SslPtr bio, Pointer<Pointer<IntPtr>> out);

@Native<Size Function(SslPtr)>(symbol: 'BIO_pending', isLeaf: true)
external int _bioPending(SslPtr bio);

@Native<Int Function(SslPtr)>(symbol: 'BIO_reset', isLeaf: true)
external int _bioReset(SslPtr bio);

@Native<Void Function(SslPtr)>(symbol: 'SSL_set_accept_state')
external void _acceptState(SslPtr ssl);

@Native<Int Function(SslPtr)>(symbol: 'SSL_version', isLeaf: true)
external int _version(SslPtr ssl);

@Native<Int Function(SslPtr)>(
  symbol: 'SSL_used_hello_retry_request',
  isLeaf: true,
)
external int _usedRetry(SslPtr ssl);

/// not a leaf: it calls the ALPN callback
@Native<Int Function(SslPtr)>(symbol: 'SSL_do_handshake')
external int _doHandshake(SslPtr ssl);

@Native<Int Function(SslPtr, Pointer<Uint8>, Int)>(
  symbol: 'SSL_read',
  isLeaf: true,
)
external int _read(SslPtr ssl, Pointer<Uint8> buf, int n);

@Native<Int Function(SslPtr, Pointer<Uint8>, Int)>(
  symbol: 'SSL_write',
  isLeaf: true,
)
external int _write(SslPtr ssl, Pointer<Uint8> buf, int n);

@Native<Int Function(SslPtr, Int)>(symbol: 'SSL_get_error', isLeaf: true)
external int _getError(SslPtr ssl, int rc);

@Native<Int Function(SslPtr)>(symbol: 'SSL_shutdown', isLeaf: true)
external int _shutdown(SslPtr ssl);

@Native<Void Function()>(symbol: 'ERR_clear_error', isLeaf: true)
external void _clearError();

@Native<Uint32 Function()>(symbol: 'ERR_get_error', isLeaf: true)
external int _errGet();

@Native<Void Function(Uint32, Pointer<Utf8>, Size)>(
  symbol: 'ERR_error_string_n',
  isLeaf: true,
)
external void _errString(int code, Pointer<Utf8> buf, int size);
