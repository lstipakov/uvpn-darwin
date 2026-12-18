#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# Engine/build-engine.sh — the engine, uvpn and libdco, as an xcframework
#
# Builds libdco's userspace data plane and uvpn's libuvpn from the
# submodules for each slice an app ships in: iOS devices (arm64), the iOS
# simulator (arm64, x86_64) and macOS (arm64, x86_64), against the OpenSSL
# build-openssl.sh made.  Each slice's engine is linked into one object in
# which only uvpn_* and ldco_* stay global: the engine's other names never
# meet the app's.  Then:
#
#   OUT/UvpnEngine.xcframework  the engine, with uvpn.h, libdco.h and a
#                               module map (import UvpnEngine)
#   OUT/OpenSSL.xcframework     libssl and libcrypto, which it links, with
#                               their headers, for a flavour's own C code
#
# Usage:  Engine/build-engine.sh OPENSSL OUT
#   OPENSSL  build-openssl.sh's output
# Needs Xcode, with the iOS SDK, meson, ninja and pkg-config.
#
# Copyright (C) 2026 Clavenza Srl
# Author: Antonio Quartulli <antonio@clavenza.it>

set -eu

[ $# -eq 2 ] || { echo "usage: $0 OPENSSL OUT" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
. "$here/versions.sh"
root=$(dirname "$here")
ssl=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
work="$out/work"
# the meson cross files quote paths with '
case "$root$ssl$work" in
*\'*) echo "$0: a path with a ' in it: $root, $ssl, $work" >&2; exit 1 ;;
esac
rm -rf "$work"
mkdir -p "$work"

[ -f "$root/external/uvpn/include/uvpn.h" ] && [ -f "$root/external/libdco/include/libdco.h" ] ||
    { echo "$0: no submodules (git submodule update --init)" >&2; exit 1; }

# The names left global in the engine
printf '_uvpn_*\n_ldco_*\n' > "$work/exports.txt"

# slice, SDK, arch, deployment target, meson subsystem
slice() {
    name=$1 sdk=$2 arch=$3 min=$4 sub=$5
    w="$work/$name"
    family=$arch
    [ "$arch" = arm64 ] && family=aarch64

    echo "engine $name: building"
    mkdir -p "$w"
    cat > "$w/cross.txt" <<EOF
[binaries]
c = ['xcrun', '--sdk', '$sdk', 'clang', '-arch', '$arch']
ar = ['xcrun', '--sdk', '$sdk', 'ar']
strip = ['xcrun', '--sdk', '$sdk', 'strip']
pkg-config = 'pkg-config'

[built-in options]
c_args = ['$min']
c_link_args = ['$min']

[properties]
pkg_config_libdir = ['$ssl/$name/lib/pkgconfig', '$w/libdco/meson-uninstalled']

[host_machine]
system = 'darwin'
subsystem = '$sub'
cpu_family = '$family'
cpu = '$arch'
endian = 'little'
EOF
    meson setup "$w/libdco" "$root/external/libdco" --cross-file "$w/cross.txt" \
        --buildtype=release -Ddefault_library=static >"$w/setup.log" 2>&1 ||
        { cat "$w/setup.log"; exit 1; }
    meson compile -C "$w/libdco" dco >"$w/build.log" 2>&1 ||
        { cat "$w/build.log"; exit 1; }
    meson setup "$w/uvpn" "$root/external/uvpn" --cross-file "$w/cross.txt" \
        --buildtype=release >"$w/setup.log" 2>&1 ||
        { cat "$w/setup.log"; exit 1; }
    meson compile -C "$w/uvpn" uvpn:static_library >"$w/build.log" 2>&1 ||
        { cat "$w/build.log"; exit 1; }

    # every object of both archives into one, then the names hidden
    for lib in libdco/libdco.a uvpn/libuvpn.a; do
        mkdir -p "$w/obj/${lib%%/*}"
        (cd "$w/obj/${lib%%/*}" && xcrun --sdk "$sdk" ar -x "$w/$lib")
    done
    xcrun --sdk "$sdk" ld -r -arch "$arch" -o "$w/engine.o" \
        -exported_symbols_list "$work/exports.txt" "$w"/obj/*/*.o
    leaked=$(xcrun --sdk "$sdk" nm -g -U "$w/engine.o" | awk 'NF == 3 { print $3 }' |
        grep -v '^_uvpn_\|^_ldco_' || true)
    [ -z "$leaked" ] || { echo "engine $name: global beyond the interface: $leaked" >&2; exit 1; }
    xcrun --sdk "$sdk" libtool -static -o "$w/libUvpnEngine.a" "$w/engine.o"
    # libssl and libcrypto share member names, harmlessly: keep the rest
    xcrun --sdk "$sdk" libtool -static -o "$w/libOpenSSL.a" \
        "$ssl/$name/lib/libssl.a" "$ssl/$name/lib/libcrypto.a" 2>"$w/libtool.log" ||
        { cat "$w/libtool.log" >&2; exit 1; }
    grep -v 'same member name' "$w/libtool.log" >&2 || true
}

slice ios-arm64      iphoneos        arm64  "-mios-version-min=$MIN_IOS"           ios
slice ios-sim-arm64  iphonesimulator arm64  "-mios-simulator-version-min=$MIN_IOS" ios-simulator
slice ios-sim-x86_64 iphonesimulator x86_64 "-mios-simulator-version-min=$MIN_IOS" ios-simulator
slice macos-arm64    macosx          arm64  "-mmacosx-version-min=$MIN_MACOS"       macos
slice macos-x86_64   macosx          x86_64 "-mmacosx-version-min=$MIN_MACOS"       macos

# one library per platform: the simulator's and macOS's two archs together
for lib in UvpnEngine OpenSSL; do
    mkdir -p "$work/ios/$lib" "$work/ios-sim/$lib" "$work/macos/$lib"
    cp "$work/ios-arm64/lib$lib.a" "$work/ios/$lib/lib$lib.a"
    lipo -create -output "$work/ios-sim/$lib/lib$lib.a" \
        "$work/ios-sim-arm64/lib$lib.a" "$work/ios-sim-x86_64/lib$lib.a"
    lipo -create -output "$work/macos/$lib/lib$lib.a" \
        "$work/macos-arm64/lib$lib.a" "$work/macos-x86_64/lib$lib.a"
done

headers="$work/include"
mkdir -p "$headers"
cp "$root/external/uvpn/include/uvpn.h" "$root/external/libdco/include/libdco.h" "$headers/"
cp "$here/module.modulemap" "$headers/"

rm -rf "$out/UvpnEngine.xcframework" "$out/OpenSSL.xcframework"
xcodebuild -create-xcframework \
    -library "$work/ios/UvpnEngine/libUvpnEngine.a" -headers "$headers" \
    -library "$work/ios-sim/UvpnEngine/libUvpnEngine.a" -headers "$headers" \
    -library "$work/macos/UvpnEngine/libUvpnEngine.a" -headers "$headers" \
    -output "$out/UvpnEngine.xcframework" >/dev/null
# OpenSSL's configuration.h differs by platform, not by arch
xcodebuild -create-xcframework \
    -library "$work/ios/OpenSSL/libOpenSSL.a" -headers "$ssl/ios-arm64/include" \
    -library "$work/ios-sim/OpenSSL/libOpenSSL.a" -headers "$ssl/ios-sim-arm64/include" \
    -library "$work/macos/OpenSSL/libOpenSSL.a" -headers "$ssl/macos-arm64/include" \
    -output "$out/OpenSSL.xcframework" >/dev/null
echo "engine: $out/UvpnEngine.xcframework, $out/OpenSSL.xcframework"
