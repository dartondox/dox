import 'dart:convert';

import 'package:dox_cache/dox_cache.dart';
import 'package:test/test.dart';

import 'driver_harness.dart';

const Duration ttl = Duration(milliseconds: 300);
const Duration pastTtl = Duration(milliseconds: 450);

/// The same tests for every driver.
void runCacheContract(DriverHarness harness, {Object? skip}) {
  group('${harness.name} contract', () {
    late CacheStore cache;

    setUp(() async {
      cache = CacheStore(await harness.create());
    });

    tearDown(() async {
      await harness.close();
    });

    test('put and get a string', () async {
      await cache.put('name', 'dox');
      expect(await cache.get('name'), 'dox');
    });

    test('keeps JSON types', () async {
      Map<String, dynamic> value = <String, dynamic>{
        'list': <dynamic>[1, 'a', true, null],
        'num': 1.5,
        'int': 3,
        'bool': false,
        'text': 'line\r\nbreak "quoted"',
      };
      await cache.put('json', value);
      expect(await cache.get('json'), value);
      await cache.put('list', <int>[1, 2]);
      expect(await cache.get('list'), <int>[1, 2]);
    });

    test('a stored map is a copy', () async {
      Map<String, dynamic> value = <String, dynamic>{'a': 1};
      await cache.put('copy', value);
      value['a'] = 2;
      expect(await cache.get('copy'), <String, dynamic>{'a': 1});
    });

    test('non JSON value throws', () async {
      await expectLater(cache.put('bad', DateTime(2026)), throwsA(anything));
    });

    test('getRaw gives the stored JSON text', () async {
      Map<String, dynamic> value = <String, dynamic>{
        'id': 1,
        'tags': <dynamic>['a', null],
        'text': 'say "hi"',
      };
      await cache.put('raw', value);
      String? raw = await cache.getRaw('raw');
      expect(jsonDecode(raw!), value);
      await cache.put('raw_text', 'bar');
      expect(await cache.getRaw('raw_text'), '"bar"');
      expect(await cache.getRaw('missing'), isNull);
      await cache.put('raw_null', null);
      expect(await cache.getRaw('raw_null'), isNull);
    });

    test('values are the same as with dart:convert', () async {
      // dart:convert is the reference: the drivers use dox_convert
      for (String unit in <String>['a', 'é', '高', '🎉', '\uD800', '"\n']) {
        for (int n in <int>[1, 63, 64, 65, 5000]) {
          Map<String, dynamic> value = <String, dynamic>{
            unit: unit * n,
            'list': <dynamic>[0, -1, 1.5, 1e21, null, <dynamic>[], unit * n],
            'map': <String, dynamic>{'a': <String, dynamic>{}, 'b': true},
          };
          String text = jsonEncode(value);
          await cache.put('same', value);
          expect(await cache.getRaw('same'), text, reason: '$unit $n');
          expect(await cache.get('same'), jsonDecode(text));
        }
      }
    });

    test('getRaw works with tags', () async {
      await cache.tags(<String>['t']).put('k', <int>[1, 2]);
      expect(await cache.tags(<String>['t']).getRaw('k'), '[1,2]');
      await cache.tags(<String>['t']).flush();
      expect(await cache.tags(<String>['t']).getRaw('k'), isNull);
    });

    test('missing key gives null or default', () async {
      expect(await cache.get('missing'), isNull);
      expect(await cache.get('missing', 'fallback'), 'fallback');
      expect(await cache.has('missing'), isFalse);
    });

    test('has and forget', () async {
      await cache.put('a', 1);
      expect(await cache.has('a'), isTrue);
      expect(await cache.forget('a'), isTrue);
      expect(await cache.forget('a'), isFalse);
      expect(await cache.has('a'), isFalse);
    });

    test('ttl expires', () async {
      await cache.put('short', 'x', ttl);
      expect(await cache.get('short'), 'x');
      await harness.advance(pastTtl);
      expect(await cache.get('short'), isNull);
    });

    test('forever and null ttl do not expire', () async {
      await cache.forever('f', 'x');
      await cache.put('n', 'y');
      await harness.advance(pastTtl);
      expect(await cache.get('f'), 'x');
      expect(await cache.get('n'), 'y');
    });

    test('zero ttl removes the key', () async {
      await cache.put('z', 'x');
      await cache.put('z', 'y', Duration.zero);
      expect(await cache.has('z'), isFalse);
    });

    test('add only stores when missing', () async {
      expect(await cache.add('once', 1, ttl), isTrue);
      expect(await cache.add('once', 2, ttl), isFalse);
      expect(await cache.get('once'), 1);
      await harness.advance(pastTtl);
      expect(await cache.add('once', 3), isTrue);
      expect(await cache.get('once'), 3);
    });

    test('increment and decrement', () async {
      expect(await cache.increment('count'), 1);
      expect(await cache.increment('count', 5), 6);
      expect(await cache.decrement('count', 2), 4);
      expect(await cache.decrement('other'), -1);
      expect(await cache.get('count'), 4);
    });

    test('increment keeps the ttl', () async {
      await cache.put('hits', 1, ttl);
      expect(await cache.increment('hits'), 2);
      await harness.advance(pastTtl);
      expect(await cache.get('hits'), isNull);
    });

    test('increment on text throws', () async {
      await cache.put('word', 'abc');
      await expectLater(cache.increment('word'), throwsA(anything));
    });

    test('many and putMany', () async {
      await cache.putMany(<String, Object?>{'a': 1, 'b': 'two'}, ttl);
      expect(await cache.many(<String>['a', 'b', 'c']), <String, dynamic>{
        'a': 1,
        'b': 'two',
        'c': null,
      });
      await harness.advance(pastTtl);
      expect(await cache.many(<String>['a']), <String, dynamic>{'a': null});
    });

    test('pull gets and removes', () async {
      await cache.put('p', 'v');
      expect(await cache.pull('p'), 'v');
      expect(await cache.has('p'), isFalse);
      expect(await cache.pull('p', 'd'), 'd');
    });

    test('remember runs compute once', () async {
      int calls = 0;
      Future<int> compute() async {
        calls++;
        return 42;
      }

      expect(await cache.remember<int>('r', ttl, compute), 42);
      expect(await cache.remember<int>('r', ttl, compute), 42);
      expect(calls, 1);
      await harness.advance(pastTtl);
      expect(await cache.remember<int>('r', ttl, compute), 42);
      expect(calls, 2);
    });

    test('rememberForever', () async {
      Map<String, dynamic> value = await cache.rememberForever(
        'rf',
        () => <String, dynamic>{'id': 1},
      );
      expect(value, <String, dynamic>{'id': 1});
      await harness.advance(pastTtl);
      expect(await cache.get('rf'), <String, dynamic>{'id': 1});
    });

    test('remember uses decode on a cache hit', () async {
      List<String> load() {
        return <String>['a', 'b'];
      }

      List<String> decode(Object? json) {
        return List<String>.from(json as List<dynamic>);
      }

      expect(
        await cache.remember<List<String>>('names', ttl, load, decode: decode),
        <String>['a', 'b'],
      );
      List<String> hit = await cache.remember<List<String>>(
        'names',
        ttl,
        load,
        decode: decode,
      );
      expect(hit, <String>['a', 'b']);
      Map<String, int> counts = await cache.rememberForever<Map<String, int>>(
        'counts',
        () => <String, int>{'a': 1},
        decode: (Object? json) =>
            Map<String, int>.from(json as Map<String, dynamic>),
      );
      expect(counts, <String, int>{'a': 1});
      counts = await cache.rememberForever<Map<String, int>>(
        'counts',
        () => <String, int>{},
        decode: (Object? json) =>
            Map<String, int>.from(json as Map<String, dynamic>),
      );
      expect(counts, <String, int>{'a': 1});
    });

    test('remember runs compute once for parallel calls', () async {
      int calls = 0;
      Future<int> compute() async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return 7;
      }

      List<int> values = await Future.wait(<Future<int>>[
        for (int i = 0; i < 5; i++) cache.remember<int>('once', ttl, compute),
        for (int i = 0; i < 2; i++)
          cache.tags(<String>['t']).remember<int>('once', ttl, compute),
      ]);
      expect(values, everyElement(7));
      // one for the plain key, one for the tagged key
      expect(calls, 2);
    });

    test('get and pull run a default function only on a miss', () async {
      int calls = 0;
      String fallback() {
        calls++;
        return 'made';
      }

      Future<String> asyncFallback() async {
        return 'later';
      }

      expect(await cache.get('missing', fallback), 'made');
      expect(await cache.get('missing', asyncFallback), 'later');
      expect(await cache.pull('missing', fallback), 'made');
      await cache.put('here', 'yes');
      expect(await cache.get('here', fallback), 'yes');
      expect(calls, 2);
    });

    test('pull is atomic: only one parallel pull gets the value', () async {
      await cache.put('once', 'v');
      List<dynamic> values = await Future.wait(<Future<dynamic>>[
        for (int i = 0; i < 5; i++) cache.pull('once'),
      ]);
      expect(values.where(_isV), hasLength(1));
      expect(await cache.has('once'), isFalse);
    });

    test('pull works with tags', () async {
      await cache.tags(<String>['t']).put('p', 1);
      expect(await cache.tags(<String>['t']).pull('p'), 1);
      expect(await cache.tags(<String>['t']).has('p'), isFalse);
    });

    test('touch sets a new ttl and keeps the value', () async {
      await cache.put('t', 'x', ttl);
      expect(await cache.touch('t', const Duration(seconds: 30)), isTrue);
      await harness.advance(pastTtl);
      expect(await cache.get('t'), 'x');
      expect(await cache.touch('t', null), isTrue);
      expect(await cache.get('t'), 'x');
      expect(await cache.touch('missing', ttl), isFalse);
      expect(await cache.touch('t', Duration.zero), isTrue);
      expect(await cache.has('t'), isFalse);
    });

    test('has is false for a stored null', () async {
      await cache.put('n', null);
      expect(await cache.has('n'), isFalse);
      await cache.tags(<String>['t']).put('k', 0);
      expect(await cache.tags(<String>['t']).has('k'), isTrue);
    });

    test('flush removes everything', () async {
      await cache.put('a', 1);
      await cache.put('b', 2);
      await cache.flush();
      expect(await cache.has('a'), isFalse);
      expect(await cache.has('b'), isFalse);
    });

    test('tags flush only tagged items', () async {
      await cache.put('plain', 1);
      await cache.tags(<String>['users']).put('u1', 'ann');
      await cache.tags(<String>['posts']).put('p1', 'hello');
      expect(await cache.tags(<String>['users']).get('u1'), 'ann');
      expect(await cache.get('u1'), isNull);

      await cache.tags(<String>['users']).flush();
      expect(await cache.tags(<String>['users']).get('u1'), isNull);
      expect(await cache.tags(<String>['posts']).get('p1'), 'hello');
      expect(await cache.get('plain'), 1);
    });

    test('an item with two tags goes when either tag is flushed', () async {
      List<String> both = <String>['users', 'posts'];
      await cache.tags(both).put('k', 1);
      expect(await cache.tags(both).get('k'), 1);
      expect(await cache.tags(<String>['posts', 'users']).get('k'), isNull);
      await cache.tags(<String>['posts']).flush();
      expect(await cache.tags(both).get('k'), isNull);
      await cache.tags(both).put('k', 2);
      await cache.tags(both).flush();
      expect(await cache.tags(both).get('k'), isNull);
    });

    test('a user key can not hit a tag version key', () async {
      await cache.tags(<String>['dart']).put('k', 1);
      await cache.put('tag:dart', <String, dynamic>{'a': 1});
      expect(await cache.get('tag:dart'), <String, dynamic>{'a': 1});
      expect(await cache.tags(<String>['dart']).get('k'), 1);
      await cache.tags(<String>['dart']).flush();
      expect(await cache.tags(<String>['dart']).get('k'), isNull);
      expect(await cache.get('tag:dart'), <String, dynamic>{'a': 1});
    });

    test('user keys that start like internal keys stay apart', () async {
      List<String> keys = <String>[
        'lock:a',
        '#lock:a',
        '##lock:a',
        'tag:a',
        '#tag:a',
        'flexible:created:a',
        '#',
        'a',
      ];
      for (String key in keys) {
        await cache.put(key, key);
      }
      for (String key in keys) {
        expect(await cache.get(key), key);
      }
      expect(await cache.many(keys), <String, dynamic>{
        for (String key in keys) key: key,
      });
    });

    test('a user key can not hit a flexible created key', () async {
      const Duration fresh = Duration(minutes: 1);
      expect(await cache.flexible<int>('x', fresh, null, () => 1), 1);
      await cache.put('flexible:created:x', 'mine');
      expect(await cache.get('flexible:created:x'), 'mine');
      int calls = 0;
      int value = await cache.flexible<int>('x', fresh, null, () {
        calls++;
        return 2;
      });
      expect(value, 1);
      expect(calls, 0);
    });

    test('a tag name like a namespace hash can not hit tagged items', () async {
      TaggedCache tagged = cache.tags(<String>['t']);
      await tagged.put('k', 1);
      String space = await tagged.namespace();
      String hashName = '${space.substring('tag:'.length)}k';
      await cache.tags(<String>[hashName]).flush();
      expect(await tagged.get('k'), 1);
    });

    group('locks', () {
      test('forget of a user key does not free a lock', () async {
        CacheLock lock = cache.lock('report', const Duration(seconds: 5));
        expect(await lock.get(), isTrue);
        expect(await cache.forget('lock:report'), isFalse);
        expect(await cache.lock('report').get(), isFalse);
        await cache.put('lock:report', 'x');
        expect(await cache.get('lock:report'), 'x');
        expect(await cache.lock('report').get(), isFalse);
        expect(await lock.release(), isTrue);
      });

      test('a user lock can not take a flexible lock', () async {
        // fresh is zero, so the next call refreshes in the background
        await cache.flexible<int>('x', Duration.zero, null, () => 1);
        expect(await cache.lock('flexible:x').get(), isTrue);
        int calls = 0;
        await cache.flexible<int>('x', Duration.zero, null, () {
          calls++;
          return 2;
        });
        for (int i = 0; i < 40 && calls == 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(calls, 1);
      });

      test('a user lock can not take a remember lock', () async {
        expect(await cache.lock('remember:once').get(), isTrue);
        // The remember lock is free, so this does not wait for its ttl.
        int value = await cache
            .remember<int>('once', ttl, () => 5, lock: true)
            .timeout(const Duration(seconds: 2));
        expect(value, 5);
      });

      test('a lock can be released many times in a row', () async {
        for (int i = 0; i < 3; i++) {
          CacheLock lock = cache.lock('again', const Duration(seconds: 5));
          expect(await lock.get(), isTrue);
          expect(await lock.release(), isTrue);
        }
      });

      test('only one owner holds the lock', () async {
        CacheLock first = cache.lock('job', const Duration(seconds: 5));
        CacheLock second = cache.lock('job', const Duration(seconds: 5));
        expect(await first.get(), isTrue);
        expect(await second.get(), isFalse);
        expect(await second.release(), isFalse);
        expect(await first.release(), isTrue);
        expect(await second.get(), isTrue);
        await second.release();
      });

      test('same owner token can release', () async {
        CacheLock first = cache.lock('job2', const Duration(seconds: 5));
        expect(await first.get(), isTrue);
        CacheLock again = cache.lock(
          'job2',
          const Duration(seconds: 5),
          first.owner,
        );
        expect(await again.release(), isTrue);
      });

      test('lock expires after ttl', () async {
        CacheLock first = cache.lock('job3', ttl);
        expect(await first.get(), isTrue);
        await harness.advance(pastTtl);
        expect(await cache.lock('job3', ttl).get(), isTrue);
      });

      test('block with a callback runs it and frees the lock', () async {
        CacheLock first = cache.lock('job5', const Duration(seconds: 5));
        int result = await first.block<int>(
          const Duration(seconds: 1),
          () => 7,
        );
        expect(result, 7);
        CacheLock second = cache.lock('job5', const Duration(seconds: 5));
        expect(await second.get(), isTrue);
        await expectLater(
          first.block<int>(const Duration(milliseconds: 60), () => 8),
          throwsA(isA<LockTimeoutException>()),
        );
        await second.release();
      });

      test('forceRelease frees a lock of another owner', () async {
        CacheLock first = cache.lock('job6', const Duration(seconds: 5));
        expect(await first.get(), isTrue);
        expect(await cache.lock('job6').forceRelease(), isTrue);
        CacheLock second = cache.lock('job6', const Duration(seconds: 5));
        expect(await second.get(), isTrue);
        await second.release();
      });

      test('remember with lock runs compute once', () async {
        int calls = 0;
        Future<int> compute() async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 30));
          return 3;
        }

        List<int> values = await Future.wait(<Future<int>>[
          for (int i = 0; i < 3; i++)
            cache.remember<int>('locked', ttl, compute, lock: true),
        ]);
        expect(values, everyElement(3));
        expect(calls, 1);
      });

      test('block waits for release', () async {
        CacheLock first = cache.lock('job4', const Duration(seconds: 5));
        expect(await first.get(), isTrue);
        CacheLock second = cache.lock('job4', const Duration(seconds: 5));
        expect(
          await second.block<bool>(const Duration(milliseconds: 120)),
          isFalse,
        );
        Future<void>.delayed(
          const Duration(milliseconds: 80),
          first.release,
        ).ignore();
        expect(await second.block<bool>(const Duration(seconds: 2)), isTrue);
        await second.release();
      });
    }, skip: skip ?? (harness.supportsLocks ? null : 'driver has no locks'));
  }, skip: skip);
}

bool _isV(dynamic value) {
  return value == 'v';
}
