import 'package:dox_cache/dox_cache.dart';
import 'package:test/test.dart';

void main() {
  List<String> seen = <String>[];

  void onCache(CacheEvent e) =>
      seen.add('${e.action.name} ${e.key} ${e.value} ${e.ttl}');

  setUp(seen.clear);
  tearDown(() => CacheStore.removeListener(onCache));

  test('listen sees get, put and forget', () async {
    CacheStore store = CacheStore(MemoryDriver());
    CacheStore.listen(onCache);
    await store.put('a', 1, const Duration(seconds: 5));
    expect(await store.get('a'), 1);
    expect(await store.get('b', 'x'), 'x');
    expect(await store.forget('a'), isTrue);
    expect(seen, <String>[
      'set a 1 0:00:05.000000',
      'hit a 1 null',
      'missed b null null',
      'forget a null null',
    ]);
  });

  test('the other calls, and a put with no ttl left', () async {
    CacheStore store = CacheStore(MemoryDriver());
    CacheStore.listen(onCache);
    await store.put('gone', 1, Duration.zero);
    expect(await store.add('a', 1), isTrue);
    await store.many(<String>['a', 'b']);
    await store.increment('n', 2);
    await store.decrement('n');
    expect(await store.remember<int>('r', null, () => 5), 5);
    expect(await store.remember<int>('r', null, () => 6), 5);
    expect(await store.pull('a'), 1);
    await store.flush();
    expect(seen, <String>[
      'forget gone null null',
      'set a 1 null',
      'hit a 1 null',
      'missed b null null',
      'set n 2 null',
      'set n 1 null',
      'missed r null null',
      'set r 5 null',
      'hit r 5 null',
      'hit a 1 null',
      'forget a null null',
      'flush * null null',
    ]);
  });

  test('a flush of a tagged view is told, with its tags', () async {
    CacheStore store = CacheStore(MemoryDriver());
    CacheStore.listen(onCache);
    await store.tags(<String>['a', 'b']).flush();
    expect(seen, <String>['flush tags:a,b null null']);
  });

  test('many callers of remember: one set', () async {
    CacheStore store = CacheStore(MemoryDriver());
    CacheStore.listen(onCache);
    List<int> got = await Future.wait(<Future<int>>[
      for (int i = 0; i < 5; i++)
        store.remember<int>('r', null, () async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return 7;
        }),
    ]);
    expect(got, everyElement(7));
    expect(seen.where((String s) => s.startsWith('set')), <String>[
      'set r 7 null',
    ]);
  });

  test('a throwing listener does not fail the call', () async {
    void bad(CacheEvent e) => throw StateError('x');
    CacheStore.listen(bad);
    addTearDown(() => CacheStore.removeListener(bad));
    CacheStore store = CacheStore(MemoryDriver());
    await store.put('a', 1);
    expect(await store.get('a'), 1);
  });

  test('no listener: nothing is told', () async {
    CacheStore store = CacheStore(MemoryDriver());
    await store.put('a', 1);
    expect(await store.get('a'), 1);
    expect(seen, isEmpty);
  });
}
