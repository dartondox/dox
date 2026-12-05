import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:covfuzz/covfuzz.dart';

/// A fuzz target that needs the event loop (a live server on a loopback
/// socket). covfuzz can only call synchronous code, so this class has its
/// own loop. It has no coverage feedback: an input that passes is kept and
/// changed again. Copied from packages/dox-core/fuzz (the packages do not
/// depend on each other), with words to insert and inputs to splice.
///
/// A run fails on the first input where [check] throws, or does not end
/// in 5 seconds. The log shows the input (hex and text), a smaller input
/// that fails the same way, and the random seed.
abstract class AsyncFuzzTarget {
  const AsyncFuzzTarget();

  /// the name of the target, used for the folder of failed inputs
  String get name;

  /// valid inputs. The changes start from these.
  List<Uint8List> get seeds;

  /// byte strings that a change can insert: the words of the protocol
  List<String> get words => const <String>[];

  /// Starts what [check] needs (a server). Runs once.
  Future<void> setUp() async {}

  /// After a failed input: a clean state for the next one (a hang can
  /// leave a connection open, and every later input would wait for it).
  Future<void> recover() async {}

  /// Give [input] to the parser. [random] cuts the input into chunks.
  Future<void> check(Uint8List input, Random random);

  /// [input] in 1 to 4 chunks, cut at random places
  List<Uint8List> chunks(Uint8List input, Random random) {
    List<int> cuts = <int>[
      for (int i = random.nextInt(4); i > 0; i--)
        random.nextInt(input.length + 1),
    ]..sort();
    List<Uint8List> out = <Uint8List>[];
    int from = 0;
    for (int cut in <int>[...cuts, input.length]) {
      out.add(Uint8List.sublistView(input, from, cut));
      from = cut;
    }
    return out;
  }

  /// One change of an input of [pool]: random bytes (covfuzz), a word, a
  /// copied slice or a splice with another input.
  Uint8List mutate(List<Uint8List> pool, Random random) {
    Uint8List seed = pool[random.nextInt(pool.length)];
    int kind = random.nextInt(10);
    if (kind < 4 || seed.isEmpty) return mutateBytes(seed, random);
    BytesBuilder out = BytesBuilder(copy: false);
    int at = random.nextInt(seed.length + 1);
    if (kind < 7 && words.isNotEmpty) {
      out
        ..add(Uint8List.sublistView(seed, 0, at))
        ..add(latin1.encode(words[random.nextInt(words.length)]))
        ..add(Uint8List.sublistView(seed, at));
    } else if (kind < 9) {
      // a slice again, for repeats (pipelines, floods)
      int from = random.nextInt(seed.length);
      int to = from + random.nextInt(seed.length - from) + 1;
      out
        ..add(Uint8List.sublistView(seed, 0, at))
        ..add(Uint8List.sublistView(seed, from, to))
        ..add(Uint8List.sublistView(seed, at));
    } else {
      Uint8List other = pool[random.nextInt(pool.length)];
      out
        ..add(Uint8List.sublistView(seed, 0, at))
        ..add(Uint8List.sublistView(other, random.nextInt(other.length + 1)));
    }
    Uint8List result = out.takeBytes();
    return result.length > 64 * 1024 ? seed : result;
  }

  /// The first argument is the random seed (default: the time), the second
  /// is the seconds to run (default 60).
  Future<void> run(List<String> args) async {
    int seed = args.isNotEmpty
        ? int.parse(args[0])
        : DateTime.now().millisecondsSinceEpoch ~/ 1000;
    int seconds = args.length > 1 ? int.parse(args[1]) : 60;
    stdout.writeln('$name: seed $seed');
    Random random = Random(seed);
    await setUp();

    /// the seeds are valid inputs: an error here is a broken target
    for (Uint8List input in seeds) {
      Object? error = await _try(input, random);
      if (error != null) {
        stdout.writeln('a seed fails: the target is broken');
        await _fail(input, seed, error);
      }
    }

    List<Uint8List> pool = <Uint8List>[...seeds];
    Stopwatch watch = Stopwatch()..start();
    int runs = 0;
    while (watch.elapsed.inSeconds < seconds) {
      Uint8List input = mutate(pool, random);
      runs++;
      Object? error = await _try(input, random);
      if (error != null) {
        await _fail(input, seed, error);
        continue;
      }
      if (pool.length < 512) {
        pool.add(input);
      } else {
        pool[seeds.length + random.nextInt(pool.length - seeds.length)] = input;
      }
    }
    int ms = watch.elapsedMilliseconds;
    stdout.writeln(
      'runs=$runs elapsed=${ms}ms (${(runs * 1000 / ms).round()}/s)',
    );
    if (_kinds.isNotEmpty) {
      stdout.writeln('FAILED: ${_kinds.length} kinds of failure');
      exit(1);
    }
    stdout.writeln('CLEAN: no failure.');
    exit(0);
  }

  /// FUZZ_KEEP_GOING=1: log each new kind of failure and go on, to list
  /// more than one bug in a run. CI stops at the first.
  static final bool _keepGoing = Platform.environment['FUZZ_KEEP_GOING'] == '1';

  /// the kinds of failure logged so far (with [_keepGoing])
  static final Set<String> _kinds = <String>{};

  /// The error of one run of [input] (with its stack), null when it passes.
  Future<Object?> _try(Uint8List input, Random random) async {
    Object? failure;
    try {
      await _guarded(input, random).timeout(const Duration(seconds: 5));
    } on TimeoutException catch (error, stackTrace) {
      failure = _Failure('hang: no end in 5 s ($error)', stackTrace);
    } on Object catch (error, stackTrace) {
      failure = _Failure(error, stackTrace);
    }
    if (failure != null) await recover();
    return failure;
  }

  /// [check], where an error that no code catches (thrown in a stream
  /// callback) also fails the input. Without the zone such an error stops
  /// the process, and the input is not known.
  Future<void> _guarded(Uint8List input, Random random) {
    Completer<void> done = Completer<void>();
    runZonedGuarded(
      () {
        check(input, random).then(
          (_) {
            if (!done.isCompleted) done.complete();
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!done.isCompleted) done.completeError(error, stackTrace);
          },
        );
      },
      (Object error, StackTrace stackTrace) {
        if (!done.isCompleted) {
          done.completeError(_Uncaught(error), stackTrace);
        }
      },
    );
    return done.future;
  }

  /// A smaller input that fails with an error of the same kind: cuts out
  /// halves, quarters ... while it still fails (at most 200 runs, 60 s).
  Future<Uint8List> _minimize(Uint8List input, Object error) async {
    String kind = _kind(error);
    Random random = Random(1);
    int tries = 0;
    Uint8List best = input;
    Stopwatch watch = Stopwatch()..start();
    for (
      int size = best.length ~/ 2;
      size >= 1 && _more(tries, watch);
      size ~/= 2
    ) {
      for (int at = 0; at + size <= best.length && _more(tries, watch);) {
        Uint8List shorter = Uint8List(best.length - size)
          ..setRange(0, at, best)
          ..setRange(at, best.length - size, best, at + size);
        tries++;
        Object? again = await _try(shorter, random);
        if (again != null && _kind(again) == kind) {
          best = shorter;
        } else {
          at += size;
        }
      }
    }
    return best;
  }

  static bool _more(int tries, Stopwatch watch) =>
      tries < 200 && watch.elapsed.inSeconds < 60;

  /// The kind of an error: the first 6 plain words of its first line.
  /// Values from the input (hosts, paths, numbers) are not plain words,
  /// so one bug with many inputs is one kind.
  static String _kind(Object error) =>
      RegExp(r'(?<=^| )[A-Za-z]+(?= |$)')
          .allMatches('$error'.split('\n').first)
          .take(6)
          .map(_text)
          .join(' ');

  static String _text(Match m) => m[0]!;

  /// Logs the failure of [input]. Stops the process, unless [_keepGoing].
  Future<void> _fail(Uint8List input, int seed, Object error) async {
    if (_keepGoing && !_kinds.add(_kind(error))) return;
    Directory folder = Directory('fuzz/artifacts/$name')
      ..createSync(recursive: true);
    File file = File('${folder.path}/crash-${input.hashCode.toUnsigned(32)}')
      ..writeAsBytesSync(input);
    stdout.writeln('FAILED (seed $seed): $error');
    stdout.writeln('input (${input.length} bytes) in ${file.path}');
    stdout.writeln('input as text: ${printable(input)}');
    stdout.writeln('input as hex: ${hex(input)}');
    Uint8List small = await _minimize(input, error);
    File('${folder.path}/min-${input.hashCode.toUnsigned(32)}')
        .writeAsBytesSync(small);
    stdout.writeln(
      'smaller input (${small.length} bytes): ${printable(small)}',
    );
    stdout.writeln('smaller input as hex: ${hex(small)}');
    if (!_keepGoing) exit(1);
  }

  /// [bytes] as text, with bytes that are not printable ASCII escaped
  static String printable(List<int> bytes) {
    StringBuffer out = StringBuffer();
    for (int b in bytes) {
      if (b == 13) {
        out.write(r'\r');
      } else if (b == 10) {
        out.write(r'\n');
      } else if (b == 0x5c) {
        out.write(r'\\');
      } else if (b >= 32 && b < 127) {
        out.writeCharCode(b);
      } else {
        out.write('\\x${b.toRadixString(16).padLeft(2, '0')}');
      }
    }
    return out.toString();
  }

  static String hex(List<int> bytes) {
    StringBuffer out = StringBuffer();
    for (int b in bytes) {
      out.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return out.toString();
  }
}

/// an error with the stack where it was thrown, for the log
class _Failure {
  _Failure(this.error, this.stackTrace);

  final Object error;
  final StackTrace stackTrace;

  @override
  String toString() =>
      '${error is String ? '' : '${error.runtimeType}: '}'
      '$error\n$stackTrace';
}

/// an error that no code caught
class _Uncaught {
  _Uncaught(this.error);

  final Object error;

  @override
  String toString() => 'not caught: ${error.runtimeType}: $error';
}
