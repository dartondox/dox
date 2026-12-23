import 'dart:async';
import 'dart:collection';

/// Runs at most [limit] tasks at a time. The rest wait and start in the order
/// of the calls.
///
/// For helper isolates: the Dart VM runs only 8 isolates of one group at a
/// time, so a burst of helpers takes all of them and the isolate that serves
/// waits.
class HelperQueue {
  final int limit;

  int _running = 0;
  final Queue<Completer<void>> _waiting = Queue<Completer<void>>();

  HelperQueue(this.limit);

  /// Tasks that run now.
  int get running => _running;

  /// The result or the error of [task], which starts when a place is free.
  Future<T> run<T>(Future<T> Function() task) async {
    if (_running < limit) {
      _running++;
    } else {
      // the task that ends gives its place to this one
      Completer<void> turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    try {
      return await task();
    } finally {
      if (_waiting.isEmpty) {
        _running--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }
}

/// The helpers that list the folders of the file stores of this isolate.
final HelperQueue listHelpers = HelperQueue(2);
