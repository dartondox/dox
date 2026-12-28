import 'dart:async';
import 'dart:isolate';

import 'package:dox_core/dox_core.dart';

/// Tells the test the port of each isolate, once it listens. With
/// `serverPort: 0` each isolate has a port of its own, so a test can pick the
/// isolate of a request, also on macOS. Give [provider] to
/// `AppConfig.providers`.
class IsolatePorts {
  final ReceivePort _receive = ReceivePort();
  final Map<int, int> _ports = <int, int>{};

  late final DoxProvider provider = _TellPort(_receive.sendPort);

  /// The ports of all [count] isolates. Call it after the start of the server.
  Future<List<int>> all(int count) async {
    _ports[1] = Dox().server.httpServer.port;
    await for (dynamic message in _receive.timeout(
      const Duration(seconds: 20),
    )) {
      (int, int) found = message as (int, int);
      _ports[found.$1] = found.$2;
      if (_ports.length == count) break;
    }
    return _ports.values.toList();
  }
}

class _TellPort extends DoxProvider {
  _TellPort(this._test);

  final SendPort _test;

  @override
  void setup() {}

  @override
  void boot() {
    // the test reads the port of the main isolate itself
    if (Dox().isPrimary) return;
    Timer.periodic(const Duration(milliseconds: 10), (Timer timer) {
      int port;
      try {
        port = Dox().server.httpServer.port;
      } catch (_) {
        // it does not listen yet
        return;
      }
      timer.cancel();
      _test.send((Dox().isolateId, port));
    });
  }
}
