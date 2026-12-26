/// The addresses of the server of one pool.
library;

import 'dart:io' show InternetAddress;

/// Asks for the addresses of a host one time, and again only after a connect
/// that failed. While that lookup fails too, the last good ones stay: the
/// server can be there when the DNS is not.
final class Hosts {
  Hosts(this._lookup);

  final Future<List<InternetAddress>> Function() _lookup;
  Future<List<InternetAddress>>? _now;
  List<InternetAddress>? _good;

  /// Fails only when no lookup worked yet.
  Future<List<InternetAddress>> get() => _now ??= _ask();

  /// The host can have another address by now.
  void stale() => _now = null;

  Future<List<InternetAddress>> _ask() async {
    try {
      return _good = await _lookup();
    } on Object {
      List<InternetAddress>? good = _good;
      if (good == null) rethrow;
      return good;
    }
  }
}
