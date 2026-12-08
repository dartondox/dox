import 'dart:io';

/// The default of [DoxHttpServer.bind]'s `maxBufferedBytes`: an eighth of
/// the memory the process may use, shared by one isolate per CPU it may
/// use. The servers of one isolate share one count, and Dox runs one isolate per
/// CPU by default. An eighth, not more: a body the server let go stays in
/// the Dart heap until the next GC, and the system's socket buffers hold
/// bytes too, so the memory in use runs to about 3 times the count.
///
/// Linux reads the smallest cgroup memory limit of the process and the
/// cgroups above it (a container, a systemd slice), else the total
/// memory, and the CPUs of the process's affinity or of its CPU quota,
/// the fewer. Other systems get 256 MiB per isolate.
class MemoryBudget {
  MemoryBudget._();

  static int? _cached;

  static const int _fallback = 256 * 1024 * 1024;

  /// at least 16 MiB per isolate: a tiny box still serves
  static const int _least = 16 * 1024 * 1024;

  /// the share of one isolate, when there is one isolate per CPU
  static int get perServer => _cached ??= share(null);

  /// The default for a server with [maxBodySize]: the share of one
  /// isolate of [isolates] (null: one per CPU), but at least 2 bodies of
  /// [maxBodySize] (see [floor]).
  static int forBody(int? isolates, int maxBodySize) {
    _Limits limits = _limits ??= _detect();
    int part = isolates == null ? perServer : share(isolates);
    int n = isolates ?? limits.cpus;
    return floor(part, maxBodySize, limits.memory, n < 1 ? 1 : n);
  }

  /// [part], but at least 2 bodies of [maxBodySize]: a body that the size
  /// limit allows must fit when the server is idle, else an app with a
  /// large `maxBodySize` on a small box gets 503 for each such body. The
  /// floor is never more than half of [memory] shared by [isolates] (an
  /// unknown memory, 0: no cap), so a big `maxBodySize` does not give
  /// every isolate together more than the memory.
  static int floor(int part, int maxBodySize, int memory, int isolates) {
    int least = 2 * maxBodySize;
    if (memory > 0) {
      int most = memory ~/ 2 ~/ isolates;
      if (least > most) least = most;
    }
    return part < least ? least : part;
  }

  /// The share of one isolate of [isolates] (null: one per CPU the
  /// process may use).
  static int share(int? isolates) {
    _Limits limits = _limits ??= _detect();
    int memory = limits.memory;
    if (memory <= 0) return _fallback;
    int n = isolates ?? limits.cpus;
    if (n < 1) n = 1;
    int part = memory ~/ 8 ~/ n;
    return part < _least ? _least : part;
  }

  static _Limits? _limits;

  static _Limits _detect() {
    if (!Platform.isLinux) return const _Limits(0, 1);
    String? self = _read('/proc/self/cgroup');
    int? memory = memoryLimit(
      cgroup2: _smallest(cgroupDirs(self, 'memory.max')),
      cgroup1: _smallest(
        cgroupDirs(self, 'memory.limit_in_bytes', controller: 'memory'),
      ),
      meminfo: _read('/proc/meminfo'),
    );
    int cpus =
        cpusAllowed(_read('/proc/self/status')) ?? Platform.numberOfProcessors;
    int? quota = _quota(self);
    if (quota != null && quota < cpus) cpus = quota;
    return _Limits(memory ?? 0, cpus);
  }

  /// the smallest number in the files at [paths], as text; null when
  /// none holds one
  static String? _smallest(List<String> paths) {
    int? least;
    for (String path in paths) {
      int? n = int.tryParse(_read(path)?.trim() ?? '');
      if (n != null && n > 0 && (least == null || n < least)) least = n;
    }
    return least?.toString();
  }

  /// the CPU quota of the process's cgroup (v2 cpu.max, else v1), the
  /// smallest on the way up
  static int? _quota(String? self) {
    int? least;
    void take(int? n) {
      if (n != null && (least == null || n < least!)) least = n;
    }

    for (String path in cgroupDirs(self, 'cpu.max')) {
      take(cpuQuota(_read(path)));
    }
    for (String dir in cgroupDirs(self, '', controller: 'cpu')) {
      String? q = _read('${dir}cpu.cfs_quota_us');
      String? p = _read('${dir}cpu.cfs_period_us');
      if (q != null && p != null) take(cpuQuota('${q.trim()} ${p.trim()}'));
    }
    return least;
  }

  /// The paths of [file] in the cgroup of the process and in each cgroup
  /// above it, from `/proc/self/cgroup` ([self]). v2 when [controller] is
  /// null (`0::/path`), else the v1 hierarchy of that controller. A limit
  /// can be on any of them (eg. a systemd slice above the service).
  static List<String> cgroupDirs(
    String? self,
    String file, {
    String? controller,
  }) {
    String root = controller == null
        ? '/sys/fs/cgroup'
        : '/sys/fs/cgroup/$controller';
    String path = '/';
    for (String line in (self ?? '').split('\n')) {
      List<String> parts = line.split(':');
      if (parts.length < 3) continue;
      bool match = controller == null
          ? parts[0] == '0' && parts[1].isEmpty
          : parts[1].split(',').contains(controller);
      if (match) {
        path = parts.sublist(2).join(':');
        break;
      }
    }
    List<String> out = <String>[];
    List<String> segs = path
        .split('/')
        .where((String s) => s.isNotEmpty)
        .toList();
    for (int i = segs.length; i >= 0; i--) {
      String dir = '$root/${segs.take(i).join('/')}';
      if (!dir.endsWith('/')) dir = '$dir/';
      out.add('$dir$file');
    }
    return out;
  }

  /// The CPUs a quota gives: `quota period` (cgroup v2 cpu.max, or the
  /// v1 pair), rounded up. Null with no quota (`max`, or -1 in v1).
  static int? cpuQuota(String? text) {
    List<String> parts = (text ?? '').trim().split(RegExp(r'\s+'));
    if (parts.length != 2) return null;
    int? quota = int.tryParse(parts[0]);
    int? period = int.tryParse(parts[1]);
    if (quota == null || period == null || quota <= 0 || period <= 0) {
      return null;
    }
    return (quota + period - 1) ~/ period;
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

/// the memory (0: not known) and the CPUs the process may use
final class _Limits {
  const _Limits(this.memory, this.cpus);
  final int memory;
  final int cpus;
}
