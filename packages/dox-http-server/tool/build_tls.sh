#!/usr/bin/env bash
# Builds libdox_tls.so: BoringSSL (libssl and libcrypto), libdeflate (gzip)
# and the text functions of tool/dox_text.cpp (simdutf) in one shared
# library, for the TLS, the gzip and the text of DoxHttpServer.
# The release CI (.github/workflows/server-native.yaml) runs it once per
# CPU; users get the result from the release, they build nothing.
#
# Needs Linux or macOS, git, cmake, ninja and a C/C++ compiler (no Go: the
# release has the generated sources). Makes libdox_tls.so on Linux and
# libdox_tls.dylib on macOS.
#
# Usage: tool/build_tls.sh <out dir>
# On macOS, ARCH=x86_64 (or arm64) builds for that CPU instead of the host.
set -euo pipefail

# a BoringSSL release (https://boringssl.googlesource.com/boringssl/+refs)
TAG=0.20261105.0
# a libdeflate release (https://github.com/ebiggers/libdeflate/tags)
DEFLATE_TAG=v1.27
# a simdutf release (https://github.com/simdutf/simdutf/tags)
SIMDUTF_TAG=v9.6.0
# the commits of the tags: a moved tag stops the build. A new tag:
# git ls-remote <repo> 'refs/tags/<tag>^{}'
SHA=3dc4b63808921e914a3fb1fa61869abc3938781b
DEFLATE_SHA=d168ceba9e89e6db03f463dfb0b05e1cf5dd2cf3
SIMDUTF_SHA=63c6779587cefaf043442fb248c594b71557336c

tool=$(cd "$(dirname "$0")" && pwd)
mkdir -p "${1:-build/tls}"
out=$(cd "${1:-build/tls}" && pwd)
src=$(mktemp -d)
trap 'rm -rf "$src"' EXIT

# quiet <command...>: hides the output, but shows it if the command fails
quiet() {
  if ! "$@" >"$src/log" 2>&1; then
    cat "$src/log" >&2
    echo "error: failed: $*" >&2
    exit 1
  fi
}

# clone <repo> <tag> <commit> <dir>
clone() {
  git clone --quiet --depth 1 --branch "$2" "$1" "$4"
  got=$(git -C "$4" rev-parse HEAD)
  if [ "$got" != "$3" ]; then
    echo "error: tag $2 of $1 is $got, expected $3" >&2
    exit 1
  fi
}

cmake_args=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON)
link_arch=()
if [ "$(uname)" = Darwin ]; then
  # the oldest macOS the library loads on (cmake and clang read it)
  export MACOSX_DEPLOYMENT_TARGET=11.0
  if [ -n "${ARCH:-}" ]; then
    cmake_args+=(-DCMAKE_OSX_ARCHITECTURES="$ARCH")
    link_arch=(-arch "$ARCH")
  fi
fi

clone https://boringssl.googlesource.com/boringssl "$TAG" "$SHA" "$src/ssl"
# BORINGSSL_SHARED_LIBRARY: the public API is exported from the .so (a
# static build hides it)
ssl_flags=-DBORINGSSL_SHARED_LIBRARY
if [ "$(uname)" = Linux ]; then
  # BoringSSL builds with -Werror. GCC on the ubuntu-26.04 GitHub runner gives a false
  # stringop-overflow warning in keccak.cc.inc; keep it a warning.
  ssl_flags+=" -Wno-error=stringop-overflow"
fi
quiet cmake -S "$src/ssl" -B "$src/ssl/build" "${cmake_args[@]}" \
  -DCMAKE_C_FLAGS="$ssl_flags" -DCMAKE_CXX_FLAGS="$ssl_flags"
quiet ninja -C "$src/ssl/build" ssl crypto

clone https://github.com/ebiggers/libdeflate "$DEFLATE_TAG" "$DEFLATE_SHA" \
  "$src/deflate"
quiet cmake -S "$src/deflate" -B "$src/deflate/build" "${cmake_args[@]}" \
  -DLIBDEFLATE_BUILD_SHARED_LIB=OFF -DLIBDEFLATE_BUILD_GZIP=OFF
quiet ninja -C "$src/deflate/build"

# One object with all of simdutf in it. It picks the vector code for the CPU
# at run time, so it needs no -march.
clone https://github.com/simdutf/simdutf "$SIMDUTF_TAG" "$SIMDUTF_SHA" \
  "$src/simdutf"
quiet "${CXX:-c++}" ${link_arch[@]+"${link_arch[@]}"} -O3 -DNDEBUG -std=c++17 \
  -fPIC -fvisibility=hidden -I"$src/simdutf/include" -I"$src/simdutf/src" \
  -c "$tool/dox_text.cpp" -o "$src/dox_text.o"

libs=("$src/ssl/build/libssl.a" "$src/ssl/build/libcrypto.a"
  "$src/deflate/build/libdeflate.a")
mkdir -p "$out"
if [ "$(uname)" = Darwin ]; then
  # One library. macOS binds a library's own calls inside it already (two
  # level names), so no -Bsymbolic is needed.
  clang++ ${link_arch[@]+"${link_arch[@]}"} -dynamiclib -o "$out/libdox_tls.dylib" \
    -Wl,-all_load "${libs[@]}" "$src/dox_text.o" \
    -install_name @rpath/libdox_tls.dylib -Wl,-dead_strip \
    -Wl,-headerpad_max_install_names # dart rewrites the install name
  strip -x "$out/libdox_tls.dylib"
  echo "$out/libdox_tls.dylib ($TAG, libdeflate $DEFLATE_TAG, simdutf $SIMDUTF_TAG)"
  exit 0
fi
# One library. -Bsymbolic: its own calls stay inside it, so an OpenSSL
# that another package loads in the same process can not take them over.
# -static-libstdc++ -static-libgcc: a `FROM scratch` image with only the
# Dart /runtime/ files has neither (tool/check_linux_lib.sh checks it).
g++ -shared -o "$out/libdox_tls.so" \
  -Wl,--whole-archive "${libs[@]}" -Wl,--no-whole-archive "$src/dox_text.o" \
  -static-libstdc++ -static-libgcc \
  -Wl,-Bsymbolic -Wl,-z,now -Wl,-z,relro -s -lpthread
echo "$out/libdox_tls.so ($TAG, libdeflate $DEFLATE_TAG, simdutf $SIMDUTF_TAG)"
