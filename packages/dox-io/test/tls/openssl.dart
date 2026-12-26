import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// Starts `openssl s_server`, which sends each line back in reverse: its port.
/// [version]: `-tls1_2` or `-tls1_3`.
Future<int> startOpenssl(String version) async {
  // port 0: OpenSSL takes a free one, and says which
  Process process = await Process.start('openssl', <String>[
    ...<String>['s_server', '-accept', '127.0.0.1:0', version, '-rev'],
    ...<String>['-cert', 'test/tls/server.pem', '-key', 'test/tls/server.key'],
    ...<String>['-cert_chain', 'test/tls/server.pem'],
  ]);
  addTearDown(process.kill);
  unawaited(process.stderr.drain<void>());
  Completer<int> port = Completer<int>();
  process.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .listen((String line) {
        RegExpMatch? found = RegExp(r'^ACCEPT .*:(\d+)$').firstMatch(line);
        if (found != null && !port.isCompleted) {
          port.complete(int.parse(found[1]!));
        }
      });
  return port.future.timeout(const Duration(seconds: 20));
}
