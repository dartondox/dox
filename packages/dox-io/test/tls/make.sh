#!/usr/bin/env bash
# Makes the certificates of test/tls_test.dart and test/secure_test.dart. The
# keys are only for these tests. Needs OpenSSL 3.4 or later.
set -euo pipefail
cd "$(dirname "$0")"

# cert <name> <subject> <signer or ""> <not before> <not after> <extensions...>
cert() {
  local name=$1 subject=$2 signer=$3 from=$4 to=$5
  shift 5
  local args=() by=()
  for ext in "$@"; do args+=(-addext "$ext"); done
  if [ -n "$signer" ]; then by=(-CA "$signer.pem" -CAkey "$signer.key"); fi
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc \
    -subj "$subject" -not_before "$from" -not_after "$to" \
    ${by[@]+"${by[@]}"} "${args[@]}" -keyout "$name.key" -out "$name.pem" 2>/dev/null
}

now=20260101000000Z
end=21260101000000Z
leaf=(basicConstraints=critical,CA:FALSE extendedKeyUsage=serverAuth)
local=subjectAltName=DNS:localhost,IP:127.0.0.1,IP:::1
cert ca '/CN=dox ca' '' $now $end keyUsage=critical,keyCertSign
cert middle '/CN=dox middle' ca $now $end basicConstraints=critical,CA:TRUE \
  keyUsage=critical,keyCertSign
cert server /CN=server middle $now $end "${leaf[@]}" $local
cert wild /CN=wild ca $now $end "${leaf[@]}" 'subjectAltName=DNS:*.dox.test'
cert expired /CN=expired ca 20200101000000Z 20210101000000Z "${leaf[@]}" $local
cert future /CN=future ca 21200101000000Z $end "${leaf[@]}" $local
cert self /CN=self '' $now $end basicConstraints=critical,CA:FALSE $local
# no subjectAltName
cert plain /CN=localhost ca $now $end "${leaf[@]}"
cert client /CN=client ca $now $end basicConstraints=critical,CA:FALSE \
  extendedKeyUsage=clientAuth
# Signed by another authority that has the name of the first one. No key
# identifier: only the signature is wrong.
cert other '/CN=dox ca' '' $now $end keyUsage=critical,keyCertSign
cert forged /CN=server other $now $end "${leaf[@]}" $local \
  authorityKeyIdentifier=none
cat middle.pem >>server.pem
openssl pkcs12 -export -in server.pem -inkey server.key -passout pass:secret \
  -out server.p12
rm middle.pem middle.key ca.key other.pem other.key
