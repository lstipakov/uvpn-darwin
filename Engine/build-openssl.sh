#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# Engine/build-openssl.sh — OpenSSL for every slice the engine ships in
#
# A static OpenSSL 3.5 (the LTS line, with ML-KEM and ML-DSA) for iOS
# devices (arm64), the iOS simulator (arm64, x86_64) and macOS (arm64,
# x86_64), each in OUT/<slice>/: include/, lib/libcrypto.a, lib/libssl.a
# and lib/pkgconfig/.  A slice already in OUT is kept, so OUT can be a
# cache.
#
# Usage:  Engine/build-openssl.sh OUT
# Needs Xcode, with the iOS SDK, and curl.
#
# Copyright (C) 2026 Clavenza Srl
# Author: Antonio Quartulli <antonio@clavenza.it>

set -eu

VERSION=3.5.10
SHA256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03

[ $# -eq 1 ] || { echo "usage: $0 OUT" >&2; exit 2; }
. "$(dirname "$0")/versions.sh"
mkdir -p "$1"
out=$(cd "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

tarball="$work/openssl-$VERSION.tar.gz"
curl -sSfL -o "$tarball" \
    "https://github.com/openssl/openssl/releases/download/openssl-$VERSION/openssl-$VERSION.tar.gz"
echo "$SHA256  $tarball" | shasum -a 256 -c - >/dev/null

# slice, OpenSSL target, deployment target
build() {
    slice=$1 target=$2 min=$3

    if [ -f "$out/$slice/lib/libcrypto.a" ] && [ -f "$out/$slice/lib/libssl.a" ]; then
        echo "openssl $VERSION $slice: kept"
        return
    fi
    echo "openssl $VERSION $slice: building ($target)"
    rm -rf "$work/src" "${out:?}/$slice"
    mkdir "$work/src"
    tar -xzf "$tarball" -C "$work/src" --strip-components 1
    (
        cd "$work/src"
        # no-module: the providers in libcrypto, none to load at run time;
        # and none of what uvpn does not use (TLS 1.3, AES-GCM, ChaCha20,
        # EC, ML-KEM, ML-DSA all stay)
        ./Configure "$target" "$min" no-shared no-module no-tests \
            no-apps no-docs no-legacy no-ssl3 no-comp no-engine no-dso \
            no-ui-console --prefix="$out/$slice" --libdir=lib >/dev/null
        make -j"$(sysctl -n hw.ncpu)" build_libs >/dev/null
        make install_dev >/dev/null
    )
}

build ios-arm64      ios64-xcrun               "-mios-version-min=$MIN_IOS"
build ios-sim-arm64  iossimulator-arm64-xcrun  "-mios-simulator-version-min=$MIN_IOS"
build ios-sim-x86_64 iossimulator-x86_64-xcrun "-mios-simulator-version-min=$MIN_IOS"
build macos-arm64    darwin64-arm64-cc         "-mmacosx-version-min=$MIN_MACOS"
build macos-x86_64   darwin64-x86_64-cc        "-mmacosx-version-min=$MIN_MACOS"
