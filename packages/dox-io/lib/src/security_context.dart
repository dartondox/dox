import 'dart:io' as io;

import 'package:dox_io/tls.dart';

/// The `SecurityContext` of `dart:io`, for the secure sockets of this package
/// too.
///
/// At run time it is one of `dart:io`, so an `HttpClient` or an `HttpServer`
/// takes it. Each call goes to that one first, which gives the errors of
/// `dart:io`, and then to the TLS of this package. A call through the type of
/// `dart:io` (or `dynamic`) does not come here: the sockets of this package
/// then miss that certificate, and trust less.
extension type SecurityContext._(io.SecurityContext _context)
    implements io.SecurityContext {
  /// See `SecurityContext` of `dart:io`. [withTrustedRoots]: it trusts what
  /// the system trusts.
  factory SecurityContext({bool withTrustedRoots = false}) =>
      SecurityContext._(io.SecurityContext(withTrustedRoots: withTrustedRoots))
        .._attach(withTrustedRoots);

  /// The one that a client uses when it gets none. It trusts what the system
  /// trusts, see [TlsContext.trustSystem].
  static SecurityContext get defaultContext {
    SecurityContext context = SecurityContext._(
      io.SecurityContext.defaultContext,
    );
    if (_all[context._context] == null) context._attach(true);
    return context;
  }

  @Deprecated('This feature is always available')
  static bool get alpnSupported => true;

  /// the context of this package that belongs to one of `dart:io`
  static final Expando<TlsContext> _all = Expando<TlsContext>();

  /// With no library, a context is still good for the `HttpClient` of
  /// `dart:io`. The first secure socket then says what is missing.
  void _attach(bool withTrustedRoots) {
    if (!Tls.hasLibrary) return;
    TlsContext tls = TlsContext();
    if (withTrustedRoots) tls.trustSystem();
    _all[_context] = tls;
  }

  /// For the sockets of this package: the setup of [context], or that of
  /// [defaultContext].
  static TlsContext tlsOf(io.SecurityContext? context) {
    Tls.ensureLibrary();
    context ??= defaultContext._context;
    if (identical(context, io.SecurityContext.defaultContext)) {
      context = defaultContext._context;
    }
    TlsContext? tls = _all[context];
    if (tls == null) {
      throw ArgumentError(
        'dart:io made this SecurityContext. Make it with the SecurityContext '
        'of package:dox_io/dox_io.dart.',
      );
    }
    // these two are fields: a set goes only to dart:io
    return tls
      ..minVersion =
          context.minimumTlsProtocolVersion == io.TlsProtocolVersion.tls1_3
          ? 0x0304
          : 0x0303
      ..renegotiate = context.allowLegacyUnsafeRenegotiation;
  }

  TlsContext? get _tls => _all[_context];

  void usePrivateKey(String file, {String? password}) =>
      usePrivateKeyBytes(io.File(file).readAsBytesSync(), password: password);

  void usePrivateKeyBytes(List<int> keyBytes, {String? password}) {
    _context.usePrivateKeyBytes(keyBytes, password: password);
    _tls?.useKey(keyBytes, password: password);
  }

  void setTrustedCertificates(String file, {String? password}) =>
      setTrustedCertificatesBytes(
        io.File(file).readAsBytesSync(),
        password: password,
      );

  void setTrustedCertificatesBytes(List<int> certBytes, {String? password}) {
    _context.setTrustedCertificatesBytes(certBytes, password: password);
    _tls?.trust(certBytes, password: password);
  }

  void useCertificateChain(String file, {String? password}) =>
      useCertificateChainBytes(
        io.File(file).readAsBytesSync(),
        password: password,
      );

  void useCertificateChainBytes(List<int> chainBytes, {String? password}) {
    _context.useCertificateChainBytes(chainBytes, password: password);
    _tls?.useChain(chainBytes, password: password);
  }

  void setClientAuthorities(String file, {String? password}) =>
      setClientAuthoritiesBytes(
        io.File(file).readAsBytesSync(),
        password: password,
      );

  void setClientAuthoritiesBytes(List<int> authCertBytes, {String? password}) {
    _context.setClientAuthoritiesBytes(authCertBytes, password: password);
    _tls?.setAuthorities(authCertBytes, password: password);
  }

  void setAlpnProtocols(List<String> protocols, bool isServer) {
    _context.setAlpnProtocols(protocols, isServer);
    _tls?.setAlpn(TlsContext.encodeAlpn(protocols), server: isServer);
  }
}
