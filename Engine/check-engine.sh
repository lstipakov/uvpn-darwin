#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# Engine/check-engine.sh — prove the xcframeworks link and work
#
# Links Engine/check/engine-check.c against UvpnEngine.xcframework and
# OpenSSL.xcframework for every platform, as an app's target would, and
# runs the macOS one and the simulator one on a config it must take and
# one it must refuse.  The device link proves nothing is missing there.
# The simulator used is the booted one, else an iPhone one it boots and
# shuts down.
#
# Usage:  Engine/check-engine.sh OUT
#   OUT  build-engine.sh's output
#
# Copyright (C) 2026 Clavenza Srl
# Author: Antonio Quartulli <antonio@clavenza.it>

set -eu

[ $# -eq 1 ] || { echo "usage: $0 OUT" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
. "$here/versions.sh"
out=$(cd "$1" && pwd)
w="$out/check"
rm -rf "$w"
mkdir -p "$w"

# the xcframework's library for @platform: ios, ios-simulator or macos
slice_dir() {
    for d in "$out/$1"/*/; do
        case "$(basename "$d"):$2" in
        ios-*-simulator:ios-simulator | macos-*:macos) echo "$d"; return ;;
        ios-*-simulator:ios) ;;
        ios-*:ios) echo "$d"; return ;;
        esac
    done
    echo "$0: no $2 library in $1" >&2
    exit 1
}

# platform, SDK, arch, deployment target
link() {
    eng=$(slice_dir UvpnEngine.xcframework "$1")
    ssl=$(slice_dir OpenSSL.xcframework "$1")
    xcrun --sdk "$2" clang -arch "$3" "$4" -Wall -Wextra -Werror \
        -I"$eng/Headers" "$here/check/engine-check.c" \
        -L"$eng" -L"$ssl" -lUvpnEngine -lOpenSSL \
        -o "$w/engine-check-$1-$3"
    echo "check: $1 $3 links"
}

link ios           iphoneos        arm64  "-mios-version-min=$MIN_IOS"
link ios-simulator iphonesimulator arm64  "-mios-simulator-version-min=$MIN_IOS"
link ios-simulator iphonesimulator x86_64 "-mios-simulator-version-min=$MIN_IOS"
link macos         macosx          arm64  "-mmacosx-version-min=$MIN_MACOS"
link macos         macosx          x86_64 "-mmacosx-version-min=$MIN_MACOS"

# credentials as uvpn's tests make them; the system's openssl is LibreSSL
ossl=openssl
if command -v brew >/dev/null && [ -x "$(brew --prefix openssl@3 2>/dev/null)/bin/openssl" ]; then
    ossl="$(brew --prefix openssl@3)/bin/openssl"
fi
for n in A B; do
    "$ossl" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
        -keyout "$w/node$n.key" -out "$w/node$n.crt" -days 30 -nodes \
        -subj "/CN=uvpn-$n" 2>/dev/null
done
fp=$("$ossl" x509 -in "$w/nodeB.crt" -fingerprint -sha256 -noout | sed 's/.*=/SHA256:/')
"$ossl" rand -hex 256 | fold -w 32 |
    awk 'BEGIN { print "-----BEGIN OpenVPN Static key V1-----" }
               { print }
         END   { print "-----END OpenVPN Static key V1-----" }' > "$w/tc.key"

conf() {
    cat <<EOF
remote 192.0.2.1 1194
tls-crypt $w/tc.key
cert $w/nodeA.crt
key $1
peer-fingerprint $fp
EOF
}
conf "$w/nodeA.key" > "$w/good.conf"
conf "$w/tc.key" > "$w/bad.conf"

arch=$(uname -m)
"$w/engine-check-macos-$arch" "$w/good.conf" "$w/bad.conf"

if ! xcrun simctl list devices booted | grep -q Booted; then
    sim=$(xcrun simctl list devices available | grep -m1 -o 'iPhone[^(]*([0-9A-F-]*)' |
        sed 's/.*(\(.*\))/\1/')
    [ -n "$sim" ] || { echo "$0: no iPhone simulator: xcodebuild -downloadPlatform iOS" >&2; exit 1; }
    xcrun simctl boot "$sim"
    trap 'xcrun simctl shutdown "$sim"' EXIT
fi
xcrun simctl spawn booted "$w/engine-check-ios-simulator-$arch" \
    "$w/good.conf" "$w/bad.conf"
