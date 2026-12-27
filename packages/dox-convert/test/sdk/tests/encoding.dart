// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// From the Dart SDK 3.14.0 (tests/lib/convert). Only the imports are changed,
// and `dart format` ran.
// ignore_for_file: type=lint

import '../expect.dart';

import 'dart:async';

import 'package:dox_convert/dox_convert.dart';

import 'unicode.dart';

import '../expect.dart';

void runTest(List<int> bytes, expected) {
  var controller = new StreamController<List<int>>();
  asyncStart();
  utf8.decodeStream(controller.stream).then((decoded) {
    Expect.equals(expected, decoded);
    asyncEnd();
  });
  int i = 0;
  while (i < bytes.length) {
    var nextChunk = <int>[];
    for (int j = 0; j < 3; j++) {
      if (i < bytes.length) {
        nextChunk.add(bytes[i]);
        i++;
      }
    }
    controller.add(nextChunk);
  }
  controller.close();
}

main() {
  for (var test in UNICODE_TESTS) {
    var bytes = test[0];
    var expected = test[1];
    runTest(bytes, expected);
  }
}
