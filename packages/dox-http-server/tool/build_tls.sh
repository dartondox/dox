#!/usr/bin/env bash
# Builds libdox_tls.so: BoringSSL (libssl and libcrypto) in one shared
# library, for the TLS of DartHttpServer. Release CI runs it once per CPU;
# users get the result from the release, they build nothing.
#
# Needs Linux or macOS, git, cmake, ninja and a C/C++ compiler (no Go: the
# release has the generated sources). Makes libdox_tls.so on Linux and
# libdox_tls.dylib on macOS.
#
# Usage: tool/build_tls.sh <out dir>
set -euo pipefail

# a BoringSSL release (https://boringssl.googlesource.com/boringssl/+refs)
TAG=0.20261105.0

mkdir -p "${1:-build/tls}"
out=$(cd "${1:-build/tls}" && pwd)
src=$(mktemp -d)
trap 'rm -rf "$src"' EXIT

git clone --quiet --depth 1 --branch "$TAG" \
  https://boringssl.googlesource.com/boringssl "$src"
# BORINGSSL_SHARED_LIBRARY: the public API is exported from the .so (a
# static build hides it)
cmake -S "$src" -B "$src/build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=OFF \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DCMAKE_C_FLAGS=-DBORINGSSL_SHARED_LIBRARY \
  -DCMAKE_CXX_FLAGS=-DBORINGSSL_SHARED_LIBRARY >/dev/null
ninja -C "$src/build" ssl crypto >/dev/null

mkdir -p "$out"
if [ "$(uname)" = Darwin ]; then
  # One library. macOS binds a library's own calls inside it already (two
  # level names), so no -Bsymbolic is needed.
  clang++ -dynamiclib -o "$out/libdox_tls.dylib" \
    -Wl,-all_load "$src/build/libssl.a" "$src/build/libcrypto.a" \
    -install_name @rpath/libdox_tls.dylib -Wl,-dead_strip \
    -Wl,-headerpad_max_install_names # dart rewrites the install name
  strip -x "$out/libdox_tls.dylib"
  echo "$out/libdox_tls.dylib ($TAG)"
  exit 0
fi
# One library. -Bsymbolic: its own calls stay inside it, so an OpenSSL
# that another package loads in the same process can not take them over.
g++ -shared -o "$out/libdox_tls.so" \
  -Wl,--whole-archive "$src/build/libssl.a" "$src/build/libcrypto.a" \
  -Wl,--no-whole-archive \
  -Wl,-Bsymbolic -Wl,-z,now -Wl,-z,relro -s -lpthread
echo "$out/libdox_tls.so ($TAG)"
