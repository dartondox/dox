#!/usr/bin/env bash
# Builds libdox_tls: BoringSSL (TLS), libdeflate (gzip) and
# tool/native/dox_tls.cc in one shared library, for all Dox packages. Only the
# dox_tls_* functions and the 3 functions of libdeflate that dox_http_server
# uses are exported.
# The CI (.github/workflows/io-native.yaml) builds it once per CPU; users get
# the result from the release, they build nothing. tool/build_tls.ps1 is the
# same for Windows.
#
# Needs Linux or macOS, git, cmake, ninja and a C/C++ compiler (no Go: the
# release of BoringSSL has the generated sources). Makes libdox_tls.so on
# Linux and libdox_tls.dylib on macOS.
#
# Usage: tool/build_tls.sh [<out dir>]   (default build/tls)
# On macOS, ARCH=x86_64 (or arm64) builds for that CPU instead of the host.
set -euo pipefail

# The releases, and the commits of their tags: a moved tag stops the build. A
# new tag: git ls-remote <repo> 'refs/tags/<tag>^{}'. Keep them the same as in
# tool/build_tls.ps1, and run tool/third_party_notices.dart after a change.
# https://boringssl.googlesource.com/boringssl/+refs
SSL_TAG=0.20261105.0
SSL_SHA=3dc4b63808921e914a3fb1fa61869abc3938781b
# https://github.com/ebiggers/libdeflate/tags
DEFLATE_TAG=v1.27
DEFLATE_SHA=d168ceba9e89e6db03f463dfb0b05e1cf5dd2cf3

tool=$(cd "$(dirname "$0")" && pwd)
out=${1:-$tool/../build/tls}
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

clone https://github.com/ebiggers/libdeflate "$DEFLATE_TAG" "$DEFLATE_SHA" \
  "$src/deflate"
license "$src/deflate/COPYING" libdeflate
quiet cmake -S "$src/deflate" -B "$src/deflate/build" "${cmake_args[@]}" \
  -DCMAKE_C_FLAGS="$flags" \
  -DLIBDEFLATE_BUILD_SHARED_LIB=OFF -DLIBDEFLATE_BUILD_GZIP=OFF
quiet ninja -C "$src/deflate/build"

quiet "${CXX:-c++}" ${arch[@]+"${arch[@]}"} -std=c++17 -O2 -fPIC -Wall -Wextra \
  -Werror -fvisibility=hidden -fno-exceptions -fno-rtti $flags \
  -I"$src/ssl/include" -c "$tool/native/dox_tls.cc" -o "$src/dox_tls.o"

libs=("$src/ssl/build/libssl.a" "$src/ssl/build/libcrypto.a"
  "$src/deflate/build/libdeflate.a")
# what lib/src/gzip.dart of dox_http_server uses
deflate=(libdeflate_alloc_compressor libdeflate_gzip_compress_bound
  libdeflate_gzip_compress)
if [ "$(uname)" = Darwin ]; then
  lib=$out/libdox_tls.dylib
  exports=(-Wl,-exported_symbol,_dox_tls_\*)
  for name in "${deflate[@]}"; do
    exports+=("-Wl,-u,_$name" "-Wl,-exported_symbol,_$name")
  done
  # headerpad: dart rewrites the install name. The frameworks: the check of
  # certificates by the system.
  quiet c++ ${arch[@]+"${arch[@]}"} -dynamiclib -o "$lib" "$src/dox_tls.o" \
    "${libs[@]}" -framework Security -framework CoreFoundation \
    -install_name @rpath/libdox_tls.dylib "${exports[@]}" \
    -Wl,-dead_strip -Wl,-headerpad_max_install_names
  strip -x "$lib"
  exported=$(nm -gU "$lib" | awk '{print $3}')
else
  lib=$out/libdox_tls.so
  exports=()
  names='dox_tls_*;'
  for name in "${deflate[@]}"; do
    exports+=("-Wl,-u,$name")
    names+=" $name;"
  done
  echo "{ global: $names local: *; };" >"$src/exports"
  # -static-libstdc++ -static-libgcc: a `FROM scratch` image with only the
  # Dart /runtime/ files has neither (tool/check_linux_lib.sh checks it)
  quiet g++ -shared -o "$lib" "$src/dox_tls.o" "${libs[@]}" "${exports[@]}" \
    -Wl,--version-script="$src/exports" -Wl,--gc-sections \
    -static-libstdc++ -static-libgcc -Wl,-Bsymbolic -Wl,-z,now -Wl,-z,relro \
    -s -lpthread
  exported=$(nm -D --defined-only "$lib" | awk '{print $3}')
fi
# only these, so nothing in the process can mix with the BoringSSL here
if grep -vE '^_?(dox_tls_|libdeflate_)' <<<"$exported"; then
  echo "error: $lib exports the names above" >&2
  exit 1
fi
echo "$lib (BoringSSL $SSL_TAG, libdeflate $DEFLATE_TAG)"
