import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate_groups.dart';
import 'package:dox_core/middleware/rate_limit_counter.dart';
import 'package:dox_core/session/session_memory_store.dart';

/// An app that runs with `CoreFlags.isolateGroups` for the test of the
/// isolate groups. The settings are in the environment (GROUPS_PORT,
/// GROUPS_ISOLATES, GROUPS_KEY, GROUPS_EXTRA), because the isolates do not get the arguments.
///
/// The primary isolate prints what it sees from the other isolates:
/// `ready`, `size`, `pongs`, `boot` and `session` lines.
void main() async {
  // GROUPS_BROKEN: an app where `main()` of an isolate group does not
  // reach `startServer()`: `1` ends, `hang` waits for ever
  String broken = Platform.environment['GROUPS_BROKEN'] ?? '';
  DoxIsolateGroups.startTimeout = Duration(seconds: broken == 'hang' ? 3 : 60);
  if (broken.isNotEmpty &&
      (Isolate.current.debugName ?? '').startsWith('dox-group-')) {
    if (broken == 'hang') await Completer<void>().future;
    return;
  }
  Dox().initialize(
    AppConfig(
      // each isolate builds the config, so the key must be the same in all
      appKey: Platform.environment['GROUPS_KEY']!,
      serverPort: int.parse(Platform.environment['GROUPS_PORT']!),
      additionalPorts: <int>[
        if (Platform.environment['GROUPS_EXTRA'] case String extra)
          int.parse(extra),
      ],
      host: '127.0.0.1',
      totalIsolate: int.parse(Platform.environment['GROUPS_ISOLATES']!),
      // GROUPS_OFF: the isolates share one group
      flags: CoreFlags(
        isolateGroups: Platform.environment['GROUPS_OFF'] != '1',
      ),
      routers: <Router>[GroupsRouter()],
      providers: <DoxProvider>[GroupsProvider()],
      session: const SessionConfig(driver: 'cache', store: 'memory'),
      cache: const CacheConfig(
        defaultStore: 'memory',
        stores: <String, Map<String, dynamic>>{
          'memory': <String, dynamic>{'driver': 'memory'},
        },
      ),
    ),
  );
  // isolateId is right before startServer
  stdout.writeln('start ${Dox().isolateId} ${Dox().isPrimary}');
  // the primary listens on the bus before the start: a fallback to one
  // group must keep this
  GroupsProbe? probe = Dox().isPrimary ? (GroupsProbe()..listen()) : null;
  await Dox().startServer();
  if (probe == null) return;
  await probe.run(Dox().isolateCount);
  if (Platform.environment['GROUPS_CRASH'] == '1') {
    await probe.crash(Dox().isolateCount);
  }
}

/// a map of its own class, like a row of the database drivers
class GroupsRow extends MapBase<String, dynamic> {
  GroupsRow(this._values);

  final Map<String, dynamic> _values;

  /// a list of two rows, one in a map of a row
  static List<Map<String, dynamic>> list(int id) => <Map<String, dynamic>>[
    GroupsRow(<String, dynamic>{'id': id}),
    <String, dynamic>{
      'row': GroupsRow(<String, dynamic>{'name': 'é$id'}),
    },
  ];

  @override
  dynamic operator [](Object? key) => _values[key];

  @override
  void operator []=(String key, dynamic value) => _values[key] = value;

  @override
  Iterable<String> get keys => _values.keys;

  @override
  dynamic remove(Object? key) => _values.remove(key);

  @override
  void clear() => _values.clear();
}

class GroupsRouter extends Router {
  @override
  void register() {
    Route.get('/id', (DoxRequest req) => '${Dox().isolateId}');
    Route.get('/name', (DoxRequest req) => Isolate.current.debugName ?? '');
    Route.get('/limited', <dynamic>[
      RateLimit(max: 5, per: const Duration(minutes: 5)),
      (DoxRequest req) => 'ok',
    ]);
    Route.get('/put', <dynamic>[
      const SessionMiddleware(),
      (DoxRequest req) {
        req.session.put('name', 'ann');
        return 'ok';
      },
    ]);
    Route.get('/get', <dynamic>[
      const SessionMiddleware(),
      (DoxRequest req) => '${Dox().isolateId}:${req.session.get('name')}',
    ]);
  }
}

/// every other isolate: uses the counter, the session store and the bus
/// of the primary isolate
class GroupsProvider extends DoxProvider {
  @override
  void setup() {}

  @override
  Future<void> boot() async {
    if (Dox().isPrimary) return;
    int id = Dox().isolateId;
    await RateLimitCounter.instance.increment(
      'boot',
      const Duration(minutes: 5),
    );
    SessionMemoryStore store = SessionMemoryStore.instance;
    await store.put(null, 'boot:$id', <String, dynamic>{
      'id': id,
    }, const Duration(minutes: 5));
    Object? back = await store.get(null, 'boot:$id');
    if (back is! Map || back['id'] != id) throw StateError('bad session');
    IsolateBus.instance.on('die').listen((Object? _) {
      Isolate.current.kill(priority: Isolate.immediate);
    });
    IsolateBus.instance.on('rows').listen((Object? m) {
      // rows from the primary arrived: send rows back
      List<Map<String, dynamic>> list = m as List<Map<String, dynamic>>;
      String got = '${list.first is GroupsRow} $list';
      IsolateBus.instance.publish('rowsBack', <Object>[
        id,
        got,
        GroupsRow.list(id),
      ]);
    });
    IsolateBus.instance.on('ping').listen((Object? _) {
      IsolateBus.instance.publish('pong', <Object>[
        id,
        Isolate.current.debugName ?? '',
      ]);
    });
  }

  @override
  void shutdown() {
    stdout.writeln('cleanup ${Dox().isolateId}');
  }
}

/// what the primary isolate checks after the start
class GroupsProbe {
  final Map<int, String> pongs = <int, String>{};

  /// what each isolate got, and the rows it sent
  final Map<int, String> rows = <int, String>{};

  void listen() {
    IsolateBus.instance.on('rowsBack').listen((Object? m) {
      List<Object?> back = m as List<Object?>;
      List<Map<String, dynamic>> list = back[2] as List<Map<String, dynamic>>;
      rows[back[0] as int] = '${back[1]} $list';
    });
    IsolateBus.instance.on('pong').listen((Object? m) {
      List<Object?> pong = m as List<Object?>;
      pongs[pong[0] as int] = pong[1] as String;
    });
  }

  /// The other isolates end. The primary starts them again, and they
  /// join the bus a second time.
  Future<void> crash(int count) async {
    IsolateBus.instance.publish('die', 1);
    for (int i = 0; i < 100 && IsolateBus.instance.size == count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    stdout.writeln('down ${IsolateBus.instance.size}');
    for (int i = 0; i < 600 && IsolateBus.instance.size < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    stdout.writeln('again ${IsolateBus.instance.size}');
  }

  Future<void> run(int count) async {
    // wait until all the other isolates joined the bus
    for (int i = 0; i < 600 && IsolateBus.instance.size < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    stdout.writeln('size ${IsolateBus.instance.size}');
    for (int i = 0; i < 100 && pongs.length < count - 1; i++) {
      IsolateBus.instance.publish('ping', 1);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    List<int> ids = pongs.keys.toList()..sort();
    stdout.writeln('pongs ${ids.join(',')}');
    stdout.writeln(
      'names ${pongs.values.every((String n) => n.startsWith('dox-group-'))}',
    );
    // the other isolates counted once each, this is one more
    int hits = await RateLimitCounter.instance.increment(
      'boot',
      const Duration(minutes: 5),
    );
    stdout.writeln('boot $hits');
    // a list of no rows, that has the row class as its type
    IsolateBus.instance.publish('none', <GroupsRow>[]);
    for (Object bad in <Object>[
      <Object>[GroupsRow.list(1), ReceivePort()..close()],
      <Object>[
        GroupsRow.list(1),
        <Object>[1].cast<String>(),
      ],
    ]) {
      try {
        IsolateBus.instance.publish('none', bad);
        stdout.writeln('bad sent');
      } on ArgumentError {
        stdout.writeln('bad ArgumentError');
      } catch (e) {
        stdout.writeln('bad ${e.runtimeType}');
      }
    }
    IsolateBus.instance.publish('rows', GroupsRow.list(1));
    for (int i = 0; i < 100 && rows.length < count - 1; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    for (int id = 2; id <= count; id++) {
      stdout.writeln('rows $id: ${rows[id]}');
    }
    List<int> saved = <int>[];
    for (int id = 2; id <= count; id++) {
      Object? value = await Dox().cache.store('memory').get('boot:$id');
      if (value is Map && value['id'] == id) saved.add(id);
    }
    stdout.writeln('session ${saved.join(',')}');
  }
}
