import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/dox_isolate_groups.dart';
import 'package:dox_core/middleware/rate_limit_counter.dart';
import 'package:dox_core/session/session_memory_store.dart';

import '../../utils/backend.dart';

/// GROUPS_BINDER=1: each isolate opens its ports with its own `dart:io`
/// binder, and the primary prints the ports each one bound (`bound`).
final bool ownBinder = Platform.environment['GROUPS_BINDER'] == '1';

/// the ports that the binder of this isolate bound
final List<int> bound = <int>[];

Future<HttpServer> recordingBinder(int port, Object? address) {
  bound.add(port);
  return bindDartIo(port, address);
}

/// An app that runs with `CoreFlags.isolateGroups` for the test of the
/// isolate groups. The settings are in the environment (GROUPS_PORT,
/// GROUPS_ISOLATES, GROUPS_KEY, GROUPS_EXTRA, GROUPS_TLS, GROUPS_CERTS and
/// GROUPS_FILES),
/// because the isolates do not get the arguments.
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
      // a TLS port with its own settings: `cert1.pem` and `key1.pem`
      // of the folder GROUPS_CERTS
      ports: <PortConfig>[
        if (Platform.environment['GROUPS_TLS'] case String secure
            when !ownBinder)
          PortConfig(
            int.parse(secure),
            tls: TlsOptions(
              certificatePath:
                  '${Platform.environment['GROUPS_CERTS']}/cert1.pem',
              keyPath: '${Platform.environment['GROUPS_CERTS']}/key1.pem',
            ),
          ),
      ],
      host: '127.0.0.1',
      totalIsolate: int.parse(Platform.environment['GROUPS_ISOLATES']!),
      flags: const CoreFlags(isolateGroups: true),
      routers: <Router>[GroupsRouter()],
      providers: <DoxProvider>[GroupsProvider()],
      session: const SessionConfig(driver: 'cache', store: 'memory'),
      exceptionHandler: const _PrintErrors(),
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
  await Dox().startServer(
    server: ownBinder ? const CustomServer(recordingBinder) : testServer,
  );
  if (probe == null) return;
  await probe.run(Dox().isolateCount);
  if (Platform.environment['GROUPS_CRASH'] == '1') {
    await probe.crash(Dox().isolateCount);
  }
}

/// 30 events in about 0.3 seconds, with the isolate that makes them
Stream<ServerSentEvent> _count() async* {
  for (int i = 1; i <= 30; i++) {
    yield ServerSentEvent('${Dox().isolateId}:$i');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class GroupsRouter extends Router {
  @override
  void register() {
    Route.get('/id', (DoxRequest req) => '${Dox().isolateId}');
    Route.get(
      '/scheme',
      (DoxRequest req) => '${Dox().isolateId}:${req.scheme()}',
    );
    Route.get('/reload', (DoxRequest req) async {
      await Dox().server.reloadCertificate();
      return 'ok';
    });
    Route.get('/name', (DoxRequest req) => Isolate.current.debugName ?? '');
    // the files of all groups use one file pool of the process
    if (Platform.environment['GROUPS_FILES'] case String files) {
      Route.staticFiles('files', files);
      Route.get('/download', (DoxRequest req) => File('$files/big.bin'));
    }
    Route.get(
      '/stream/{key}',
      (DoxRequest req, String key) async => (await resumableStream(
        req,
        _count,
        key: key,
      )).header('X-Isolate', '${Dox().isolateId}'),
    );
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
    IsolateBus.instance.on('bound?').listen((Object? _) {
      // only once the binder of this isolate opened all its ports
      int ports = Platform.environment['GROUPS_EXTRA'] == null ? 1 : 2;
      if (bound.length == ports) {
        IsolateBus.instance.publish('bound', '$id:${bound.join(',')}');
      }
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

  void listen() {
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
    List<int> saved = <int>[];
    for (int id = 2; id <= count; id++) {
      Object? value = await Dox().cache.store('memory').get('boot:$id');
      if (value is Map && value['id'] == id) saved.add(id);
    }
    stdout.writeln('session ${saved.join(',')}');
    if (ownBinder) await _bound(count);
  }

  /// prints `bound 1:<ports> 2:<ports> ...`: the ports of each isolate
  Future<void> _bound(int count) async {
    Map<int, String> all = <int, String>{1: '1:${bound.join(',')}'};
    StreamSubscription<Object?> answers = IsolateBus.instance
        .on('bound')
        .listen((Object? m) => all[int.parse('$m'.split(':').first)] = '$m');
    for (int i = 0; i < 100 && all.length < count; i++) {
      IsolateBus.instance.publish('bound?', 1);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await answers.cancel();
    List<int> ids = all.keys.toList()..sort();
    stdout.writeln('bound ${<String>[for (int id in ids) all[id]!].join(' ')}');
  }
}

/// an error of a request goes to stderr: the test shows the app output
class _PrintErrors extends ExceptionHandler {
  const _PrintErrors();

  @override
  void report(Object error, StackTrace stackTrace) {
    stderr.writeln('error ${Dox().isolateId}: $error\n$stackTrace');
  }
}
