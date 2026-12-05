/// The HTTP server under Dox, for `AppConfig.serverBackend`.
enum ServerBackend {
  /// dox_http_native: Rust owns the sockets. HTTP/1.1, HTTP/2, TLS,
  /// WebSocket, native file sending. The default.
  native,

  /// dox_http_server: pure Dart on epoll (Linux), kqueue (macOS) or
  /// WSAPoll (Windows). HTTP/1.1, HTTP/2, gRPC, WebSocket, sendfile for
  /// files, and TLS through BoringSSL. On Windows, file bytes come through
  /// Dart. Windows on arm64 has no ready-built TLS library.
  /// A prototype.
  dart,
}
