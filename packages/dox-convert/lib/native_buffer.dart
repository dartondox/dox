/// For the Dox packages: do not use it in an app.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Memory outside the heap of Dart. It does not move, so the JSON encoder
/// and the JSON body reader use it 8 bytes at a time by its address, with no
/// bounds check. It is free again when nothing uses [bytes].
///
/// They read and write 8 bytes at any address, also one that is not a
/// multiple of 8. arm64 and x64, the CPUs that Dox supports, permit this. Both
/// are little-endian: the first byte is the lowest one of the 8.
final class NativeBuffer {
  NativeBuffer(int size) : this._(malloc<Uint8>(size), size);

  NativeBuffer._(Pointer<Uint8> start, int size)
    : address = start.address,
      bytes = start.asTypedList(size, finalizer: malloc.nativeFree);

  /// the place of the first byte
  final int address;

  /// the whole memory. It is not cleared.
  final Uint8List bytes;
}
