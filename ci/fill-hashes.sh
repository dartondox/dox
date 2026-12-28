#!/usr/bin/env bash
# For the tag of a package with a native library: writes the hashes of the
# libraries of its GitHub release into the hook/build.dart of the package.
set -euo pipefail

package=${GITHUB_REF_NAME%%-v*}
cd "packages/${package//_/-}"
dart ../dox-io/tool/native_hashes.dart "$GITHUB_REF_NAME"
