import 'dart:ffi';
import 'dart:io';

import 'package:dox_io/libc.dart' as c;
import 'package:test/test.dart';

void main() {
  group('the platform flags of libc.dart', () {
    test('have the values of Platform', () {
      expect(c.isWindows, Platform.isWindows);
      expect(c.isMac, Platform.isMacOS);
      expect(c.isLinux, Platform.isLinux);
      expect(c.isSupported, isTrue);
    });

    test('only one of them is true', () {
      List<bool> flags = <bool>[c.isWindows, c.isMac, c.isLinux];
      expect(flags.where((bool flag) => flag), hasLength(1));
    });

    test('agree with the ABI', () {
      Abi abi = Abi.current();
      expect(c.isWindows, abi.toString().startsWith('windows'));
      expect(c.isMac, abi.toString().startsWith('macos'));
    });

    // The AOT compiler knows the value of `Platform.isWindows` for its
    // target, and removes the code of the other systems. It does not know
    // `Abi.current()`: with it, a Linux program had the Windows and macOS
    // code too, in the memory of each isolate group.
    test('come from Platform, so the compiler removes the other systems', () {
      String source = File('lib/libc.dart').readAsStringSync();
      expect(source, contains('final bool isWindows = Platform.isWindows;'));
      expect(source, contains('final bool isMac = Platform.isMacOS;'));
      RegExp fromAbi = RegExp(r'final bool is(Windows|Mac)\s*=\s*Abi');
      expect(fromAbi.hasMatch(source), isFalse);
    });
  });
}
