import 'dart:ffi';
import 'dart:typed_data';

import 'package:dox_http_server/src/libc.dart' as c;
import 'package:ffi/ffi.dart';

/// io_uring as a syscall batcher: the recvs of one tick and the sends of
/// one flush go to the kernel in one io_uring_enter each.
///
/// Every op has MSG_DONTWAIT: the kernel runs it inside the enter and
/// answers -EAGAIN instead of waiting, so all completions are there when
/// [submit] returns, like the plain calls. The buffers must be native
/// memory (malloc): the kernel reads them during the enter only.
///
/// Experiment (DOX_IO_URING=1). Docker's default seccomp profile blocks
/// io_uring: [open] then gives null and the server stays on epoll.
final class Uring {
  Uring._(
    this._fd,
    this._sqTail,
    this._cqHead,
    this._cqTail,
    this._sqMask,
    this._cqMask,
    this.entries,
    Pointer<Uint8> sqes,
    Pointer<Uint8> cqes,
  ) : _sqe8 = sqes.asTypedList(entries * 64),
      _sqe32 = sqes.cast<Uint32>().asTypedList(entries * 16),
      _sqe64 = sqes.cast<Uint64>().asTypedList(entries * 8),
      _cqe = cqes.cast<Int32>().asTypedList((_cqMask + 1) * 4);

  static const int opSend = 26;
  static const int opRecv = 27;
  static const int _msgDontWait = 0x40;
  static const int _enterGetEvents = 1;

  final int _fd;
  final Pointer<Uint32> _sqTail;
  final Pointer<Uint32> _cqHead;
  final Pointer<Uint32> _cqTail;
  final int _sqMask;
  final int _cqMask;

  /// ops one [submit] can take
  final int entries;
  final Uint8List _sqe8;
  final Uint32List _sqe32;
  final Uint64List _sqe64;
  final Int32List _cqe;
  int _tail = 0;
  int _queued = 0;

  bool get full => _queued == entries;
  int get queued => _queued;

  static Uring? open(int entries) {
    // SUBMIT_ALL: one failed op does not stop the batch.
    // COOP_TASKRUN: no IPI to post completions (5.19+).
    for (int flags in <int>[1 << 7 | 1 << 8, 1 << 7, 0]) {
      Uring? ring = _open(entries, flags);
      if (ring != null) return ring;
    }
    return null;
  }

  static Uring? _open(int entries, int flags) {
    Pointer<Uint8> p = calloc<Uint8>(120);
    try {
      Uint32List q = p.cast<Uint32>().asTypedList(30);
      q[2] = flags;
      int fd = c.ioUringSetup(entries, p);
      if (fd < 0) return null;
      if (q[5] & 1 == 0) {
        // no IORING_FEAT_SINGLE_MMAP (before 5.4)
        c.close(fd);
        return null;
      }
      int sqEntries = q[0];
      // sq_off at byte 40, cq_off at 80 (u32 index 10 and 20)
      int sqHeadOff = q[10], sqTailOff = q[11], sqMaskOff = q[12];
      int sqArrayOff = q[16];
      int cqHeadOff = q[20], cqTailOff = q[21], cqMaskOff = q[22];
      int cqesOff = q[25];
      int cqEntries = q[1];
      int a = sqArrayOff + sqEntries * 4;
      int b = cqesOff + cqEntries * 16;
      int size = a > b ? a : b;
      const int prot = 3; // read, write
      const int map = 0x01 | 0x8000; // MAP_SHARED | MAP_POPULATE
      Pointer<Uint8> ring = c.mmap(nullptr, size, prot, map, fd, 0);
      Pointer<Uint8> sqes = c.mmap(
        nullptr,
        sqEntries * 64,
        prot,
        map,
        fd,
        0x10000000,
      );
      if (ring.address == -1 || sqes.address == -1) {
        c.close(fd);
        return null;
      }
      // slot i of the array is always SQE i: the tail picks the SQE
      Pointer<Uint32> array = (ring + sqArrayOff).cast<Uint32>();
      for (int i = 0; i < sqEntries; i++) {
        array[i] = i;
      }
      assert((ring + sqHeadOff).cast<Uint32>().value == 0);
      Uring u = Uring._(
        fd,
        (ring + sqTailOff).cast<Uint32>(),
        (ring + cqHeadOff).cast<Uint32>(),
        (ring + cqTailOff).cast<Uint32>(),
        (ring + sqMaskOff).cast<Uint32>().value,
        (ring + cqMaskOff).cast<Uint32>().value,
        sqEntries,
        sqes,
        ring + cqesOff,
      );
      u._tail = u._sqTail.value;
      return u;
    } finally {
      calloc.free(p);
    }
  }

  /// Queues a send or recv of buf[addr, addr + len) on [fd]; [tag] comes
  /// back in [reap]. The caller checks [full] first.
  void queue(int op, int fd, int addr, int len, int tag) {
    int i = _tail & _sqMask;
    int w = i * 8;
    for (int k = 0; k < 8; k++) {
      _sqe64[w + k] = 0;
    }
    _sqe8[i * 64] = op;
    _sqe32[i * 16 + 1] = fd;
    _sqe64[w + 2] = addr;
    _sqe32[i * 16 + 6] = len;
    _sqe32[i * 16 + 7] = _msgDontWait | (op == opSend ? c.msgNoSignal : 0);
    _sqe64[w + 4] = tag;
    _tail++;
    _queued++;
  }

  /// Hands the queued ops to the kernel, then calls [done] with the tag
  /// and the result (bytes, or -errno) of each.
  void submit(void Function(int tag, int res) done) {
    if (_queued == 0) return;
    _sqTail.value = _tail;
    int n = _queued;
    _queued = 0;
    c.ioUringEnter(_fd, n, _enterGetEvents);
    int head = _cqHead.value;
    int tail = _cqTail.value;
    while (head != tail) {
      int at = (head & _cqMask) * 4;
      int tag = _cqe[at] | _cqe[at + 1] << 32;
      int res = _cqe[at + 2];
      _cqHead.value = ++head; // before done: it may submit again
      done(tag, res);
    }
  }
}
