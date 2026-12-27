// The certificate of DoxHttpServer. The TLS itself is package:dox_io/tls.dart.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/tls.dart';
import 'package:ffi/ffi.dart' show StringUtf8Pointer, Utf8, Utf8Pointer, malloc;

/// The certificate and key files of an HTTPS port (PEM). Linux, macOS and
/// Windows. Windows on arm64 has no ready-built TLS library: set the
/// `lib_path` user define of dox_io to a library for that CPU.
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
    Pointer<Int64> pem = TlsFiles.read(this);
    try {
      TlsFiles.context(this, pem, http2: false).close();
    } finally {
      malloc.free(pem);
    }
  }
}

/// The files of [DoxTlsOptions], and the bytes of them that all isolates of
/// the process use.
abstract final class TlsFiles {
  /// The files of [options] in one native block: [certificate length,
  /// key length] (2 Int64), then the bytes. Throws a [TlsException] when
  /// a file can not be read.
  static Pointer<Int64> read(DoxTlsOptions options) {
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

  static final Uint8List _h2 = TlsContext.encodeAlpn(<String>[
    'h2',
    'http/1.1',
  ]);
  static final Uint8List _http11 = TlsContext.encodeAlpn(<String>['http/1.1']);

  /// The protocols of [context]: with [http2], `h2` is the first choice. A
  /// client that offers none of them speaks HTTP/1.1.
  static void setHttp2(TlsContext context, {required bool http2}) =>
      context.setAlpn(http2 ? _h2 : _http11, server: true);

  /// A context with the PEM bytes [pem] (see [read]) of [options]: TLS 1.2
  /// and 1.3. Throws a [TlsException] for a bad certificate or key.
  static TlsContext context(
    DoxTlsOptions options,
    Pointer<Int64> pem, {
    required bool http2,
  }) {
    Pointer<Uint8> bytes = (pem + 2).cast<Uint8>();
    TlsContext context = TlsContext();
    try {
      try {
        context.useChain(bytes.asTypedList(pem[0]));
      } on TlsException catch (e) {
        bool broken = latin1
            .decode(bytes.asTypedList(pem[0]))
            .contains(RegExp('-----BEGIN (X509 |TRUSTED )?CERTIFICATE-----'));
        throw TlsException(
          'dox_http_server: ${broken ? 'a broken' : 'no PEM'} certificate in '
          '${options.certificatePath}: ${e.osError?.message.trim()}',
        );
      }
      try {
        context
          ..useKey((bytes + pem[0]).asTypedList(pem[1]))
          ..check();
      } on ArgumentError {
        throw TlsException(
          'dox_http_server: no PEM private key in ${options.keyPath}',
        );
      } on TlsException {
        throw TlsException(
          'dox_http_server: the key in ${options.keyPath} does not fit '
          'the certificate',
        );
      }
      setHttp2(context, http2: http2);
    } catch (_) {
      context.close();
      rethrow;
    }
    return context;
  }

  /// The PEM bytes the servers of the process with the files of
  /// [options] use now: the address of a [read] block, 0 for none yet. A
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
}
