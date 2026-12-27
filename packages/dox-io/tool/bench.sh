#!/bin/sh
# Linux only: tool/bench.dart for dart:io and dox_io, one after the other.
# The server has the CPUs of $SERVER_CPUS, the load those of $LOAD_CPUS.
#
#   tool/bench.sh server    the server changes, the load is always dox_io
#   tool/bench.sh client    the client changes, the server is always dox_io
set -eu
cd "$(dirname "$0")/.."
side=${1:-server}
seconds=${SECONDS_EACH:-5}
port=${PORT:-9099}
bin=$(mktemp -d)
trap 'rm -rf "$bin"' EXIT
dart compile exe tool/bench.dart -o "$bin/bench" >/dev/null

run() { # <kind> <case> <connections>
  server=dox client=dox isolates=4
  if [ "$side" = server ]; then server=$1; else client=$1 isolates=1; fi
  taskset -c "${SERVER_CPUS:-0-1}" "$bin/bench" server "$server" "$port" &
  pid=$!
  sleep 0.5
  result=$(taskset -c "${LOAD_CPUS:-2-7}" "$bin/bench" client "$client" \
    "$port" "$2" "$3" "$seconds" "$isolates")
  memory=$(awk '/VmHWM/ { print int($2 / 1024) " MB" }' "/proc/$pid/status")
  kill "$pid"
  wait "$pid" 2>/dev/null || true
  echo "$1  $result  (server memory $memory)"
  sleep "${REST:-1}"
}

for kind in ${KINDS:-io dox dox io}; do
  for case in ${CASES:-echo:1 echo:64 echo:512 download:4 upload:4 connect:16}; do
    run "$kind" "${case%:*}" "${case#*:}"
  done
done
