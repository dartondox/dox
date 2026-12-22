#!/usr/bin/env bash
# For the tag of a package with a native library: puts the linux library of
# the GitHub release of the tag into the folder that the hook of the package
# takes first. Sets LIBRARY_PACKAGE, the folder of the package.
set -euo pipefail

case "$GITHUB_REF_NAME" in
  dox_http_server-v*) folder=packages/dox-http-server file=build/tls/libdox_tls.so ;;
  dox_http_client-v*) folder=packages/dox-http-client file=build/native/libdox_client.so ;;
  dox_convert-v*) folder=packages/dox-convert file=build/convert/libdox_convert.so ;;
  *) echo "error: $GITHUB_REF_NAME has no library" >&2; exit 1 ;;
esac
mkdir -p "$(dirname "$folder/$file")"
curl -fsSL --retry 3 -o "$folder/$file" \
  "https://github.com/dartondox/dox/releases/download/$GITHUB_REF_NAME/${GITHUB_REF_NAME%%-v*}-linux-x64.so"
echo "LIBRARY_PACKAGE=$folder" >> "$GITHUB_ENV"
