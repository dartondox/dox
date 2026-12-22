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
