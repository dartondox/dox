// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// From the Dart SDK 3.14.0 (tests/lib/convert). Only the imports are changed,
// and `dart format` ran.
// ignore_for_file: type=lint

import '../expect.dart';

import 'dart:async';

import 'package:dox_convert/dox_convert.dart';

import 'json_unicode.dart';

import '../expect.dart';

final jsonUtf8 = json.fuse<List<int>>(utf8);

Stream<List<int>> encode(Object o) {
  var controller;
  controller = new StreamController(
    onListen: () {
      controller.add(o);
      controller.close();
    },
  );
  return controller.stream.transform(jsonUtf8.encoder);
}

void testUnpaused(List<int> expected, Stream<List<int>> stream) {
  asyncStart();
  stream.toList().then((list) {
    var combined = <int>[];
    list.forEach(combined.addAll);
    Expect.listEquals(expected, combined);
    asyncEnd();
  });
}

void testWithPauses(List<int> expected, Stream<List<int>> stream) {
  asyncStart();
  var accumulated = <int>[];
  var sub;
  sub = stream.listen(
    (x) {
      accumulated.addAll(x);
      sub.pause(new Future.delayed(Duration.zero));
    },
    onDone: () {
      Expect.listEquals(expected, accumulated);
      asyncEnd();
    },
  );
}

void main() {
  for (var test in JSON_UNICODE_TESTS) {
    var expected = test[0];
    var object = test[1];
    testUnpaused(expected, encode(object));
    testWithPauses(expected, encode(object));
  }
}
