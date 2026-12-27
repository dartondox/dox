/// TLS of the Dox packages: BoringSSL (libdox_tls, see tool/build_tls.sh and
/// .ps1) through dart:ffi, for servers and clients.
///
/// Nothing here touches a socket. A [Tls] gets the records that came, and puts
/// the records to send into [Tls.outData]. So one recv and one send have many
/// records. All connections of an isolate use one output: take it, and call
/// [Tls.outClear], before the next call.
///
/// [Tls.read] and [Tls.write] are leaf calls on Dart memory. The handshake is
/// not a leaf call: its crypto takes long, and must not hold the garbage
/// collector of the other isolates.
@DefaultAsset('package:dox_io/tls.dart')
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' show malloc;

/// Must match `dox_tls_version` in tool/native/dox_tls.cc.
const int tlsVersion = 3;

/// What a server uses for its clients, or a client for its servers: the own
/// certificate, and the certificates that it trusts.
///
/// A new one has no certificate and trusts nothing. It is for one isolate.
final class TlsContext implements Finalizable {
  TlsContext() : _ptr = _newContext() {
    _free.attach(this, _ptr, detach: this);
  }

  static Pointer<Void> _newContext() {
    Tls.ensureLibrary();
    Pointer<Void> ptr = _contextNew();
    return ptr == nullptr ? throw TlsException(_noMemory) : ptr;
  }

  static final NativeFinalizer _free = NativeFinalizer(
    Native.addressOf<NativeFinalizerFunction>(_contextFree),
  );

  Pointer<Void> _ptr;

  Pointer<Void> get _open => _ptr == nullptr
      ? throw StateError('dox_io: the TLS context is closed')
      : _ptr;

  /// The own certificate, then the ones that signed it: PEM or PKCS12.
  void useChain(List<int> bytes, {String? password}) =>
      _load(_contextChain, bytes, password, 'the certificate chain');

  /// The private key of the certificate: PEM or PKCS12. An [ArgumentError] when
  /// there is no key that the [password] opens.
  void useKey(List<int> bytes, {String? password}) =>
      _load(_contextKey, bytes, password, 'the private key');

  /// A [TlsException] when the key is not the one of the certificate, or one of
  /// the two is missing.
  void check() => _done(_contextCheck(_open), 'the private key');

  /// Trusts these certificates, also one that did not sign itself.
  void trust(List<int> bytes, {String? password}) =>
      _load(_contextTrust, bytes, password, 'the trusted certificates');

  /// Trusts the root certificates of Mozilla that are in the library.
  void trustBundled() =>
      _done(_contextTrustBundled(_open), 'the trusted certificates');

  /// Trusts what the system trusts. macOS: the system does the check, and it
  /// adds what [trust] got. Windows: the `ROOT` store of the user and the
  /// machine. Linux: the certificates of the distribution, or those of
  /// [trustBundled] when it has none.
  void trustSystem() =>
      _done(_contextTrustSystem(_open), 'the trusted certificates');

  /// The names of these certificates go to the clients of a server, which can
  /// then choose a certificate.
  void setAuthorities(List<int> bytes, {String? password}) =>
      _load(_contextAuthorities, bytes, password, 'the client authorities');

  /// The protocols of ALPN, the best first, in the form of [encodeAlpn].
  /// For the servers or the clients of this context.
  void setAlpn(Uint8List protocols, {required bool server}) => _done(
    _contextAlpn(_open, protocols.address, protocols.length, server ? 1 : 0),
    'the ALPN protocols',
  );

  /// The form of a list of protocols in TLS. Each name has 1 to 255 bytes, and
  /// all of them less than 2^13.
  static Uint8List encodeAlpn(List<String> protocols) {
    BytesBuilder out = BytesBuilder();
    for (String protocol in protocols) {
      Uint8List name = utf8.encode(protocol);
      if (name.isEmpty || name.length > 255) {
        throw ArgumentError(
          'Length of protocol must be between 1 and 255 (was: ${name.length}).',
        );
      }
      out
        ..addByte(name.length)
        ..add(name);
    }
    if (out.length >= 1 << 13) {
      throw ArgumentError('The maximum message length supported is 2^13-1.');
    }
    return out.takeBytes();
  }

  /// The oldest version of TLS: 0x0303 is 1.2 (the default), 0x0304 is 1.3.
  set minVersion(int value) {
    if (_contextMinVersion(_open, value) == 0) {
      throw ArgumentError.value(value, 'minVersion');
    }
  }

  /// Clients let the server start a new handshake (TLS 1.2). Off by default.
  set renegotiate(bool value) => _contextRenegotiate(_open, value ? 1 : 0);

  /// Only modern algorithms and RSA keys of 2048 bits or more, and the name of
  /// a server must be in its subjectAltName. [Tls.client] takes no name that is
  /// not a DNS name. For clients of public servers.
  void strict() => _done(_contextStrict(_open), 'the algorithms');

  /// A server with this context uses [other] (its certificate, its ALPN and
  /// what it trusts) for a client that asks for [name]: a DNS name, or `*.` and
  /// a name.
  void addName(String name, TlsContext other) {
    Uint8List bytes = ascii.encode(name);
    if (_contextName(_open, bytes.address, bytes.length, other._open) == 0) {
      throw ArgumentError.value(name, 'name');
    }
  }

  /// Open connections go on.
  void close() {
    if (_ptr == nullptr) return;
    _free.detach(this);
    _contextFree(_ptr);
    _ptr = nullptr;
  }

  /// Not a leaf call: the key of a PKCS12 file takes long. So [bytes] go to
  /// native memory. They can be a key: that memory is cleared.
  void _load(
    int Function(Pointer<Void>, Pointer<Uint8>, int, Pointer<Uint8>) call,
    List<int> bytes,
    String? password,
    String what,
  ) {
    Pointer<Void> ptr = _open;
    Uint8List secret = utf8.encode(password ?? '');
    int size = bytes.length + secret.length + 1;
    Pointer<Uint8> memory = malloc<Uint8>(size);
    Uint8List view = memory.asTypedList(size)
      ..setAll(0, bytes)
      ..setAll(bytes.length, secret)
      ..[size - 1] = 0;
    int result;
    try {
      result = call(ptr, memory, bytes.length, memory + bytes.length);
    } finally {
      view.fillRange(0, size, 0);
      malloc.free(memory);
    }
    if (result < 0) {
      throw ArgumentError('Expected private key, but none was found');
    }
    _done(result, what);
  }

  void _done(int result, String what) {
    if (result != 1) {
      throw TlsException('dox_io: a problem with $what', _failureOf(_ptr));
    }
  }
}

/// One TLS connection. [close] it, also when it failed.
///
/// [handshake] and [read] give a count or one of [closed], [wait], [failed],
/// [ask] and [evaluate].
///
/// It is for one isolate, but that isolate can [lend] it to others.
final class Tls implements Finalizable {
  Tls._(this._ptr) : _borrowed = false {
    _free.attach(this, _ptr, detach: this);
  }

  Tls._loan(this._ptr) : _borrowed = true;

  /// The side of a server. With [request] it asks for a certificate of the
  /// client, with [require] it takes no client with none. The context must
  /// trust the one that signed it.
  factory Tls.server(
    TlsContext context, {
    bool request = false,
    bool require = false,
  }) => Tls._(
    _made(
      _tlsNew(
        context._open,
        _pipe.cast(),
        _server | (request ? _request : 0) | (require ? _require : 0),
        nullptr,
        0,
        0,
        0,
      ),
    ),
  );

  /// The side of a client. The certificate of the server must be for [name]: a
  /// DNS name as ASCII, or with [ip] the 4 or 16 bytes of an address. A
  /// [TlsException] when it can not be one.
  ///
  /// [asks]: a bad certificate gives [ask]. Without it, the handshake fails.
  /// [keyLog]: [takeKeyLog] has the lines for a key log file. Who has them can
  /// read all of the connection.
  /// [sessions]: the context keeps the sessions for this [name] and [port].
  /// The next handshake is short, and has no check of the certificate. Only a
  /// connection with a good certificate gives one.
  /// [anyName]: checks all of the certificate but its name, as
  /// `sslmode=verify-ca` of Postgres does. Then each certificate of a trusted
  /// authority is good. So trust only an authority that signs for no one else,
  /// and never the public ones: they sign for an attacker too. The server still
  /// hears the [name].
  factory Tls.client(
    TlsContext context,
    Uint8List name, {
    bool ip = false,
    int port = 0,
    bool asks = false,
    bool keyLog = false,
    bool sessions = false,
    bool anyName = false,
  }) {
    Pointer<Void> open = context._open;
    int flags =
        (asks ? _asks : 0) |
        (keyLog ? _keyLogs : 0) |
        (sessions ? _keeps : 0) |
        (anyName ? _anyName : 0);
    return Tls._(
      _made(
        _tlsNewLeaf(
          open,
          _pipe.cast(),
          flags,
          name.address,
          name.length,
          ip ? 1 : 0,
          port,
        ),
      ),
    );
  }

  /// The connection that another isolate of this process gave with [lend], also
  /// one of another isolate group. All calls work as for the owner. [close]
  /// gives it back, and the end of this isolate does too.
  ///
  /// A [TlsException] when the [ticket] was used before, or the owner closed
  /// the connection.
  factory Tls.borrow(int ticket) {
    Pointer<Void> ptr = _tlsBorrow(ticket, _pipe.cast());
    if (ptr == nullptr) {
      throw const TlsException(
        'dox_io: no TLS connection for this ticket: it was used, or the owner '
        'closed the connection',
      );
    }
    return Tls._loan(ptr);
  }

  static Pointer<Void> _made(Pointer<Void> ptr) => ptr == nullptr
      ? throw const TlsException(
          'dox_io: no TLS connection: a bad name, or no memory',
        )
      : ptr;

  // the bits of `flags` in dox_tls_new
  static const int _server = 1;
  static const int _request = 2;
  static const int _require = 4;
  static const int _asks = 8;
  static const int _keyLogs = 16;
  static const int _keeps = 32;
  static const int _anyName = 64;

  /// The other side closed TLS (close_notify): the end of the data.
  ///
  /// When the socket ends with no [closed], the data can be cut: someone in the
  /// network can end a TCP connection. A protocol whose message ends with the
  /// connection must check this. One that knows the length of its messages
  /// finds the cut itself.
  static const int closed = 0;

  /// all records are used: more must come
  static const int wait = -1;

  /// a bad certificate, a bad record or an alert: see [failure]
  static const int failed = -2;

  /// The certificate of the server is bad: call [accept], then [handshake].
  static const int ask = -3;

  /// macOS: the system must check the certificate: call [evaluated], then
  /// [handshake].
  static const int evaluate = -4;

  static final NativeFinalizer _free = NativeFinalizer(
    Native.addressOf<NativeFinalizerFunction>(_tlsFree),
  );

  Pointer<Void> _ptr;

  final bool _borrowed;

  /// in place of [_ptr] after [lend]
  Pointer<Void> _lent = nullptr;

  Pointer<Void> get _open => _ptr == nullptr
      ? throw StateError(
          'dox_io: the TLS connection is '
          '${_lent == nullptr ? 'closed' : 'lent to another isolate'}',
        )
      : _ptr;

  // ---- the library ----

  /// True when the library is there. The names in it are in no other library,
  /// so they are never found in the BoringSSL of the Dart VM.
  static final bool hasLibrary = _hasLibrary();

  static bool _hasLibrary() {
    try {
      return _version() == tlsVersion;
    } on ArgumentError {
      // the build hook had no library for this platform
      return false;
    }
  }

  static void ensureLibrary() {
    if (hasLibrary) return;
    String lib = Platform.isWindows
        ? 'dox_tls.dll'
        : (Platform.isMacOS ? 'libdox_tls.dylib' : 'libdox_tls.so');
    String tool = Platform.isWindows
        ? 'tool/build_tls.ps1'
        : 'tool/build_tls.sh';
    throw TlsException(
      'dox_io: no TLS library ($lib). Build it with $tool of dox_io, or set '
      'the lib_path user define of dox_io in the root pubspec.yaml.',
    );
  }

  /// how many root certificates the library has
  static int get bundledRoots => _rootCount();

  // ---- the pipe ----

  /// `Pipe` in dox_tls.cc: used, out, out_end, more
  static final Pointer<Int64> _pipe = _newPipe();

  static final NativeFinalizer _freePipe = NativeFinalizer(
    Native.addressOf<NativeFinalizerFunction>(_pipeFree),
  );

  /// holds the pipe until the isolate ends
  static final _PipeOwner _owner = _PipeOwner();

  static Pointer<Int64> _newPipe() {
    ensureLibrary();
    Pointer<Int64> pipe = _pipeNew();
    if (pipe == nullptr) throw const TlsException(_noMemory);
    _freePipe.attach(_owner, pipe.cast());
    return pipe;
  }

  /// native memory for the records of a handshake
  static final Uint8List _shake = _newShake();

  static Uint8List _newShake() {
    Int64List size = Int64List(1);
    Pointer<Uint8> data = _pipeShake(_pipe, size.address);
    return data.asTypedList(size[0]);
  }

  /// How many bytes of the records the last [handshake] or [read] took. It
  /// needs the others again.
  static int used = 0;

  /// The last [read] has more to give, with no new record.
  static bool get more => _pipe[3] != 0;

  /// how many bytes of records wait in [outData]
  static int get outLength => _pipe[2];

  /// The records to send: valid until the next TLS call.
  static Pointer<Uint8> get outData => Pointer<Uint8>.fromAddress(_pipe[1]);

  /// A view of [outData].
  static Uint8List get outBytes => outData.asTypedList(outLength);

  /// The records in [outData] are taken.
  static void outClear() => _pipe[2] = 0;

  // ---- the connection ----

  /// Goes on with the handshake, with the records raw[from, to): 1 when it is
  /// done, else a result. Send [outData] after it, also when it [failed]: the
  /// other side then gets the reason.
  int handshake(Uint8List raw, int from, int to) {
    RangeError.checkValidRange(from, to, raw.length);
    int at = from;
    while (true) {
      int n = to - at < _shake.length ? to - at : _shake.length;
      _shake.setRange(0, n, raw, at);
      int result = _tlsHandshake(_open, n);
      at += _pipe[0];
      if (result == wait && at < to && _pipe[0] > 0) continue;
      used = at - from;
      return result;
    }
  }

  /// Reads data into buf[0, n), with the records raw[from, to): the count, or a
  /// result. See [used] and [more]. It does not know of the end of the socket:
  /// see [closed] for data that is cut.
  int read(Uint8List raw, int from, int to, Uint8List buf, [int? n]) {
    n ??= buf.length;
    RangeError.checkValueInInterval(n, 0, buf.length, 'n');
    RangeError.checkValidRange(from, to, raw.length);
    int got = _tlsRead(
      _open,
      raw.address,
      raw.length,
      from,
      to,
      buf.address,
      n,
    );
    used = _pipe[0];
    return got;
  }

  /// Encrypts all of [data] into [outData]: true, or false when the connection
  /// failed.
  bool write(Uint8List data) =>
      _tlsWrite(_open, data.address, data.length) == data.length;

  /// As [write], but for a client with [TlsContext.renegotiate]: [wait] when
  /// the server makes a new handshake. Then it took nothing.
  int tryWrite(Uint8List data) => _tlsWrite(_open, data.address, data.length);

  /// Puts a close_notify into [outData]: the other side then knows that it has
  /// all the data.
  void shutdown() => _tlsShutdown(_open);

  /// After [ask]: [good] takes the certificate that the check did not.
  void accept(bool good) => _tlsVerdict(_open, verifyError, good ? 1 : 0);

  /// Why the certificate is bad: a number of BoringSSL.
  int get verifyError => _tlsVerifyError(_open);

  /// After [evaluate]: the check of the system, on another isolate because it
  /// can wait for the network. 0: the certificate is good. Then call [judge].
  Future<int> evaluated() {
    int job = _tlsJob(_open).address;
    return Isolate.run(_evaluation(job), debugName: 'dox_io certificate');
  }

  static int Function() _evaluation(int job) =>
      () => _evaluate(Pointer<Void>.fromAddress(job));

  /// The result of [evaluated]. With [good], a bad certificate is taken.
  void judge(int error, {bool good = false}) =>
      _tlsVerdict(_open, error, good ? 1 : 0);

  /// Why it [failed]. The text has the form of `dart:io`, and no data of the
  /// connection.
  OSError get failure => _failureOf(_open);

  /// For a server that sent [flights] flights in the handshake: true while a
  /// step to come can still do costly crypto.
  bool costlyAhead(int flights) => _tlsCostly(_open, flights) != 0;

  /// The handshake was a short one, with a session.
  bool get resumed => _tlsResumed(_open) != 0;

  /// The version of TLS: 0x0303 is 1.2, 0x0304 is 1.3.
  int get protocolVersion => _tlsProtocol(_open);

  /// The protocol of ALPN, or null.
  String? get alpn {
    Uint8List name = Uint8List(255);
    int n = _tlsAlpn(_open, name.address, name.length);
    return n == 0 ? null : utf8.decode(Uint8List.sublistView(name, 0, n));
  }

  /// The protocols of a client, instead of those of its context, in the form of
  /// [TlsContext.encodeAlpn]. Set them before the handshake.
  set protocols(Uint8List value) {
    if (_tlsSetAlpn(_open, value.address, value.length) == 0) {
      throw ArgumentError.value(value, 'protocols');
    }
  }

  /// The certificate of the other side, or null.
  X509Certificate? get certificate {
    Uint8List data = _copy(_tlsCertificate);
    return data.isEmpty ? null : _Certificate(data);
  }

  /// The new lines for a key log file, each with its line end.
  String takeKeyLog() => ascii.decode(_copy(_tlsKeyLog));

  Uint8List _copy(int Function(Pointer<Void>, Pointer<Uint8>, int) give) {
    int size = give(_open, nullptr, 0);
    if (size == 0) return Uint8List(0);
    Pointer<Uint8> memory = malloc<Uint8>(size);
    Uint8List view = memory.asTypedList(size);
    try {
      give(_open, memory, size);
      return Uint8List.fromList(view);
    } finally {
      view.fillRange(0, size, 0);
      malloc.free(memory);
    }
  }

  /// Lets one other isolate use the connection: the ticket for [Tls.borrow].
  /// This isolate stays the owner. From now on it can only [close] this object,
  /// or [lend] it again. To use the connection itself, it borrows it too.
  ///
  /// ```dart
  /// // the owner: [tls] can be new, or in use for a long time
  /// port.send((fd, tls.lend()));
  ///
  /// // the other isolate
  /// Tls tls = Tls.borrow(ticket);
  /// // ... handshake, read and write
  /// if (!tls.idle) return broken();
  /// tls.close();
  /// owner.send(fd);
  /// ```
  ///
  /// The rules:
  ///
  /// - One isolate at a time. Lend it again only after the other isolate said
  ///   that it closed its [Tls], or after its end. Nothing checks this, and two
  ///   isolates at once destroy the memory of the connection.
  /// - The records are not in this object: send all of [outData], and use all
  ///   records that came, before it moves. [idle] tells about the rest.
  /// - An isolate that ended with no word can have made records that it did not
  ///   send. The memory is good, but the other side then finds a bad record.
  ///   So close such a connection.
  /// - Change nothing in the [TlsContext] while others do a handshake. It can
  ///   be closed.
  /// - The connection keeps no new sessions for its context.
  /// - Keep this object: when it is gone, the ticket has no use.
  ///
  /// A [StateError] when records of this connection wait in [outData], for a
  /// closed connection and for a borrowed one.
  int lend() {
    if (_borrowed) {
      throw StateError('dox_io: only its owner can lend a TLS connection');
    }
    Pointer<Void> ptr = _lent == nullptr ? _open : _lent;
    int ticket = _tlsLend(ptr, _pipe.cast());
    if (ticket == 0) {
      throw StateError('dox_io: send the records of the TLS connection first');
    }
    _lent = ptr;
    _ptr = nullptr;
    return ticket;
  }

  /// The connection is open, and nothing is under way in it: it has no part of
  /// a record, no data for [read], and no records in [outData].
  ///
  /// It does not know which records the caller has: some that the socket did
  /// not take yet, or some that [read] did not use.
  bool get idle => _tlsIdle(_open) != 0;

  /// Frees it. It sends nothing, see [shutdown].
  ///
  /// For a borrowed one: gives it back. For the owner of a lent one: a ticket
  /// has no use from now on, and an isolate that borrowed it can go on. The
  /// last one frees the memory.
  void close() {
    Pointer<Void> ptr = _lent == nullptr ? _ptr : _lent;
    if (ptr == nullptr) return;
    _ptr = nullptr;
    _lent = nullptr;
    if (_borrowed) return _tlsGiveBack(ptr, _pipe.cast());
    _free.detach(this);
    _tlsFree(ptr);
  }
}

final class _PipeOwner implements Finalizable {}

const String _noMemory = 'dox_io: no memory for TLS';

OSError _failureOf(Pointer<Void> owner) {
  Int64List code = Int64List(1);
  Uint8List text = Uint8List(1024);
  int size = _failure(owner, text.address, text.length, code.address);
  if (size > text.length) {
    text = Uint8List(size);
    size = _failure(owner, text.address, text.length, code.address);
  }
  return OSError(latin1.decode(Uint8List.sublistView(text, 0, size)), code[0]);
}

/// The bytes of `dox_tls_certificate`.
final class _Certificate implements X509Certificate {
  _Certificate(this._data) : _head = Int64List.sublistView(_data, 0, 40);

  final Uint8List _data;
  final Int64List _head;

  static const int _names = 40 + 20;

  @override
  DateTime get startValidity => _time(_head[0]);

  @override
  DateTime get endValidity => _time(_head[1]);

  static DateTime _time(int seconds) =>
      DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);

  @override
  late final Uint8List sha1 = _data.sublist(40, _names);

  @override
  String get subject => _text(_names, _head[2]);

  @override
  String get issuer => _text(_names + _head[2], _head[3]);

  String _text(int from, int size) =>
      utf8.decode(Uint8List.sublistView(_data, from, from + size));

  @override
  late final Uint8List der = _data.sublist(_names + _head[2] + _head[3]);

  @override
  late final String pem = _pem();

  String _pem() {
    String text = base64.encode(der);
    StringBuffer out = StringBuffer('-----BEGIN CERTIFICATE-----\n');
    for (int i = 0; i < text.length; i += 64) {
      int end = i + 64 < text.length ? i + 64 : text.length;
      out.writeln(text.substring(i, end));
    }
    out.writeln('-----END CERTIFICATE-----');
    return out.toString();
  }
}

// ---- libdox_tls (tool/native/dox_tls.cc, bundled by hook/build.dart) ----

typedef _LoadC = Int32 Function(
  Pointer<Void>,
  Pointer<Uint8>,
  Int64,
  Pointer<Uint8>,
);
typedef _GiveC = Int64 Function(Pointer<Void>, Pointer<Uint8>, Int64);
typedef _ReadC = Int64 Function(
  Pointer<Void>,
  Pointer<Uint8>,
  Int64,
  Int64,
  Int64,
  Pointer<Uint8>,
  Int64,
);
typedef _NewC = Pointer<Void> Function(
  Pointer<Void>,
  Pointer<Void>,
  Int32,
  Pointer<Uint8>,
  Int64,
  Int32,
  Int32,
);

/// The hash of [Rsa.encrypt], for the data and for the mask (MGF1).
enum OaepHash {
  /// What MySQL uses. SHA-1 is weak for signatures, but not in OAEP.
  sha1(1),
  sha256(256);

  const OaepHash(this._code);

  final int _code;
}

/// RSA with a public key.
abstract final class Rsa {
  /// [data] encrypted for the owner of [publicKey], with OAEP padding and no
  /// label. The key is PEM: `BEGIN PUBLIC KEY` or `BEGIN RSA PUBLIC KEY`. Bytes
  /// after its end do no harm.
  ///
  /// It is for a short secret. The most bytes: the size of the key, minus two
  /// times the hash, minus 2. That is 214 for 2048 bits and SHA-1.
  ///
  /// A [TlsException] for a bad key, for a key that is not RSA, for too much
  /// data, and when there is no library.
  ///
  /// It does not say whose key it is. A [publicKey] that came over a connection
  /// with no TLS can be the key of an attacker.
  ///
  /// ```dart
  /// // MySQL, caching_sha2_password: the password and a 0, XOR the nonce
  /// Uint8List answer = Rsa.encrypt(keyOfServer, secret);
  /// ```
  static Uint8List encrypt(
    Uint8List publicKey,
    Uint8List data, {
    OaepHash hash = OaepHash.sha1,
  }) {
    Tls.ensureLibrary();
    // the largest key that BoringSSL takes has 16384 bits
    Uint8List out = Uint8List(2048);
    Int64List most = Int64List(1);
    int size = _rsaEncrypt(
      publicKey.address,
      publicKey.length,
      data.address,
      data.length,
      hash._code,
      out.address,
      out.length,
      most.address,
    );
    if (size >= 0) return Uint8List.sublistView(out, 0, size);
    throw TlsException(switch (size) {
      -1 => 'dox_io: no usable public key in the PEM text',
      -2 => 'dox_io: the public key is not an RSA key',
      -3 when most[0] < 0 => 'dox_io: the RSA key is too small for this hash',
      -3 =>
        'dox_io: ${data.length} bytes are too many for this RSA key, '
            'the most is ${most[0]}',
      _ => 'dox_io: the RSA encryption failed',
    });
  }
}

@Native<Int32 Function()>(symbol: 'dox_tls_version', isLeaf: true)
external int _version();

@Native<Int32 Function()>(symbol: 'dox_tls_root_count')
external int _rootCount();

@Native<Int64 Function(Pointer<Void>, Pointer<Uint8>, Int64, Pointer<Int64>)>(
  symbol: 'dox_tls_failure',
  isLeaf: true,
)
external int _failure(
  Pointer<Void> owner,
  Pointer<Uint8> out,
  int room,
  Pointer<Int64> code,
);

@Native<Pointer<Void> Function()>(symbol: 'dox_tls_context_new')
external Pointer<Void> _contextNew();

@Native<Void Function(Pointer<Void>)>(symbol: 'dox_tls_context_free')
external void _contextFree(Pointer<Void> context);

@Native<_LoadC>(symbol: 'dox_tls_context_chain')
external int _contextChain(
  Pointer<Void> context,
  Pointer<Uint8> data,
  int n,
  Pointer<Uint8> password,
);

@Native<_LoadC>(symbol: 'dox_tls_context_key')
external int _contextKey(
  Pointer<Void> context,
  Pointer<Uint8> data,
  int n,
  Pointer<Uint8> password,
);

@Native<_LoadC>(symbol: 'dox_tls_context_trust')
external int _contextTrust(
  Pointer<Void> context,
  Pointer<Uint8> data,
  int n,
  Pointer<Uint8> password,
);

@Native<_LoadC>(symbol: 'dox_tls_context_authorities')
external int _contextAuthorities(
  Pointer<Void> context,
  Pointer<Uint8> data,
  int n,
  Pointer<Uint8> password,
);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'dox_tls_context_check')
external int _contextCheck(Pointer<Void> context);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'dox_tls_context_trust_bundled')
external int _contextTrustBundled(Pointer<Void> context);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'dox_tls_context_trust_system')
external int _contextTrustSystem(Pointer<Void> context);

@Native<Int32 Function(Pointer<Void>, Pointer<Uint8>, Int64, Int32)>(
  symbol: 'dox_tls_context_alpn',
  isLeaf: true,
)
external int _contextAlpn(
  Pointer<Void> context,
  Pointer<Uint8> list,
  int n,
  int server,
);

@Native<Int32 Function(Pointer<Void>, Int32)>(
  symbol: 'dox_tls_context_min_version',
)
external int _contextMinVersion(Pointer<Void> context, int version);

@Native<Void Function(Pointer<Void>, Int32)>(
  symbol: 'dox_tls_context_renegotiate',
)
external void _contextRenegotiate(Pointer<Void> context, int allow);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'dox_tls_context_strict')
external int _contextStrict(Pointer<Void> context);

@Native<Int32 Function(Pointer<Void>, Pointer<Uint8>, Int64, Pointer<Void>)>(
  symbol: 'dox_tls_context_name',
  isLeaf: true,
)
external int _contextName(
  Pointer<Void> context,
  Pointer<Uint8> name,
  int n,
  Pointer<Void> other,
);

@Native<Pointer<Int64> Function()>(symbol: 'dox_tls_pipe_new')
external Pointer<Int64> _pipeNew();

@Native<Void Function(Pointer<Void>)>(symbol: 'dox_tls_pipe_free')
external void _pipeFree(Pointer<Void> pipe);

@Native<Pointer<Uint8> Function(Pointer<Int64>, Pointer<Int64>)>(
  symbol: 'dox_tls_pipe_shake',
  isLeaf: true,
)
external Pointer<Uint8> _pipeShake(Pointer<Int64> pipe, Pointer<Int64> size);

@Native<_NewC>(symbol: 'dox_tls_new')
external Pointer<Void> _tlsNew(
  Pointer<Void> context,
  Pointer<Void> pipe,
  int flags,
  Pointer<Uint8> name,
  int n,
  int ip,
  int port,
);

@Native<_NewC>(symbol: 'dox_tls_new', isLeaf: true)
external Pointer<Void> _tlsNewLeaf(
  Pointer<Void> context,
  Pointer<Void> pipe,
  int flags,
  Pointer<Uint8> name,
  int n,
  int ip,
  int port,
);

@Native<Void Function(Pointer<Void>)>(symbol: 'dox_tls_free')
external void _tlsFree(Pointer<Void> tls);

@Native<Int64 Function(Pointer<Void>, Pointer<Void>)>(
  symbol: 'dox_tls_lend',
  isLeaf: true,
)
external int _tlsLend(Pointer<Void> tls, Pointer<Void> pipe);

@Native<Pointer<Void> Function(Int64, Pointer<Void>)>(
  symbol: 'dox_tls_borrow',
  isLeaf: true,
)
external Pointer<Void> _tlsBorrow(int ticket, Pointer<Void> pipe);

@Native<Void Function(Pointer<Void>, Pointer<Void>)>(
  symbol: 'dox_tls_give_back',
)
external void _tlsGiveBack(Pointer<Void> tls, Pointer<Void> pipe);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'dox_tls_idle', isLeaf: true)
external int _tlsIdle(Pointer<Void> tls);

@Native<Int32 Function(Pointer<Void>, Pointer<Uint8>, Int64)>(
  symbol: 'dox_tls_set_alpn',
  isLeaf: true,
)
external int _tlsSetAlpn(Pointer<Void> tls, Pointer<Uint8> list, int n);

@Native<Int64 Function(Pointer<Void>, Int64)>(symbol: 'dox_tls_handshake')
external int _tlsHandshake(Pointer<Void> tls, int n);

@Native<_ReadC>(symbol: 'dox_tls_read', isLeaf: true)
external int _tlsRead(
  Pointer<Void> tls,
  Pointer<Uint8> raw,
  int rawSize,
  int from,
  int to,
  Pointer<Uint8> out,
  int n,
);

@Native<_GiveC>(symbol: 'dox_tls_write', isLeaf: true)
external int _tlsWrite(Pointer<Void> tls, Pointer<Uint8> data, int n);

@Native<Void Function(Pointer<Void>)>(symbol: 'dox_tls_shutdown', isLeaf: true)
external void _tlsShutdown(Pointer<Void> tls);

@Native<Void Function(Pointer<Void>, Int32, Int32)>(
  symbol: 'dox_tls_verdict',
  isLeaf: true,
)
external void _tlsVerdict(Pointer<Void> tls, int error, int accept);

@Native<Int32 Function(Pointer<Void>)>(
  symbol: 'dox_tls_verify_error',
  isLeaf: true,
)
external int _tlsVerifyError(Pointer<Void> tls);

@Native<Pointer<Void> Function(Pointer<Void>)>(
  symbol: 'dox_tls_job',
  isLeaf: true,
)
external Pointer<Void> _tlsJob(Pointer<Void> tls);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'dox_tls_evaluate')
external int _evaluate(Pointer<Void> job);

@Native<Int32 Function(Pointer<Void>, Int32)>(
  symbol: 'dox_tls_costly',
  isLeaf: true,
)
external int _tlsCostly(Pointer<Void> tls, int flights);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'dox_tls_resumed', isLeaf: true)
external int _tlsResumed(Pointer<Void> tls);

@Native<Int32 Function(Pointer<Void>)>(symbol: 'dox_tls_protocol', isLeaf: true)
external int _tlsProtocol(Pointer<Void> tls);

@Native<_GiveC>(symbol: 'dox_tls_alpn', isLeaf: true)
external int _tlsAlpn(Pointer<Void> tls, Pointer<Uint8> out, int room);

@Native<_GiveC>(symbol: 'dox_tls_certificate')
external int _tlsCertificate(Pointer<Void> tls, Pointer<Uint8> out, int room);

@Native<_GiveC>(symbol: 'dox_tls_key_log')
external int _tlsKeyLog(Pointer<Void> tls, Pointer<Uint8> out, int room);

/// A leaf call, also for the crypto: the public part of RSA is short.
@Native<
  Int64 Function(
    Pointer<Uint8>,
    Int64,
    Pointer<Uint8>,
    Int64,
    Int32,
    Pointer<Uint8>,
    Int64,
    Pointer<Int64>,
  )
>(symbol: 'dox_tls_rsa_encrypt', isLeaf: true)
external int _rsaEncrypt(
  Pointer<Uint8> pem,
  int n,
  Pointer<Uint8> data,
  int size,
  int hash,
  Pointer<Uint8> out,
  int room,
  Pointer<Int64> most,
);
