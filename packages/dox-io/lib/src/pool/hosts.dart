/// The addresses of the server of one pool.
library;

import 'dart:io' show InternetAddress;

/// Asks for the addresses of a host one time, and again only after a connect
/// that failed or the end of a connection that was open for its whole time.
/// While that lookup fails, the last good ones stay: the server can be there
/// when the DNS is not.
final class Hosts {
  Hosts(this._lookup);

  /// The lookup of the system. Another one only in tests.
  static Future<List<InternetAddress>> Function(String host) resolve =
      InternetAddress.lookup;

  /// With good addresses, a request does not wait longer for new ones.
  static const Duration _again = Duration(seconds: 2);

  final Future<List<InternetAddress>> Function() _lookup;
  Future<List<InternetAddress>>? _now;
  List<InternetAddress>? _good;

  /// Fails only when no lookup worked yet.
  Future<List<InternetAddress>> get() => _now ??= _ask();

  /// The host can have another address by now.
  void stale() => _now = null;

  Future<List<InternetAddress>> _ask() async {
    List<InternetAddress>? good = _good;
    try {
      Future<List<InternetAddress>> next = _lookup();
      return _good = await (good == null ? next : next.timeout(_again));
    } on Object {
      if (good == null) rethrow;
      return good;
    }
  }
}
