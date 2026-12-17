#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# scripts/mesh-test.sh — two embedded engines in a mesh over 127.0.0.1
#
# Runs uvpn's embed-host twice, as nodes A (10.97.0.1, udp 11941) and B
# (10.97.0.2, udp 11942): each embeds the engine as a NetworkExtension
# provider would, over libdco's packet interface, with no tun and no
# root.  A dials B; each pings the other through the tunnel, answers the
# other's pings, reloads, stops and starts again.  Both must end in PASS.
#
# Usage:  scripts/mesh-test.sh EMBED_HOST OPENSSL WORKDIR
#   EMBED_HOST  uvpn's build/embed-host
#   OPENSSL     an OpenSSL 3 command line tool, to make the credentials
#
# Copyright (C) 2026 Clavenza Srl
# Author: Antonio Quartulli <antonio@clavenza.it>

set -eu

[ $# -eq 3 ] || { echo "usage: $0 EMBED_HOST OPENSSL WORKDIR" >&2; exit 2; }
host=$1 ossl=$2 w=$3
rm -rf "$w"
mkdir -p "$w"

for n in A B; do
    "$ossl" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
        -keyout "$w/node$n.key" -out "$w/node$n.crt" -days 30 -nodes \
        -subj "/CN=uvpn-$n" 2>/dev/null
    "$ossl" x509 -in "$w/node$n.crt" -fingerprint -sha256 -noout |
        sed 's/.*=/SHA256:/' > "$w/node$n.fp"
done
"$ossl" rand -hex 256 | fold -w 32 |
    awk 'BEGIN { print "-----BEGIN OpenVPN Static key V1-----" }
               { print }
         END   { print "-----END OpenVPN Static key V1-----" }' > "$w/tc.key"
chmod 600 "$w"/*.key

# node, address, port, peer, peer's port to dial or empty
conf() {
    cat <<EOF
port $3
ifconfig $2
tls-crypt $w/tc.key
cert $w/node$1.crt
key $w/node$1.key
keepalive 2 10
reneg-sec 0
<peer>
name node-$4
peer-fingerprint $(cat "$w/node$4.fp")
${5:+remote 127.0.0.1 $5}
</peer>
EOF
}
conf A 10.97.0.1 11941 B 11942 > "$w/A.conf"
conf B 10.97.0.2 11942 A "" > "$w/B.conf"

"$host" "$w/B.conf" 10.97.0.1 3 > "$w/B.log" 2>&1 &
bpid=$!
sleep 1
"$host" "$w/A.conf" 10.97.0.2 3 > "$w/A.log" 2>&1 &
apid=$!
arc=0 brc=0
wait $apid || arc=$?
wait $bpid || brc=$?

for n in A B; do
    echo "node $n: $(grep -E '^embed-host: (PASS|ping|answered|stopped)' "$w/$n.log" |
        sed 's/^embed-host: //' | paste -sd ';' -)"
done
[ $arc -eq 0 ] && [ $brc -eq 0 ] || {
    echo "mesh-test: failed (A $arc, B $brc); logs in $w" >&2
    exit 1
}
echo "mesh-test: PASS"
