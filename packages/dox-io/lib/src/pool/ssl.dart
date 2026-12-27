/// The TLS connections of one pool.
library;

import 'dart:convert';
import 'dart:io' show File, FileSystemException, InternetAddress, TlsException;
import 'dart:typed_data';

import 'package:dox_io/src/pool/driver.dart';
import 'package:dox_io/tls.dart';

/// Makes the [Tls] objects of a pool. Only the keeper has one: it owns the
/// objects, as the sockets, and lends them to the links.
final class Ssl {
  /// Throws a [TlsException] when it can not use what [driver] trusts.
  Ssl(PoolDriver driver, PoolSettings settings)
    : _address = InternetAddress.tryParse(settings.host)?.rawAddress,
      _host = utf8.encode(settings.host),
      _anyName = settings.anyName {
    // All of it before the first connection: the context never changes while
    // a link does a handshake.
    _context.strict();
    if (settings.checksTls) driver.trust(_context, settings);
  }

  final TlsContext _context = TlsContext();
  final Uint8List _host;

  /// The host is an IP address: its bytes.
  final Uint8List? _address;

  /// see [PoolSettings.anyName]
  final bool _anyName;

  /// A new connection. Throws [TlsException], eg. for a host that can be in no
  /// certificate.
  Tls connect() => Tls.client(
    _context,
    _address ?? _host,
    ip: _address != null,
    asks: true,
    anyName: _anyName,
  );

  /// It makes no more connections.
  bool isClosed = false;

  /// The connections go on.
  void close() {
    isClosed = true;
    _context.close();
  }

  static String textOf(TlsException e) {
    String? why = e.osError?.message.trim();
    return why == null || why.isEmpty ? e.message : '${e.message}: $why';
  }

  /// Trusts the certificates in the PEM file [path]. Throws a [TlsException]
  /// for a bad file. [option]: how the app gave the path.
  static void trustFile(TlsContext context, String path, String option) {
    Uint8List bytes;
    try {
      bytes = File(path).readAsBytesSync();
    } on FileSystemException catch (e) {
      throw TlsException(
        'can not read $option $path: ${e.osError?.message ?? e.message}',
      );
    }
    if (!latin1.decode(bytes).contains('-----BEGIN')) {
      throw TlsException('$option $path has no certificate');
    }
    try {
      context.trust(bytes);
    } on TlsException catch (e) {
      throw TlsException('$option $path is not a valid PEM file: ${textOf(e)}');
    }
  }
}
