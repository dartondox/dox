import 'dart:typed_data';

/// Makes the nearest double of a decimal number, with integer math only.
///
/// This is the Eisel-Lemire algorithm ("Number Parsing at a Gigabyte per
/// Second", 2021). It gives the same double as `double.parse`, but it needs
/// no text.
abstract final class JsonDouble {
  /// The powers of 10 in the table. All results are normal doubles, so
  /// there is no overflow and no subnormal number to handle.
  static const int _limit = 64;

  static const int _low32 = 0xFFFFFFFF;
  static const int _signBit = 1 << 63;

  /// 128 bits of 5^q for each q, the high word first
  static final Uint64List _fives = _makeFives();

  static final Float64List _double = Float64List(1);
  static final Int64List _bits = Int64List.sublistView(_double);

  /// True when [of] can take the power [q].
  @pragma('vm:prefer-inline')
  static bool takes(int q) => q >= -_limit && q <= _limit;

  /// The double nearest to [digits] * 10^[q], or null when it is not sure.
  /// [digits] is an unsigned number of 64 bits, and not 0.
  static double? of(int digits, int q, {required bool negative}) {
    int zeros = digits < 0 ? 0 : 64 - digits.bitLength;
    int w = digits << zeros;
    int at = (q + _limit) * 2;
    int five = _fives[at];
    int high = _high(w, five);
    int low = w * five;
    if (high & 0x1FF == 0x1FF) {
      // the low word of 5^q can change the result
      int more = _high(w, _fives[at + 1]);
      low += more;
      if ((low ^ _signBit) < (more ^ _signBit)) high++;
      if (low == -1 && (q < -27 || q > 55)) return null;
    }
    int top = high >>> 63;
    int mantissa = high >>> (top + 9);
    // exactly between two doubles: the even one
    if ((low == 0 || low == 1) &&
        q >= -4 &&
        q <= 23 &&
        mantissa & 3 == 1 &&
        mantissa << (top + 9) == high) {
      mantissa &= ~1;
    }
    mantissa = (mantissa + (mantissa & 1)) >>> 1;
    int exponent = ((217706 * q) >> 16) + 63 + top - zeros + 1023;
    if (mantissa >= 1 << 53) {
      mantissa = 1 << 52;
      exponent++;
    }
    _bits[0] =
        (negative ? _signBit : 0) |
        (exponent << 52) |
        (mantissa & ((1 << 52) - 1));
    return _double[0];
  }

  /// The high 64 bits of [a] * [b], both unsigned.
  @pragma('vm:prefer-inline')
  static int _high(int a, int b) {
    int a1 = a >>> 32;
    int a0 = a & _low32;
    int b1 = b >>> 32;
    int b0 = b & _low32;
    int x = a0 * b1;
    int y = a1 * b0;
    int middle = ((a0 * b0) >>> 32) + (x & _low32) + (y & _low32);
    return a1 * b1 + (x >>> 32) + (y >>> 32) + (middle >>> 32);
  }

  static Uint64List _makeFives() {
    Uint64List table = Uint64List((2 * _limit + 1) * 2);
    BigInt word = (BigInt.one << 64) - BigInt.one;
    for (int q = -_limit; q <= _limit; q++) {
      BigInt five = BigInt.from(5).pow(q.abs());
      if (q < 0) {
        // 1 / 5^-q, rounded up: from -27 on in the last of the 128 bits
        int size = five.bitLength;
        int shift = q >= -27 ? size + 127 : 2 * size + 128;
        five = (BigInt.one << shift) ~/ five + BigInt.one;
      }
      int extra = five.bitLength - 128;
      five = extra > 0 ? five >> extra : five << -extra;
      int at = (q + _limit) * 2;
      table[at] = (five >> 64).toSigned(64).toInt();
      table[at + 1] = (five & word).toSigned(64).toInt();
    }
    return table;
  }
}
