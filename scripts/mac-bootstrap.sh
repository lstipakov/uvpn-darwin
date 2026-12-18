#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# scripts/mac-bootstrap.sh — set a Mac up and build and test everything
#
# 1. installs what is missing from Homebrew: meson, ninja, pkgconf,
#    openssl@3, xcodegen
# 2. builds libdco and uvpn for this Mac, runs their unit tests and two
#    embedded engines in a mesh over 127.0.0.1 (scripts/mesh-test.sh):
#    the Command Line Tools are enough
# 3. checks Xcode, with the iOS platform, then builds the engine's
#    xcframeworks and checks them, on a simulator too
# 4. runs UvpnKit's tests, with a tunnel to step 2's embed-host
# 5. generates the Xcode project (Apps/project.yml) and builds the iOS and
#    macOS apps, unsigned
#
# Each step can run alone:  scripts/mac-bootstrap.sh [tools|native|engine|kit|apps]
# Output goes to build/ in the checkout.  Nothing needs root, and no
# Apple developer account is needed for any of it.
#
# Copyright (C) 2026 Clavenza Srl
# Author: Antonio Quartulli <antonio@clavenza.it>

set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
build="$root/build"
step=${1:-all}

say() { printf '\n== %s\n' "$*"; }
die() { printf 'mac-bootstrap: %s\n' "$*" >&2; exit 1; }

# an idle Mac sleeps, freezing builds and tests run over ssh: stay awake
# while this script runs
command -v caffeinate >/dev/null && caffeinate -i -w $$ &

tools() {
    say "tools"
    [ "$(uname -s)" = Darwin ] || die "not a Mac"
    xcrun --sdk macosx --show-sdk-version >/dev/null 2>&1 ||
        die "no developer tools: xcode-select --install"
    echo "macOS SDK $(xcrun --sdk macosx --show-sdk-version), $(xcode-select -p)"
    # a shell over ssh has not read the profile that puts brew on PATH
    if ! command -v brew >/dev/null; then
        for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
            [ -x "$b" ] && eval "$("$b" shellenv)" && break
        done
    fi
    command -v brew >/dev/null ||
        die "no Homebrew: see https://brew.sh"
    for f in meson ninja pkgconf openssl@3 xcodegen; do
        brew list --formula "$f" >/dev/null 2>&1 || brew install "$f"
    done
    [ -f "$root/external/uvpn/include/uvpn.h" ] ||
        git -C "$root" submodule update --init
}

xcode() {
    say "Xcode"
    xcodebuild -version >/dev/null 2>&1 ||
        die "no Xcode: install it from the App Store, then: sudo xcode-select -s /Applications/Xcode.app && sudo xcodebuild -runFirstLaunch"
    xcodebuild -version | head -1
    xcrun --sdk iphoneos --show-sdk-version >/dev/null 2>&1 ||
        die "no iOS SDK: xcodebuild -downloadPlatform iOS"
    echo "iOS SDK $(xcrun --sdk iphoneos --show-sdk-version)"
}

native() {
    say "libdco and uvpn for this Mac, unit tests"
    PKG_CONFIG_PATH="$(brew --prefix openssl@3)/lib/pkgconfig"
    export PKG_CONFIG_PATH
    rm -rf "$build/libdco" "$build/uvpn"
    meson setup "$build/libdco" "$root/external/libdco" --werror
    meson compile -C "$build/libdco"
    meson test -C "$build/libdco" --print-errorlogs
    PKG_CONFIG_PATH="$build/libdco/meson-uninstalled:$PKG_CONFIG_PATH" \
        meson setup "$build/uvpn" "$root/external/uvpn" --werror
    meson compile -C "$build/uvpn"
    meson test -C "$build/uvpn" --suite unit --print-errorlogs
    say "two embedded engines in a mesh over 127.0.0.1"
    "$root/scripts/mesh-test.sh" "$build/uvpn/embed-host" \
        "$(brew --prefix openssl@3)/bin/openssl" "$build/mesh"
}

engine() {
    say "the engine's xcframeworks"
    "$root/Engine/build-openssl.sh" "$build/openssl"
    "$root/Engine/build-engine.sh" "$build/openssl" "$build/engine"
    "$root/Engine/check-engine.sh" "$build/engine"
    say "ok: $build/engine/UvpnEngine.xcframework, $build/engine/OpenSSL.xcframework"
}

kit() {
    say "UvpnKit"
    [ -d "$build/engine/UvpnEngine.xcframework" ] ||
        die "no engine: scripts/mac-bootstrap.sh engine"
    # the tunnel test, against the embed-host of the native step
    if [ -x "$build/uvpn/embed-host" ]; then
        UVPN_EMBED_HOST="$build/uvpn/embed-host"
        export UVPN_EMBED_HOST
    fi
    (cd "$root" && swift test)
}

apps() {
    say "the apps, unsigned"
    [ -d "$build/engine/UvpnEngine.xcframework" ] ||
        die "no engine: scripts/mac-bootstrap.sh engine"
    xcodegen --spec "$root/Apps/project.yml"
    for t in "uvpn-ios:generic/platform=iOS Simulator" "uvpn-macos:platform=macOS"; do
        xcodebuild -project "$root/Apps/uvpn.xcodeproj" -scheme "${t%%:*}" \
            -destination "${t#*:}" -derivedDataPath "$build/apps" \
            CODE_SIGNING_ALLOWED=NO -quiet build
    done
    say "ok: $build/apps/Build/Products"
}

case $step in
tools) tools ;;
native) tools; native ;;
engine) tools; xcode; engine ;;
kit) tools; xcode; kit ;;
apps) tools; xcode; apps ;;
all) tools; native; xcode; engine; kit; apps ;;
*) die "usage: $0 [tools|native|engine|kit|apps]" ;;
esac
