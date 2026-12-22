// The text functions of libdox_convert: UTF-16 and Latin-1 to UTF-8 and back,
// with simdutf (https://github.com/simdutf/simdutf, Apache-2.0 or MIT). It
// uses the vector instructions of the CPU and picks them at run time.
// lib/src/native_text.dart calls them. Each convert function gives the length of the
// output, or 0 when the input is not valid.
//
// All of simdutf is in this one file, and only these functions are exported.
#define SIMDUTF_FEATURE_UTF8 1
#define SIMDUTF_FEATURE_UTF16 1
#define SIMDUTF_FEATURE_LATIN1 1
#define SIMDUTF_FEATURE_UTF32 0
#define SIMDUTF_FEATURE_ASCII 0
#define SIMDUTF_FEATURE_BASE64 0
#define SIMDUTF_FEATURE_DETECT_ENCODING 0
#include "simdutf.cpp"

#include <cstring>

#ifdef _WIN32
#define DOX_API extern "C" __declspec(dllexport)
#else
#define DOX_API extern "C" __attribute__((visibility("default")))
#endif

DOX_API size_t dox_utf16_to_utf8(const char16_t *from, size_t n, char *to) {
  return simdutf::convert_utf16le_to_utf8(from, n, to);
}

DOX_API size_t dox_utf8_to_utf16(const char *from, size_t n, char16_t *to) {
  return simdutf::convert_utf8_to_utf16le(from, n, to);
}

DOX_API size_t dox_utf8_to_latin1(const char *from, size_t n, char *to) {
  return simdutf::convert_utf8_to_latin1(from, n, to);
}

// A quote, a backslash or a control character: JSON text has an escape there.
template <typename T> static inline bool special(T c) {
  return c < 0x20 || c == '"' || c == '\\';
}

// special_in: the place of the first special unit in the 16 at `from`, or 16.
#if defined(__aarch64__)
#include <arm_neon.h>
static inline size_t special_in(uint8x16_t v) {
  uint8x16_t hit = vorrq_u8(vcltq_u8(v, vdupq_n_u8(0x20)),
                            vorrq_u8(vceqq_u8(v, vdupq_n_u8('"')),
                                     vceqq_u8(v, vdupq_n_u8('\\'))));
  // 4 bits for each unit
  uint8x8_t bits = vshrn_n_u16(vreinterpretq_u16_u8(hit), 4);
  uint64_t mask = vget_lane_u64(vreinterpret_u64_u8(bits), 0);
  return mask == 0 ? 16 : size_t(__builtin_ctzll(mask)) >> 2;
}
static inline size_t special_in(const unsigned char *from) {
  return special_in(vld1q_u8(from));
}
static inline size_t special_in(const char16_t *from) {
  const uint16_t *units = reinterpret_cast<const uint16_t *>(from);
  // a unit over 0xFF becomes 0xFF
  return special_in(vcombine_u8(vqmovn_u16(vld1q_u16(units)),
                                vqmovn_u16(vld1q_u16(units + 8))));
}
#elif defined(__SSE2__) || defined(_M_X64)
#include <emmintrin.h>
static inline size_t first_bit(unsigned mask) {
#ifdef _MSC_VER
  unsigned long at;
  return _BitScanForward(&at, mask) ? at : 16;
#else
  return mask == 0 ? 16 : size_t(__builtin_ctz(mask));
#endif
}
static inline size_t special_in(const unsigned char *from) {
  __m128i v = _mm_loadu_si128(reinterpret_cast<const __m128i *>(from));
  __m128i low = _mm_cmpeq_epi8(_mm_min_epu8(v, _mm_set1_epi8(0x1F)), v);
  __m128i hit = _mm_or_si128(low,
                             _mm_or_si128(_mm_cmpeq_epi8(v, _mm_set1_epi8('"')),
                                          _mm_cmpeq_epi8(v, _mm_set1_epi8('\\'))));
  return first_bit(unsigned(_mm_movemask_epi8(hit)));
}
static inline __m128i special_units(const char16_t *from) {
  __m128i v = _mm_loadu_si128(reinterpret_cast<const __m128i *>(from));
  __m128i low = _mm_cmpeq_epi16(_mm_subs_epu16(v, _mm_set1_epi16(0x1F)),
                                _mm_setzero_si128());
  return _mm_or_si128(low,
                      _mm_or_si128(_mm_cmpeq_epi16(v, _mm_set1_epi16('"')),
                                   _mm_cmpeq_epi16(v, _mm_set1_epi16('\\'))));
}
static inline size_t special_in(const char16_t *from) {
  __m128i hit = _mm_packs_epi16(special_units(from), special_units(from + 8));
  return first_bit(unsigned(_mm_movemask_epi8(hit)));
}
#else
template <typename T> static inline size_t special_in(const T *from) {
  size_t i = 0;
  while (i < 16 && !special(from[i])) i++;
  return i;
}
#endif

// The place of the first special unit, or n.
template <typename T> static inline size_t plain(const T *from, size_t n) {
  size_t i = 0;
  for (; i + 16 <= n; i += 16) {
    size_t at = special_in(from + i);
    if (at < 16) return i + at;
  }
  while (i < n && !special(from[i])) i++;
  return i;
}

// From this length, simdutf is faster than one character at a time.
static const size_t vector_from = 32;

static inline bool high_half(char16_t c) { return (c & 0xFC00) == 0xD800; }
static inline bool low_half(char16_t c) { return (c & 0xFC00) == 0xDC00; }

template <typename T> static inline T *hex_escape(char16_t c, T *to) {
  static const char digits[] = "0123456789abcdef";
  *to++ = '\\';
  *to++ = 'u';
  for (int shift = 12; shift >= 0; shift -= 4) *to++ = T(digits[c >> shift & 15]);
  return to;
}

// n units, none of them special, as UTF-8. Half of a pair becomes \udXXX.
static char *plain_to_utf8(const char16_t *from, size_t n, char *to) {
  if (n >= vector_from) {
    size_t length = simdutf::convert_utf16le_to_utf8(from, n, to);
    if (length > 0) return to + length;
  }
  for (size_t i = 0; i < n; i++) {
    uint32_t c = from[i];
    if (c < 0x80) {
      *to++ = char(c);
    } else if (c < 0x800) {
      *to++ = char(0xC0 | c >> 6);
      *to++ = char(0x80 | (c & 0x3F));
    } else if ((c & 0xF800) != 0xD800) {
      *to++ = char(0xE0 | c >> 12);
      *to++ = char(0x80 | (c >> 6 & 0x3F));
      *to++ = char(0x80 | (c & 0x3F));
    } else if (high_half(c) && i + 1 < n && low_half(from[i + 1])) {
      c = 0x10000 + ((c & 0x3FF) << 10) + (from[++i] & 0x3FF);
      *to++ = char(0xF0 | c >> 18);
      *to++ = char(0x80 | (c >> 12 & 0x3F));
      *to++ = char(0x80 | (c >> 6 & 0x3F));
      *to++ = char(0x80 | (c & 0x3F));
    } else {
      to = hex_escape(c, to);
    }
  }
  return to;
}

// The escape of a special unit.
template <typename T> static inline T *escape(char16_t c, T *to) {
  char letter = c == '\b' ? 'b' : c == '\t' ? 't' : c == '\n' ? 'n'
              : c == '\f' ? 'f' : c == '\r' ? 'r' : c < 0x20 ? 0 : char(c);
  if (letter == 0) return hex_escape(c, to);
  *to++ = '\\';
  *to++ = T(letter);
  return to;
}

// n UTF-16 units as the text of a JSON string in UTF-8, with its escapes. It
// writes 6 bytes for a unit at most.
DOX_API size_t dox_json_escape(const char16_t *from, size_t n, char *to) {
  const char *start = to;
  while (true) {
    size_t run = plain(from, n);
    to = plain_to_utf8(from, run, to);
    if (run == n) return size_t(to - start);
    to = escape(from[run], to);
    from += run + 1;
    n -= run + 1;
  }
}

// The same as UTF-16, 6 units for a unit at most. The low 32 bits of the result
// are the count of units, the high ones have the bits of all units of `from`.
DOX_API uint64_t dox_json_escape_units(const char16_t *from, size_t n,
                                       char16_t *to) {
  const char16_t *start = to;
  char16_t bits = 0;
  for (size_t i = 0; i < n; i++) bits |= from[i];
  bool halves = (bits & 0xD800) == 0xD800 &&
               !simdutf::validate_utf16le(from, n);
  while (true) {
    size_t run = plain(from, n);
    if (halves) {
      for (size_t i = 0; i < run; i++) {
        char16_t c = from[i];
        if (high_half(c) && i + 1 < run && low_half(from[i + 1])) {
          *to++ = c;
          *to++ = from[++i];
        } else if ((c & 0xF800) == 0xD800) {
          to = hex_escape(c, to);
        } else {
          *to++ = c;
        }
      }
    } else {
      memcpy(to, from, run * 2);
      to += run;
    }
    if (run == n) return uint64_t(bits) << 32 | uint64_t(to - start);
    to = escape(from[run], to);
    from += run + 1;
    n -= run + 1;
  }
}

// How many of the n bytes need no escape in JSON text, from the first one on.
DOX_API size_t dox_json_plain_bytes(const unsigned char *from, size_t n) {
  return plain(from, n);
}

// n bytes, none of them special, as UTF-16. Null when they are not valid.
static char16_t *plain_to_utf16(const unsigned char *from, size_t n,
                                char16_t *to) {
  if (n >= vector_from) {
    size_t length = simdutf::convert_utf8_to_utf16le(
        reinterpret_cast<const char *>(from), n, to);
    return length == 0 ? nullptr : to + length;
  }
  const unsigned char *end = from + n;
  while (from < end) {
    uint32_t c = *from++;
    if (c < 0x80) {
      *to++ = char16_t(c);
      continue;
    }
    int more = c >= 0xF0 ? 3 : c >= 0xE0 ? 2 : 1;
    if (c < 0xC2 || c > 0xF4 || end - from < more) return nullptr;
    c &= 0x3F >> more;
    for (int i = 0; i < more; i++) {
      if ((from[i] & 0xC0) != 0x80) return nullptr;
      c = c << 6 | (from[i] & 0x3F);
    }
    from += more;
    if (more == 1) {
      *to++ = char16_t(c);
    } else if (more == 2) {
      if (c < 0x800 || (c & 0xF800) == 0xD800) return nullptr;
      *to++ = char16_t(c);
    } else {
      if (c < 0x10000 || c > 0x10FFFF) return nullptr;
      *to++ = char16_t(0xD7C0 + (c >> 10));
      *to++ = char16_t(0xDC00 + (c & 0x3FF));
    }
  }
  return to;
}

static int hex4(const unsigned char *from) {
  int value = 0;
  for (int i = 0; i < 4; i++) {
    int c = from[i];
    int digit = c - '0';
    if (digit < 0 || digit > 9) {
      digit = (c | 0x20) - 'a' + 10;
      if (digit < 10 || digit > 15) return -1;
    }
    value = value << 4 | digit;
  }
  return value;
}

// Reads the text of a JSON string from its first byte to its quote, without
// the escapes. It reads n bytes at most, and writes one unit for a byte at
// most. The result has the count of bytes, with the quote, in the high 32 bits
// and the count of units in the low 31. Bit 31 is set when all units are under
// 0x100: `to` then has them as bytes. 0: bad text, or no quote.
DOX_API uint64_t dox_json_unescape(const unsigned char *from, size_t n,
                                   char16_t *to) {
  if (n > 0x7FFFFFFF) return 0;
  const unsigned char *at = from, *end = from + n;
  char16_t *out = to;
  while (true) {
    size_t run = plain(at, size_t(end - at));
    out = plain_to_utf16(at, run, out);
    if (out == nullptr) return 0;
    at += run;
    if (at == end) return 0;
    unsigned char c = *at++;
    if (c == '"') break;
    if (c != '\\' || at == end) return 0;
    switch (c = *at++) {
    case '"': case '\\': case '/': *out++ = c; break;
    case 'b': *out++ = '\b'; break;
    case 'f': *out++ = '\f'; break;
    case 'n': *out++ = '\n'; break;
    case 'r': *out++ = '\r'; break;
    case 't': *out++ = '\t'; break;
    case 'u': {
      int unit = end - at < 4 ? -1 : hex4(at);
      if (unit < 0) return 0;
      *out++ = char16_t(unit);
      at += 4;
      break;
    }
    default: return 0;
    }
  }
  size_t length = size_t(out - to);
  uint64_t result = uint64_t(at - from) << 32 | length;
  if (length > 0 && to[0] > 0xFF) return result;
  char16_t all = 0;
  for (size_t i = 0; i < length; i++) all |= to[i];
  if (all > 0xFF) return result;
  char *narrow = reinterpret_cast<char *>(to);
  // 16 at a time through `part`: the compiler makes no vector code when the
  // two lists overlap
  size_t i = 0;
  for (; i + 16 <= length; i += 16) {
    char part[16];
    for (size_t k = 0; k < 16; k++) part[k] = char(to[i + k]);
    memcpy(narrow + i, part, 16);
  }
  for (; i < length; i++) narrow[i] = char(to[i]);
  return result | uint64_t(1) << 31;
}

// 1 when no byte is over 0x7F. The compiler makes vector code of the inner
// loop. It stops at the first 1024 bytes with another one.
DOX_API int dox_is_ascii(const unsigned char *from, size_t n) {
  while (n > 0) {
    size_t part = n < 1024 ? n : 1024;
    unsigned char all = 0;
    for (size_t i = 0; i < part; i++) all |= from[i];
    if (all & 0x80) return 0;
    from += part;
    n -= part;
  }
  return 1;
}
