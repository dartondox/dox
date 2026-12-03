#!/usr/bin/env bash
# The Autobahn test suite (fuzzingclient) against a Dox app with a
# WebSocket echo route (packages/dox-core/tool/autobahn_server.dart).
# All cases run except 12 and 13 (compression: the server never agrees to
# permessage-deflate). ci/autobahn/check.py fails on any case that did not
# pass. Needs docker and the workspace after `dart pub get`.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
image=crossbario/autobahn-testsuite@sha256:519915fb568b04c9383f70a1c405ae3ff44ab9e35835b085239c258b6fac3074
out=$(mktemp -d)
cp "$root/ci/autobahn/fuzzingclient.json" "$out/"
log="$out/server.log"
cd "$root/packages/dox-core"
dart run tool/autobahn_server.dart 9001 > "$log" 2>&1 &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
for _ in $(seq 120); do
  grep -q listening "$log" && break
  if ! kill -0 $server 2>/dev/null; then cat "$log"; exit 1; fi
  sleep 1
done
grep -q listening "$log" || { cat "$log"; exit 1; }
docker run --rm --network host -v "$out:/ab" "$image" \
  wstest -m fuzzingclient -s /ab/fuzzingclient.json
python3 "$root/ci/autobahn/check.py" "$out/reports/index.json"
