/// The addresses of the server of one pool.
library;

import 'dart:io' show InternetAddress;

/// Asks for the addresses of a host one time, and again only after a connect
/// that failed or the end of a connection that was open for its whole time.
/// While that lookup fails, the last good ones stay: the server can be there
/// when the DNS is not.
///
/// An address whose connect failed goes behind the others for [keep], the one
/// that failed last at the end. So the next connect starts with an address
/// that can work. Eg. `localhost` gives `::1` before `127.0.0.1`, the server
/// listens only on the second one, and on Windows a refused connect takes
/// about 2 s.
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

  /// How long an address stays behind the others. After it, a server that is
  /// there again gets connections again. Another one only in tests.
  static Duration keep = const Duration(minutes: 5);

  static final Stopwatch _clock = Stopwatch()..start();

  /// The addresses whose connect failed, as text, and when. The last one that
  /// failed is the last one.
  final Map<String, int> _refused = <String, int>{};

  /// more than a host has: it has new addresses again and again
  static const int _most = 32;

  /// Fails only when no lookup worked yet. The addresses that refused are the
  /// last ones.
  Future<List<InternetAddress>> get() async {
    List<InternetAddress> all = await (_now ??= _ask());
    if (_refused.isEmpty || all.length < 2) return all;
    int old = _clock.elapsedMilliseconds - keep.inMilliseconds;
    _refused.removeWhere((String _, int at) => at <= old);
    if (_refused.isEmpty) return all;
    return <InternetAddress>[
      for (InternetAddress a in all)
        if (!_refused.containsKey(a.address)) a,
      for (String text in _refused.keys)
        for (InternetAddress a in all)
          if (a.address == text) a,
    ];
  }

  /// The host can have another address by now.
  void stale() => _now = null;

  /// A connect to [address] failed.
  void refused(InternetAddress address) {
    if (_refused.length >= _most) _refused.clear();
    _refused
      ..remove(address.address)
      ..[address.address] = _clock.elapsedMilliseconds;
  }

  /// No address worked: the order of the lookup is as good as any.
  void allRefused() => _refused.clear();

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
