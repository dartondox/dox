#!/usr/bin/env bash
# CI only, for the test entry "core on dox_http_server": runs the dox-core
# suite on dox_http_server. dox_core does not depend on dox_http_server,
# so this adds it as a dev dependency (the workspace package) and points
# packages/dox-core/test/utils/ci_server.dart at DoxHttpServer.binder.
# Nothing of it is committed. Run from the repo root, before `pub get`.
set -euo pipefail

pubspec=packages/dox-core/pubspec.yaml
if ! grep -q '^  dox_http_server:' "$pubspec"; then
  # the first line of dev_dependencies
  awk '{ print } /^dev_dependencies:$/ { print "  dox_http_server: any" }' \
    "$pubspec" > "$pubspec.tmp"
  mv "$pubspec.tmp" "$pubspec"
fi
grep -q '^  dox_http_server: any' "$pubspec"

cat > packages/dox-core/test/utils/ci_server.dart <<'DART'
import 'package:dox_core/dox_core.dart';
import 'package:dox_http_server/dox_http_server.dart';

/// written by ci/use-dox-http-server.sh
// ignore: unnecessary_nullable_for_final_variable_declarations
const ServerAdapter? ciServer = DoxHttpServer.binder;
DART
echo "dox-core tests run on dox_http_server (DOX_TEST_SERVER=dox)"
