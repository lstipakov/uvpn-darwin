#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# scripts/mesh-sim.sh — a uvpn mesh of iOS simulators and this Mac
#
# Node 0 runs on this Mac, nodes 1 to N each in an iOS simulator of its
# own: UvpnKit's mesh-node test (Tests/UvpnKitTests/MeshNodeTests.swift),
# each a process with its own engine.  Every node is a <peer> of every
# other, over 127.0.0.1 (node i on udp 12000+i, the lower of two dials),
# and pings each of them through the tunnel.  A simulator runs no packet
# tunnel extension: the engine runs in the test's process, its packets
# in and out of the test.
#
# Usage:  scripts/mesh-sim.sh [N]     N simulators, 4 by default
# Needs:  scripts/mac-bootstrap.sh engine.  Output in build/mesh-sim/.
#
# Copyright (C) 2026 Clavenza Srl
# Author: Antonio Quartulli <antonio@clavenza.it>

set -eu

n=${1:-4}
root=$(cd "$(dirname "$0")/.." && pwd)
build="$root/build"
total=$((n + 1))
die() { printf 'mesh-sim: %s\n' "$*" >&2; exit 1; }

[ "$n" -ge 1 ] && [ "$n" -le 32 ] || die "1 to 32 simulators"
[ -d "$build/engine/UvpnEngine.xcframework" ] ||
    die "no engine: scripts/mac-bootstrap.sh engine"
if ! command -v brew >/dev/null; then
    for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        [ -x "$b" ] && eval "$("$b" shellenv)" && break
    done
fi
ossl="$(brew --prefix openssl@3)/bin/openssl"
[ -x "$ossl" ] || die "no openssl@3: scripts/mac-bootstrap.sh tools"

# an idle Mac sleeps, and the run with it
command -v caffeinate >/dev/null && caffeinate -i -w $$ &

run="$build/mesh-sim/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$run"
echo "== $total nodes, in $run"

# the credentials and every node's config
i=0
while [ $i -lt $total ]; do
    "$ossl" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
        -keyout "$run/node$i.key" -out "$run/node$i.crt" -days 1 -nodes \
        -subj "/CN=uvpn-mesh-$i" 2>/dev/null
    "$ossl" x509 -in "$run/node$i.crt" -fingerprint -sha256 -noout |
        sed 's/.*=/SHA256:/' > "$run/node$i.fp"
    i=$((i + 1))
done
"$ossl" rand -hex 256 | fold -w 32 |
    awk 'BEGIN { print "-----BEGIN OpenVPN Static key V1-----" }
               { print }
         END   { print "-----END OpenVPN Static key V1-----" }' > "$run/tc.key"
chmod 600 "$run"/*.key
i=0
while [ $i -lt $total ]; do
    {
        printf 'port %d\nifconfig 10.99.0.%d\n' $((12000 + i)) $((i + 1))
        printf 'tls-crypt %s\ncert %s\nkey %s\n' "$run/tc.key" "$run/node$i.crt" "$run/node$i.key"
        printf 'keepalive 2 10\nreneg-sec 0\n'
        j=0
        while [ $j -lt $total ]; do
            if [ $j -ne $i ]; then
                printf '<peer>\nname node-%d\npeer-fingerprint %s\n' $j "$(cat "$run/node$j.fp")"
                [ $i -lt $j ] && printf 'remote 127.0.0.1 %d\n' $((12000 + j))
                printf '</peer>\n'
            fi
            j=$((j + 1))
        done
    } > "$run/node$i.conf"
    i=$((i + 1))
done

# the simulators, gone again at the end
rt=$(xcrun simctl list runtimes | awk '/SimRuntime\.iOS-/ { r = $NF } END { print r }')
dt=$(xcrun simctl list devicetypes | awk -F'[()]' '/^iPhone/ { print $2; exit }')
[ -n "$rt" ] && [ -n "$dt" ] || die "no iOS simulator runtime: xcodebuild -downloadPlatform iOS"
sims="" pids=""
cleanup() {
    for p in $pids; do kill "$p" 2>/dev/null || true; done
    for u in $sims; do
        xcrun simctl shutdown "$u" 2>/dev/null || true
        xcrun simctl delete "$u" 2>/dev/null || true
    done
}
trap cleanup EXIT
trap 'exit 1' INT TERM
i=1
while [ $i -le "$n" ]; do
    sims="$sims $(xcrun simctl create "uvpn-mesh-$i" "$dt" "$rt")"
    i=$((i + 1))
done
for u in $sims; do xcrun simctl boot "$u"; done
for u in $sims; do xcrun simctl bootstatus "$u" -b >/dev/null; done
echo "== $n simulators: $dt, $rt"

echo "== build"
dd="$build/mesh-sim/derived"
xcodebuild build-for-testing -quiet -scheme UvpnKit-Package \
    -destination "generic/platform=iOS Simulator" -derivedDataPath "$dd"
(cd "$root" && swift build --build-tests -q)

echo "== run"
i=1
for u in $sims; do
    # a copy each (a clone on APFS): xcodebuild runs do not share one
    cp -cR "$dd" "$run/derived-$i"
    TEST_RUNNER_UVPN_MESH_DIR="$run" TEST_RUNNER_UVPN_MESH_NODE=$i \
    TEST_RUNNER_UVPN_MESH_NODES=$total \
        xcodebuild test-without-building -scheme UvpnKit-Package \
        -destination "id=$u" -derivedDataPath "$run/derived-$i" \
        -only-testing:'UvpnKitTests/MeshNode/meshNode()' \
        > "$run/xcodebuild-$i.log" 2>&1 &
    pids="$pids $!"
    i=$((i + 1))
done
(cd "$root" && UVPN_MESH_DIR="$run" UVPN_MESH_NODE=0 UVPN_MESH_NODES=$total \
    swift test --skip-build --filter 'MeshNode' > "$run/swift-test.log" 2>&1) &
pids="$pids $!"

# every node pinged, or 3 minutes; then all stop
t=0
while [ "$(find "$run" -name 'pinged-*' | wc -l)" -lt $total ] && [ $t -lt 180 ]; do
    sleep 1
    t=$((t + 1))
done
touch "$run/stop"
for p in $pids; do wait "$p" || true; done
pids=""

echo "== results"
ok=1
i=0
while [ $i -lt $total ]; do
    where="sim $i"
    [ $i -eq 0 ] && where="mac  "
    if [ -f "$run/result-$i" ]; then
        echo "node $i ($where): $(paste -sd ' ' - < "$run/result-$i")"
        grep -q '^exit=0$' "$run/result-$i" || ok=0
        # a line for every other node: routed, answered at least 3 times
        awk -v want=$((total - 1)) '/answered=/ { split($2, a, "="); n++; if (a[2] < 3 || $3 != "route=1") bad = 1 }
            END { exit bad || n != want }' "$run/result-$i" || ok=0
    else
        echo "node $i ($where): no result"
        ok=0
    fi
    i=$((i + 1))
done
rm -rf "$run"/derived-*
[ $ok -eq 1 ] || die "FAIL; logs in $run"
echo "mesh-sim: PASS ($total nodes, every pair both ways)"
