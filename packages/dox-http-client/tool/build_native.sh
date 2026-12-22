#!/usr/bin/env bash
# Builds libdox_client: BoringSSL (TLS), zlib-ng (gzip), the decoder of
# google/brotli and tool/native/dox_client.cc in one shared library, for the
# Dart engine. Only the doxc_* functions are exported.
# The CI builds it once per CPU; users get the result from the release, they
# build nothing. tool/build_native.ps1 is the same for Windows.
#
# Needs Linux or macOS, git, cmake, ninja and a C/C++ compiler (no Go: the
# release of BoringSSL has the generated sources). Makes libdox_client.so on
# Linux and libdox_client.dylib on macOS.
#
# Usage: tool/build_native.sh [<out dir>]   (default build/native)
# On macOS, ARCH=x86_64 (or arm64) builds for that CPU instead of the host.
set -euo pipefail

# The releases, and the commits of their tags: a moved tag stops the build. A
# new tag: git ls-remote <repo> 'refs/tags/<tag>^{}'. Keep them the same as in
# tool/build_native.ps1, and run tool/third_party_notices.dart after a change.
SSL_TAG=0.20261105.0
SSL_SHA=3dc4b63808921e914a3fb1fa61869abc3938781b
ZLIB_TAG=2.3.3
ZLIB_SHA=12731092979c6d07f42da27da673a9f6c7b13586
BROTLI_TAG=v1.2.1
BROTLI_SHA=db24a98aed38a16de78cc05ca15cdd8dc2a0d92d

tool=$(cd "$(dirname "$0")" && pwd)
out=${1:-$tool/../build/native}
mkdir -p "$out"
out=$(cd "$out" && pwd)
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
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$2" "$1" "$4"
  got=$(git -C "$4" rev-parse HEAD)
  if [ "$got" != "$3" ]; then
    echo "error: tag $2 of $1 is $got, expected $3" >&2
    exit 1
  fi
}

# license <file> <name>: THIRD_PARTY_NOTICES has the copy in tool/native/licenses
license() {
  if ! cmp "$1" "$tool/native/licenses/$2"; then
    echo "error: the license of $2 changed: copy it and run tool/third_party_notices.dart" >&2
    exit 1
  fi
}

cmake_args=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON
  -DCMAKE_C_VISIBILITY_PRESET=hidden -DCMAKE_CXX_VISIBILITY_PRESET=hidden)
flags="-ffunction-sections -fdata-sections"
arch=()
if [ "$(uname)" = Darwin ]; then
  # the oldest macOS the library loads on (cmake and clang read it)
  export MACOSX_DEPLOYMENT_TARGET=11.0
  if [ -n "${ARCH:-}" ]; then
    cmake_args+=(-DCMAKE_OSX_ARCHITECTURES="$ARCH")
    # zlib-ng looks at the processor of the target
    cmake_args+=(-DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_SYSTEM_PROCESSOR="$ARCH")
    arch=(-arch "$ARCH")
  fi
fi

clone https://boringssl.googlesource.com/boringssl "$SSL_TAG" "$SSL_SHA" "$src/ssl"
license "$src/ssl/LICENSE" boringssl
license "$src/ssl/third_party/fiat/LICENSE" fiat
ssl_flags=$flags
if [ "$(uname)" = Linux ]; then
  # BoringSSL builds with -Werror. A new GCC gives a false stringop-overflow
  # warning in keccak.cc.inc; keep it a warning.
  ssl_flags+=" -Wno-error=stringop-overflow"
fi
quiet cmake -S "$src/ssl" -B "$src/ssl/build" "${cmake_args[@]}" \
  -DCMAKE_C_FLAGS="$ssl_flags" -DCMAKE_CXX_FLAGS="$ssl_flags"
quiet ninja -C "$src/ssl/build" ssl crypto

clone https://github.com/zlib-ng/zlib-ng "$ZLIB_TAG" "$ZLIB_SHA" "$src/zlib"
license "$src/zlib/LICENSE.md" zlib-ng
quiet cmake -S "$src/zlib" -B "$src/zlib/build" "${cmake_args[@]}" \
  -DCMAKE_C_FLAGS="$flags" -DBUILD_TESTING=OFF -DWITH_GZFILEOP=OFF
quiet ninja -C "$src/zlib/build"

clone https://github.com/google/brotli "$BROTLI_TAG" "$BROTLI_SHA" "$src/brotli"
license "$src/brotli/LICENSE" brotli
quiet cmake -S "$src/brotli" -B "$src/brotli/build" "${cmake_args[@]}" \
  -DCMAKE_C_FLAGS="$flags" -DBROTLI_DISABLE_TESTS=ON
quiet ninja -C "$src/brotli/build" brotlicommon brotlidec

quiet "${CXX:-c++}" ${arch[@]+"${arch[@]}"} -std=c++17 -O2 -fPIC -Wall -Wextra \
  -Werror -fvisibility=hidden -fno-exceptions -fno-rtti $flags \
  -I"$src/ssl/include" -I"$src/zlib/build" -I"$src/brotli/c/include" \
  -c "$tool/native/dox_client.cc" -o "$src/dox_client.o"

libs=("$src/ssl/build/libssl.a" "$src/ssl/build/libcrypto.a"
  "$src/zlib/build/libz-ng.a"
  "$src/brotli/build/libbrotlidec.a" "$src/brotli/build/libbrotlicommon.a")
if [ "$(uname)" = Darwin ]; then
  lib=$out/libdox_client.dylib
  # headerpad: dart rewrites the install name
  c++ ${arch[@]+"${arch[@]}"} -dynamiclib -o "$lib" "$src/dox_client.o" \
    "${libs[@]}" -install_name @rpath/libdox_client.dylib \
    -Wl,-exported_symbol,_doxc_* -Wl,-dead_strip -Wl,-headerpad_max_install_names
  strip -x "$lib"
  exported=$(nm -gU "$lib" | awk '{print $3}')
else
  lib=$out/libdox_client.so
  echo '{ global: doxc_*; local: *; };' >"$src/exports"
  # -static-libstdc++ -static-libgcc: a `FROM scratch` image with only the
  # Dart /runtime/ files has neither (tool/check_linux_lib.sh checks it)
  g++ -shared -o "$lib" "$src/dox_client.o" "${libs[@]}" \
    -Wl,--version-script="$src/exports" -Wl,--gc-sections \
    -static-libstdc++ -static-libgcc -Wl,-Bsymbolic -Wl,-z,now -Wl,-z,relro \
    -s -lpthread
  exported=$(nm -D --defined-only "$lib" | awk '{print $3}')
fi
# only our functions, so nothing in the process can mix with BoringSSL here
if grep -vE '^_?doxc_' <<<"$exported"; then
  echo "error: $lib exports the names above" >&2
  exit 1
fi
echo "$lib (BoringSSL $SSL_TAG, zlib-ng $ZLIB_TAG, brotli $BROTLI_TAG)"
