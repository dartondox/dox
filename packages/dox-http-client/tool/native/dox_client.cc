// The native library of the client (lib/src/engine.dart): gzip with zlib-ng
// and Brotli with google/brotli. The Dart side is lib/src/native.dart. TLS is
// in the library of dox_io.
//
// Only the doxc_* functions are exported. The libraries inside are hidden, so
// another library of the process with its own zlib can not use this one, and
// this library can not use that.
//
// Threads: a doxc_decoder is used by one thread at a time.
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>

#ifdef _WIN32
#define EXPORT extern "C" __declspec(dllexport)
#else
#define EXPORT extern "C" __attribute__((visibility("default")))
#endif

#include <brotli/decode.h>
#include <zlib-ng.h>

/// Must match `nativeVersion` in lib/src/native.dart.
EXPORT int32_t doxc_version() { return 2; }

// ---- gzip and Brotli ----

enum { kGzip = 1, kBrotli = 2 };

enum {
  kDecodeBad = -1,
  /// all of the input is used: more must come
  kDecodeWait = 0,
  /// the body is whole
  kDecodeDone = 1,
  /// the output is full
  kDecodeFull = 2,
};

struct doxc_decoder {
  int coding;
  // gzip: a body can have more than one member. Bytes after the last one that
  // are not gzip are dropped.
  enum { kMember, kBetween, kPadding } state;
  bool magic;  // kBetween: 0x1f came
  bool done;   // Brotli: the end came
  zng_stream gz;
  BrotliDecoderState *br;
};

EXPORT doxc_decoder *doxc_decoder_new(int32_t coding) {
  doxc_decoder *d =
      static_cast<doxc_decoder *>(calloc(1, sizeof(doxc_decoder)));
  if (d == nullptr) return nullptr;
  d->coding = coding;
  bool ok;
  if (coding == kGzip) {
    // 16: a gzip head and trailer
    ok = zng_inflateInit2(&d->gz, 16 + 15) == Z_OK;
  } else {
    d->br = BrotliDecoderCreateInstance(nullptr, nullptr, nullptr);
    ok = d->br != nullptr;
  }
  if (ok) return d;
  free(d);
  return nullptr;
}

/// Also the finalizer of a decoder.
EXPORT void doxc_decoder_free(void *p) {
  doxc_decoder *d = static_cast<doxc_decoder *>(p);
  if (d->coding == kGzip) {
    zng_inflateEnd(&d->gz);
  } else {
    BrotliDecoderDestroyInstance(d->br);
  }
  free(d);
}

/// One step of inflate. False when the body is bad.
static bool Inflate(doxc_decoder *d, const uint8_t *in, int64_t n,
                    int64_t *at, uint8_t *out, int64_t size, int64_t *made) {
  int64_t left = n - *at;
  int64_t room = size - *made;
  uint32_t avail_in = left < INT_MAX ? static_cast<uint32_t>(left) : INT_MAX;
  uint32_t avail_out = room < INT_MAX ? static_cast<uint32_t>(room) : INT_MAX;
  uint8_t none = 0;
  d->gz.next_in = avail_in == 0 ? &none : in + *at;
  d->gz.avail_in = avail_in;
  d->gz.next_out = avail_out == 0 ? &none : out + *made;
  d->gz.avail_out = avail_out;
  int rc = zng_inflate(&d->gz, Z_NO_FLUSH);
  *at += avail_in - d->gz.avail_in;
  *made += avail_out - d->gz.avail_out;
  if (rc == Z_STREAM_END) {
    d->state = doxc_decoder::kBetween;
    d->magic = false;
    return true;
  }
  return rc == Z_OK || rc == Z_BUF_ERROR;
}

static int DecodeGzip(doxc_decoder *d, const uint8_t *in, int64_t n, bool end,
                      uint8_t *out, int64_t size, int64_t *at, int64_t *made) {
  while (true) {
    if (d->state == doxc_decoder::kMember) {
      int64_t before = *at + *made;
      if (!Inflate(d, in, n, at, out, size, made)) return kDecodeBad;
      if (d->state != doxc_decoder::kMember) continue;
      if (*made == size) return kDecodeFull;
      if (*at == n) return end ? kDecodeBad : kDecodeWait;
      if (*at + *made == before) return kDecodeBad;  // no step: not possible
      continue;
    }
    if (d->state == doxc_decoder::kPadding) *at = n;
    if (*at == n) return end ? kDecodeDone : kDecodeWait;
    uint8_t c = in[(*at)++];
    if (!d->magic && c == 0x1f) {
      d->magic = true;
    } else if (d->magic && c == 0x8b) {
      // one more member; inflate did not get its first 2 bytes
      static const uint8_t kMagic[2] = {0x1f, 0x8b};
      int64_t used = 0, none = 0;
      d->state = doxc_decoder::kMember;
      if (zng_inflateReset(&d->gz) != Z_OK ||
          !Inflate(d, kMagic, 2, &used, nullptr, 0, &none) || used != 2) {
        return kDecodeBad;
      }
    } else {
      d->state = doxc_decoder::kPadding;
    }
  }
}

static int DecodeBrotli(doxc_decoder *d, const uint8_t *in, int64_t n,
                        bool end, bool whole, uint8_t *out, int64_t size,
                        int64_t *at, int64_t *made) {
  if (!d->done) {
    size_t avail_in = static_cast<size_t>(n);
    size_t avail_out = static_cast<size_t>(size);
    BrotliDecoderResult rc = BrotliDecoderDecompressStream(
        d->br, &avail_in, &in, &avail_out, &out, nullptr);
    *at = n - static_cast<int64_t>(avail_in);
    *made = size - static_cast<int64_t>(avail_out);
    if (rc == BROTLI_DECODER_RESULT_ERROR) return kDecodeBad;
    if (rc == BROTLI_DECODER_RESULT_NEEDS_MORE_OUTPUT) return kDecodeFull;
    if (rc == BROTLI_DECODER_RESULT_NEEDS_MORE_INPUT) {
      return end ? kDecodeBad : kDecodeWait;
    }
    d->done = true;
  }
  // bytes after the end are not Brotli
  if (*at < n && !whole) return kDecodeBad;
  return end ? kDecodeDone : kDecodeWait;
}

/// Decodes in[0, n) into out[0, size). `end`: 1 when no more input comes, 2
/// when it is also not a stream: then bytes after a Brotli body are dropped.
/// The bytes that it used and made are in counts[0] and counts[1], also when
/// it fails.
EXPORT int32_t doxc_decode(doxc_decoder *d, const uint8_t *in, int64_t n,
                           int32_t end, uint8_t *out, int64_t size,
                           int64_t *counts) {
  int64_t at = 0, made = 0;
  int result =
      d->coding == kGzip
          ? DecodeGzip(d, in, n, end != 0, out, size, &at, &made)
          : DecodeBrotli(d, in, n, end != 0, end == 2, out, size, &at,
                         &made);
  counts[0] = at;
  counts[1] = made;
  return result;
}
