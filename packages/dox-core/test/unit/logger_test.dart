import 'dart:convert';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/utils/log_buffer.dart';
import 'package:test/test.dart';

/// what the buffer wrote, one entry per write
List<String> writes = <String>[];

/// every line that was written so far
List<String> get lines => writes
    .expand((String w) => w.split('\n'))
    .where((String l) => l.isNotEmpty)
    .toList();

void config({bool pretty = false, String level = 'info', String name = 'api'}) {
  Dox().config = AppConfig(
    appKey: 'x',
    logger: LoggerConfig(
      enabled: true,
      prettyPrint: pretty,
      level: level,
      name: name,
    ),
  );
}

void main() {
  setUp(() {
    writes = <String>[];
    LogBuffer.writer = writes.add;
  });

  tearDown(() {
    LogBuffer.flush();
  });

  group('Logger |', () {
    test('level hides lower lines', () {
      config(pretty: true, level: 'warn');
      Logger.info('info line');
      Logger.success('success line');
      Logger.warn('warn line');
      Logger.danger('danger line');
      expect(lines.length, 2);
      expect(lines[0], contains('warn line'));
      expect(lines[1], contains('danger line'));
    });

    test('disabled logger writes nothing', () {
      Dox().config = AppConfig(appKey: 'x');
      Logger.danger('no');
      LogBuffer.flush();
      expect(writes, isEmpty);
    });

    test('shouldLog', () {
      expect(Logger.shouldLog('info', 'info'), isTrue);
      expect(Logger.shouldLog('success', 'info'), isTrue);
      expect(Logger.shouldLog('info', 'debug'), isTrue);
      expect(Logger.shouldLog('info', 'ERROR'), isFalse);
      expect(Logger.shouldLog('danger', 'error'), isTrue);
      expect(Logger.shouldLog('warn', 'warning'), isTrue);
      // unknown setting: print everything
      expect(Logger.shouldLog('info', 'loud'), isTrue);
    });

    test('json line has the standard attributes', () {
      config();
      Logger.info('hello');
      LogBuffer.flush();
      Map<String, dynamic> line = jsonDecode(lines.single);
      expect(line['status'], 'info');
      expect(line['message'], 'hello');
      expect(line['logger'], <String, dynamic>{'name': 'api'});
      expect(DateTime.tryParse(line['timestamp']), isNotNull);
      expect(line.containsKey('payload'), isFalse);
      expect(line.containsKey('level'), isFalse);
    });

    test('a Map in data goes to the top level', () {
      config();
      Logger.info('hi', <String, dynamic>{
        'http': <String, dynamic>{'method': 'GET'},
        'user': 1,
      });
      LogBuffer.flush();
      Map<String, dynamic> line = jsonDecode(lines.single);
      expect(line['http'], <String, dynamic>{'method': 'GET'});
      expect(line['user'], 1);
      expect(line.containsKey('payload'), isFalse);
    });

    test('other data goes under payload', () {
      config();
      Logger.info('hi', 'text');
      Logger.info('hi', <int>[1, 2]);
      LogBuffer.flush();
      expect(jsonDecode(lines[0])['payload'], 'text');
      expect(jsonDecode(lines[1])['payload'], <int>[1, 2]);
    });

    test('empty name leaves out logger', () {
      config(name: '');
      Logger.info('hi');
      LogBuffer.flush();
      expect(jsonDecode(lines.single).containsKey('logger'), isFalse);
    });

    test('pretty mode gives colored text, not json', () {
      config(pretty: true);
      Logger.info('hello', <String, dynamic>{'a': 1});
      LogBuffer.flush();
      expect(
        lines.single,
        '\x1B[2m[app]\x1B[0m \x1B[36mhello => {"a":1}\x1B[0m',
      );
    });

    test('pretty mode starts with the tag', () {
      config(pretty: true);
      Logger.warn('careful', null, 'server');
      Logger.info('plain');
      LogBuffer.flush();
      expect(lines[0], '\x1B[2m[server]\x1B[0m \x1B[33mcareful\x1B[0m');
      expect(lines[1], '\x1B[2m[app]\x1B[0m \x1B[36mplain\x1B[0m');
    });

    test('json mode puts the tag in source', () {
      config();
      Logger.info('a', null, 'queue');
      Logger.info('b');
      LogBuffer.flush();
      expect(jsonDecode(lines[0])['source'], 'queue');
      expect(jsonDecode(lines[1])['source'], 'app');
    });

    test('a source key in the data wins over the tag', () {
      config();
      Logger.info('a', <String, dynamic>{'source': 'mine'}, 'queue');
      LogBuffer.flush();
      expect(jsonDecode(lines.single)['source'], 'mine');
    });

    test('an empty tag acts like no tag', () {
      config(pretty: true);
      Logger.info('a', null, '');
      LogBuffer.flush();
      expect(lines.single, startsWith('\x1B[2m[app]\x1B[0m '));
    });

    test('info waits in the buffer until flush', () {
      config();
      Logger.info('a');
      expect(writes, isEmpty);
      LogBuffer.flush();
      expect(writes.length, 1);
    });

    test('warning and error are written right away too', () {
      config();
      Logger.log('warning', 'w');
      expect(writes.length, 1);
      Logger.log('error', 'e');
      expect(writes.length, 2);
    });

    test('debug shows with level debug, and is hidden with info', () {
      config(level: 'debug');
      Logger.log('debug', 'd');
      LogBuffer.flush();
      expect(jsonDecode(lines.single)['status'], 'debug');
      writes.clear();
      config();
      Logger.log('debug', 'd');
      LogBuffer.flush();
      expect(writes, isEmpty);
    });

    test('pretty colors: no null color for any level', () {
      config(pretty: true, level: 'debug');
      for (String level in <String>['debug', 'warning', 'error', 'other']) {
        Logger.log(level, level);
      }
      LogBuffer.flush();
      expect(lines.join(), isNot(contains('nullm')));
      expect(lines[1], startsWith('\x1B[2m[app]\x1B[0m \x1B[33m'));
      expect(lines[2], startsWith('\x1B[2m[app]\x1B[0m \x1B[31m'));
    });

    test('data keys do not replace the standard fields', () {
      config();
      Logger.info('real', <String, dynamic>{
        'message': 'fake',
        'status': 'fake',
        'timestamp': 'fake',
        'logger': 'fake',
        'extra': 1,
      });
      LogBuffer.flush();
      Map<String, dynamic> line = jsonDecode(lines.single);
      expect(line['message'], 'real');
      expect(line['status'], 'info');
      expect(line['timestamp'], isNot('fake'));
      expect(line['logger'], <String, dynamic>{'name': 'api'});
      expect(line['extra'], 1);
    });

    test('data that can not become JSON does not throw', () {
      config();
      Logger.info('hi', _NoJson());
      LogBuffer.flush();
      Map<String, dynamic> line = jsonDecode(lines.single);
      expect(line['message'], 'hi');
      expect(line['payload'], 'no json');
      writes.clear();
      config(pretty: true);
      Logger.info('hi', _NoJson());
      LogBuffer.flush();
      expect(lines.single, contains('no json'));
    });

    test('an upper case level ranks like the lower case one', () {
      config(level: 'warn');
      Logger.log('INFO', 'hidden');
      LogBuffer.flush();
      expect(writes, isEmpty);
      config();
      Logger.log('INFO', 'shown');
      expect(writes, isEmpty, reason: 'info waits in the buffer');
      LogBuffer.flush();
      expect(jsonDecode(lines.single)['status'], 'info');
      expect(Logger.shouldLog('INFO', 'WARN'), isFalse);
    });

    test('a logger key in data is ignored, also with an empty name', () {
      config(name: '');
      Logger.info('hi', <String, dynamic>{'logger': 'fake'});
      LogBuffer.flush();
      expect(jsonDecode(lines.single).containsKey('logger'), isFalse);
    });

    test('danger and warn are written right away, in order', () {
      config();
      Logger.info('one');
      Logger.success('two');
      expect(writes, isEmpty);
      Logger.danger('three');
      expect(writes.length, 1);
      expect(lines.map((String l) => jsonDecode(l)['message']), <String>[
        'one',
        'two',
        'three',
      ]);
      Logger.warn('four');
      expect(writes.length, 2);
      expect(jsonDecode(writes[1])['message'], 'four');
    });
  });

  group('Logger.addContext |', () {
    Map<String, Object?>? fields;
    Map<String, Object?>? provider() => fields;
    Map<String, Object?>? broken() => throw StateError('x');

    setUp(() {
      fields = null;
      Logger.addContext(provider);
      Logger.addContext(broken);
    });

    tearDown(() {
      expect(Logger.removeContext(provider), isTrue);
      expect(Logger.removeContext(broken), isTrue);
    });

    test('fields go at the top level of the JSON line', () {
      config();
      fields = <String, Object?>{'trace_id': 'a' * 32, 'span_id': 'b' * 16};
      Logger.info('hi', <String, dynamic>{'trace_id': 'mine', 'x': 1});
      LogBuffer.flush();
      Map<String, dynamic> line = jsonDecode(lines.single);
      expect(line['trace_id'], 'a' * 32);
      expect(line['span_id'], 'b' * 16);
      expect(line['x'], 1);
      expect(line['message'], 'hi');
    });

    test('null adds nothing, and the line stays the same', () {
      config();
      Logger.info('hi');
      LogBuffer.flush();
      expect(
        (jsonDecode(lines.single) as Map<String, dynamic>).keys,
        unorderedEquals(<String>[
          'timestamp',
          'status',
          'message',
          'logger',
          'source',
        ]),
      );
    });

    test('a standard field is not replaced', () {
      config();
      fields = <String, Object?>{'message': 'fake', 'status': 'fake'};
      Logger.info('hi');
      LogBuffer.flush();
      Map<String, dynamic> line = jsonDecode(lines.single);
      expect(line['message'], 'hi');
      expect(line['status'], 'info');
    });

    test('a provider that removes itself does not break the log', () {
      config();
      Map<String, Object?>? once() {
        Logger.removeContext(once);
        return <String, Object?>{'once': 1};
      }

      Logger.addContext(once);
      Logger.info('a');
      Logger.info('b');
      LogBuffer.flush();
      expect(jsonDecode(lines[0])['once'], 1);
      expect(
        (jsonDecode(lines[1]) as Map<String, dynamic>).containsKey('once'),
        isFalse,
      );
    });

    test('two providers merge their fields', () {
      config();
      fields = <String, Object?>{'a': 1};
      Map<String, Object?>? second() => <String, Object?>{'b': 2};
      Logger.addContext(second);
      Logger.info('hi');
      Logger.removeContext(second);
      LogBuffer.flush();
      Map<String, dynamic> line = jsonDecode(lines.single);
      expect(line['a'], 1);
      expect(line['b'], 2);
      expect(fields, <String, Object?>{'a': 1});
    });

    test('pretty output shows a short trace id', () {
      config(pretty: true);
      fields = <String, Object?>{'trace_id': '0123456789abcdef' * 2};
      Logger.info('hi');
      LogBuffer.flush();
      expect(lines.single, contains('[app 01234567]'));
    });
  });
}

class _NoJson {
  @override
  String toString() => 'no json';
}
