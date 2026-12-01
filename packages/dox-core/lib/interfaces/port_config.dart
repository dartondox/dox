import 'package:dox_http_native/dox_http_native.dart' show TlsOptions;

/// One more port of the app with its own [http2] and [tls], for
/// `AppConfig.ports`.
///
/// ```
/// ports: <PortConfig>[
///   PortConfig(8443, http2: true, tls: TlsOptions(
///     certificatePath: 'cert.pem',
///     keyPath: 'key.pem',
///   )),
/// ],
/// ```
class PortConfig {
  const PortConfig(this.port, {this.http2 = false, this.tls});

  /// The port to listen on.
  final int port;

  /// Let this port also speak HTTP/2. `AppConfig.http2` is not used for
  /// this port. Default false.
  final bool http2;

  /// Serve HTTPS on this port. `AppConfig.tls` is not used for this port.
  /// Default null: plain HTTP.
  final TlsOptions? tls;
}
