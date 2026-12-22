// Copyright (c) 2012, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// From the Dart SDK 3.14.0 (tests/lib/convert). Only the imports are changed,
// and `dart format` ran.
// ignore_for_file: type=lint

library utf8_test;

import '../expect.dart';

import 'package:dox_convert/dox_convert.dart';

main() {
  for (int i = 0; i <= 0x10FFFF; i++) {
    if (i == unicodeBomCharacterRune || (i & 0x1FF800) == 0xD800) continue;
    Expect.equals(
      i,
      utf8.decode(utf8.encode(new String.fromCharCode(i))).runes.first,
    );
  }
}
