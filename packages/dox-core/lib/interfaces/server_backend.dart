/// The HTTP server under Dox, for `AppConfig.serverBackend`.
enum ServerBackend {
  /// dox_http_native: Rust owns the sockets. HTTP/1.1, HTTP/2, TLS,
  /// WebSocket, native file sending. The default.
  native,

  /// dox_http_server: pure Dart on Linux epoll. HTTP/1.1, HTTP/2,
  /// WebSocket, sendfile for files, and TLS through BoringSSL. Linux only.
  /// A prototype.
  dart,
}
