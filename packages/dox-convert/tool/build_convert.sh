#!/usr/bin/env bash
# Builds libdox_convert: the text functions of tool/dox_text.cpp (simdutf) in
# one shared library.
# The release CI (.github/workflows/convert-native.yaml) runs it once per
# CPU; users get the result from the release, they build nothing.
#
# Needs Linux or macOS, git and a C++ compiler. Makes libdox_convert.so on
# Linux and libdox_convert.dylib on macOS.
#
# Usage: tool/build_convert.sh <out dir>
# On macOS, ARCH=x86_64 (or arm64) builds for that CPU instead of the host.
set -euo pipefail

# a simdutf release (https://github.com/simdutf/simdutf/tags) and the commit
# of the tag: a moved tag stops the build. A new tag:
# git ls-remote <repo> 'refs/tags/<tag>^{}'
TAG=v9.6.0
SHA=63c6779587cefaf043442fb248c594b71557336c

tool=$(cd "$(dirname "$0")" && pwd)
mkdir -p "${1:-build/convert}"
out=$(cd "${1:-build/convert}" && pwd)
src=$(mktemp -d)
trap 'rm -rf "$src"' EXIT

git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$TAG" \
  https://github.com/simdutf/simdutf "$src/simdutf"
got=$(git -C "$src/simdutf" rev-parse HEAD)
if [ "$got" != "$SHA" ]; then
  echo "error: tag $TAG of simdutf is $got, expected $SHA" >&2
  exit 1
fi

# One file with all of simdutf in it. It picks the vector code for the CPU at
# run time, so it needs no -march.
flags=(-O3 -DNDEBUG -std=c++17 -fPIC -fvisibility=hidden
  -I"$src/simdutf/include" -I"$src/simdutf/src" "$tool/dox_text.cpp")
if [ "$(uname)" = Darwin ]; then
  # the oldest macOS the library loads on
  export MACOSX_DEPLOYMENT_TARGET=11.0
  if [ -n "${ARCH:-}" ]; then flags+=(-arch "$ARCH"); fi
  clang++ -dynamiclib -o "$out/libdox_convert.dylib" "${flags[@]}" \
    -install_name @rpath/libdox_convert.dylib -Wl,-dead_strip \
    -Wl,-headerpad_max_install_names # dart rewrites the install name
  strip -x "$out/libdox_convert.dylib"
  echo "$out/libdox_convert.dylib (simdutf $TAG)"
  exit 0
fi
# -static-libstdc++ -static-libgcc: a `FROM scratch` image with only the
# Dart /runtime/ files has neither (tool/check_linux_lib.sh of dox_http_server checks it).
"${CXX:-g++}" -shared -o "$out/libdox_convert.so" "${flags[@]}" \
  -static-libstdc++ -static-libgcc \
  -Wl,-Bsymbolic -Wl,-z,now -Wl,-z,relro -s
echo "$out/libdox_convert.so (simdutf $TAG)"
