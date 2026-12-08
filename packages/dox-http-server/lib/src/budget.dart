import 'dart:io';

/// The default of [DoxHttpServer.bind]'s `maxBufferedBytes`: an eighth of
/// the memory the process may use, shared by one server per CPU it may
/// use. Each isolate binds its own server, and Dox runs one isolate per
/// CPU by default. An eighth, not more: a body the server let go stays in
/// the Dart heap until the next GC, and the system's socket buffers hold
/// bytes too, so the memory in use runs to about 3 times the count.
///
/// Linux reads the cgroup memory limit (a container), else the total
/// memory, and the CPUs of the process's affinity. Other systems get
/// 256 MiB per server.
class MemoryBudget {
  MemoryBudget._();

  static int? _cached;

  static const int _fallback = 256 * 1024 * 1024;

  /// at least 16 MiB per server: a tiny box still serves
  static const int _least = 16 * 1024 * 1024;

  static int get perServer => _cached ??= _detect();

  static int _detect() {
    if (!Platform.isLinux) return _fallback;
    int? memory = memoryLimit(
      cgroup2: _read('/sys/fs/cgroup/memory.max'),
      cgroup1: _read('/sys/fs/cgroup/memory/memory.limit_in_bytes'),
      meminfo: _read('/proc/meminfo'),
    );
    if (memory == null) return _fallback;
    int cpus =
        cpusAllowed(_read('/proc/self/status')) ?? Platform.numberOfProcessors;
    if (cpus < 1) cpus = 1;
    int share = memory ~/ 8 ~/ cpus;
    return share < _least ? _least : share;
  }

  static String? _read(String path) {
    try {
      return File(path).readAsStringSync();
    } catch (_) {
      return null;
    }
  }

  /// The memory limit in bytes: the cgroup limit when there is one (v2,
  /// then v1), else MemTotal. Null when none is known. A cgroup "no
  /// limit" (v2 `max`, v1 a huge number) falls back to MemTotal.
  static int? memoryLimit({String? cgroup2, String? cgroup1, String? meminfo}) {
    int? total;
    if (meminfo != null) {
      RegExpMatch? m = RegExp(r'MemTotal:\s+(\d+)\s*kB').firstMatch(meminfo);
      if (m != null) total = int.parse(m.group(1)!) * 1024;
    }
    for (String? text in <String?>[cgroup2, cgroup1]) {
      int? limit = int.tryParse(text?.trim() ?? '');
      if (limit != null && limit > 0 && (total == null || limit < total)) {
        return limit;
      }
    }
    return total;
  }

  /// The count of CPUs in `Cpus_allowed_list` of /proc/self/status (eg.
  /// `0-3,8`), null when it is not there.
  static int? cpusAllowed(String? status) {
    if (status == null) return null;
    RegExpMatch? m = RegExp(
      r'^Cpus_allowed_list:\s*(\S+)',
      multiLine: true,
    ).firstMatch(status);
    if (m == null) return null;
    int count = 0;
    for (String part in m.group(1)!.split(',')) {
      List<String> ends = part.split('-');
      int? from = int.tryParse(ends.first);
      int? to = int.tryParse(ends.last);
      if (from == null || to == null || to < from) return null;
      count += to - from + 1;
    }
    return count;
  }
}
