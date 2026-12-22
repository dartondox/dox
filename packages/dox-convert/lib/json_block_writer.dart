/// JSON written in blocks, for generated code.
///
/// Only for the Dox packages: the API can change in each version.
library;

import 'package:dox_annotation/dox_annotation.dart';

/// The fast part of the JSON encoder, for the code that dox_builder makes.
/// Do not call it in an app: use [JsonWriter].
///
/// With [JsonWriter], the encoder reads and stores its position for each
/// key and each value. Here the caller keeps the position `at` in a local
/// variable, and writes the fixed parts of the JSON (`,"name":"`) as
/// numbers of 8 bytes. This makes the JSON of a DTO in half the time.
///
/// [begin], [room] and [putText] make sure that [slack] bytes are free
/// after the position. The caller counts the bytes that it writes with
/// [word] and [putInt] after that, and calls [room] before they are more
/// than [slack].
abstract interface class JsonBlockWriter implements JsonWriter {
  /// the bytes that are free after [begin], [room] and [putText]
  static const int slack = 512;

  /// Gives the position of the next byte.
  int begin();

  /// Ends the block at [at]. The other methods of the writer go on there.
  void end(int at);

  /// Makes room for [slack] bytes after [at].
  void room(int at);

  /// Writes the 8 bytes of [bytes] at [at], the lowest byte first. It
  /// always writes 8 bytes: the next write goes over the ones that are
  /// not used.
  void word(int at, int bytes);

  /// Writes [text] at [at], with its escapes and with no quotes. Gives
  /// the position after it.
  int putText(int at, String text);

  /// Writes [value] at [at], 20 bytes at most. Gives the position after
  /// it.
  int putInt(int at, int value);
}
