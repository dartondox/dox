import 'dart:async';
import 'dart:isolate';

import 'package:dox_core/isolate/port_calls.dart';

/// Which isolate has which resumable stream.
///
/// The events of a stream stay in the isolate that makes them. The main
/// isolate only knows the owner of each stream. So a client that comes back
/// to another isolate finds its stream, and two requests at the same time
/// never start one stream twice. `DoxIsolate` gives every isolate it starts
/// the [port] of the main isolate, like the port of `RateLimitCounter`.
///
/// An app with one isolate does not use it.
class StreamDirectory {
  StreamDirectory._();

  /// one per isolate
  static final StreamDirectory instance = StreamDirectory._();

  /// stream name => isolate id and port of its owner, only in the main
  /// isolate
  final Map<String, (int, SendPort)> _owners = <String, (int, SendPort)>{};
  ReceivePort? _server;

  /// the main isolate, null in the main isolate itself
  SendPort? _main;
  final PortCalls _calls = PortCalls(const Duration(seconds: 5));

  /// number of streams in the directory, for tests
  int get length => _owners.length;

  /// The port the other isolates send to. Opened on the first call, in the
  /// main isolate.
  SendPort get port {
    ReceivePort server = _server ??= ReceivePort()..listen(_serve);
    return server.sendPort;
  }

  /// use the directory behind [main] (a [port]) from now on
  void connect(SendPort? main) {
    _main = main;
  }

  /// The port of the isolate that has the stream [name], or null. When no
  /// other isolate has it and [own] is set, [isolateId] is the owner now.
  /// Throws when the main isolate does not answer.
  Future<SendPort?> claim(String name, int isolateId, SendPort? own) async {
    SendPort? main = _main;
    if (main == null) return _claim(name, isolateId, own);
    return await _calls.send(main, <Object?>[name, isolateId, own])
        as SendPort?;
  }

  /// isolate [isolateId] has the stream [name] no more
  void release(String name, int isolateId) {
    SendPort? main = _main;
    if (main == null) {
      _release(name, isolateId);
    } else {
      // no answer: the main isolate stops, and the directory with it
      _calls.send(main, <Object?>[name, isolateId]).ignore();
    }
  }

  /// In the main isolate: isolate [isolateId] ended, and its streams too.
  void drop(int isolateId) {
    _owners.removeWhere((String _, (int, SendPort) o) => o.$1 == isolateId);
  }

  /// close the ports and forget all owners
  void close() {
    _server?.close();
    _server = null;
    _calls.close();
    _main = null;
    _owners.clear();
  }

  void _serve(dynamic message) => PortCalls.answer(message, _run);

  Object? _run(List<Object?> m) {
    if (m.length == 3) {
      return _claim(m[0] as String, m[1] as int, m[2] as SendPort?);
    }
    _release(m[0] as String, m[1] as int);
    return null;
  }

  SendPort? _claim(String name, int isolateId, SendPort? own) {
    (int, SendPort)? owner = _owners[name];
    // an isolate that asks does not have the stream itself
    if (owner != null && owner.$1 != isolateId) return owner.$2;
    if (own != null) _owners[name] = (isolateId, own);
    return null;
  }

  void _release(String name, int isolateId) {
    if (_owners[name]?.$1 == isolateId) _owners.remove(name);
  }
}
