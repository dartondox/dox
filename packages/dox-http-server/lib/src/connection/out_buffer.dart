import 'dart:typed_data';

import 'package:dox_http_server/src/server.dart';

/// The out buffer of a connection: the bytes of its answers that wait for
/// the socket, in [outBytes] from [outStart] to [outEnd]. An idle
/// connection holds no buffer: the buffers come from the pool of the
/// server and go back to it.
///
/// A mixin, not a class of its own: the fields stay in the connection
/// object. As an object of its own the buffer made HTTP/1.1 slower (384k
/// requests a second, not 475k, in one test): each write went through one
/// more object.
mixin OutBuffer {
  DoxHttpServer get server;

  static final Uint8List _none = Uint8List(0);

  Uint8List outBytes = _none;

  /// the first byte not sent yet
  int outStart = 0;

  /// the end of the bytes: the next write goes here
  int outEnd = 0;

  /// Room for [extra] more bytes. Called for each write, so the check is
  /// inlined and the rare growth is not.
  @pragma('vm:prefer-inline')
  void ensureOut(int extra) {
    if (outEnd + extra <= outBytes.length) return;
    _growOut(extra);
  }

  @pragma('vm:never-inline')
  void _growOut(int extra) {
    // an idle connection holds no buffer: take one from the server pool
    if (outBytes.isEmpty) {
      outBytes = server.takeBuffer();
      if (extra <= outBytes.length) return;
    }
    int live = outEnd - outStart;
    if (live + extra <= outBytes.length && outStart > 0) {
      outBytes.setRange(0, live, outBytes, outStart);
    } else {
      Uint8List grown = server.grownBuffer(outBytes.length, live + extra)
        ..setRange(0, live, outBytes, outStart);
      server.giveBuffer(outBytes);
      outBytes = grown;
    }
    outStart = 0;
    outEnd = live;
  }

  @pragma('vm:prefer-inline')
  void addOut(Uint8List data) {
    int n = data.length;
    ensureOut(n);
    Uint8List out = outBytes;
    int at = outEnd;
    if (n <= 16) {
      // a byte loop: setRange costs more for a few bytes
      for (int i = 0; i < n; i++) {
        out[at + i] = data[i];
      }
    } else {
      out.setRange(at, at + n, data);
    }
    outEnd = at + n;
  }

  void addAscii(String s) {
    ensureOut(s.length);
    Uint8List out = outBytes;
    int at = outEnd;
    for (int i = 0; i < s.length; i++) {
      out[at + i] = s.codeUnitAt(i);
    }
    outEnd += s.length;
  }

  void addDecimal(int n) {
    ensureOut(20);
    Uint8List out = outBytes;
    int at = outEnd;
    if (n == 0) {
      out[at] = 0x30;
      outEnd = at + 1;
      return;
    }
    int digits = 0;
    for (int v = n; v > 0; v ~/= 10) {
      digits++;
    }
    for (int i = at + digits - 1; i >= at; i--) {
      out[i] = 0x30 + n % 10;
      n ~/= 10;
    }
    outEnd = at + digits;
  }

  /// all is sent: the buffer goes back to the pool
  void releaseOut() {
    if (outBytes.isEmpty) return;
    server.giveBuffer(outBytes);
    outBytes = _none;
  }
}
