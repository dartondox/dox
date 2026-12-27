import 'dart:async';
import 'dart:io';

import 'package:dox_cache/dox_cache.dart';
import 'package:dox_cache/src/helper_queue.dart';
import 'package:test/test.dart';

void main() {
  test('50 flush calls at once delete all, with 2 helpers', () async {
    Directory dir = Directory.systemTemp.createTempSync('list-helpers-');
    addTearDown(() => dir.deleteSync(recursive: true));
    FileDriver driver = FileDriver(directory: dir);
    for (int i = 0; i < 20; i++) {
      await driver.put('k$i', i, null);
    }
    List<int> running = <int>[];
    Timer watch = Timer.periodic(
      const Duration(milliseconds: 1),
      (_) => running.add(listHelpers.running),
    );
    await Future.wait(<Future<void>>[
      for (int i = 0; i < 50; i++) driver.flush(),
    ]);
    watch.cancel();
    expect(driver.storeDirectory.listSync(), isEmpty);
    expect(running, contains(2));
    expect(running.every((int n) => n <= 2), isTrue);
    expect(listHelpers.running, 0);
  });

  test('HelperQueue starts in order, and an error frees the place', () async {
    HelperQueue queue = HelperQueue(2);
    List<int> started = <int>[];
    int now = 0, most = 0;
    Future<int> task(int i) => queue.run(() async {
      started.add(i);
      if (++now > most) most = now;
      await Future<void>.delayed(const Duration(milliseconds: 2));
      now--;
      if (i % 3 == 0) throw StateError('task $i');
      return i;
    });
    List<Object> results = await Future.wait(<Future<Object>>[
      for (int i = 0; i < 20; i++)
        task(i).then<Object>((int v) => v, onError: (Object e) => '$e'),
    ]);
    expect(results, <Object>[
      for (int i = 0; i < 20; i++) i % 3 == 0 ? 'Bad state: task $i' : i,
    ]);
    expect(started, List<int>.generate(20, (int i) => i));
    expect(most, 2);
    expect(queue.running, 0);
  });
}
