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
