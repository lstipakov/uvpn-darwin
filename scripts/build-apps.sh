#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# Build the iOS and macOS apps, unsigned, of a flavour: a folder with its
# flavour.json (uvpn's docs/GUI-CONTRACT.md section 5), its assets and,
# in managed mode, its provider's Swift sources.
#
#   scripts/build-apps.sh [FLAVOUR] [BUILD]
#
# FLAVOUR defaults to flavour/uvpn, BUILD to build.  The engine must be
# built first (scripts/mac-bootstrap.sh engine).
#
# Copyright (C) 2026 Clavenza Srl
# Author: Antonio Quartulli <antonio@clavenza.it>

set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
flavour=$(cd "${1:-$root/flavour/uvpn}" && pwd)
build=${2:-$root/build}

die() { echo "build-apps: $*" >&2; exit 1; }
# some macOS versions print plutil's error on stdout
json() { v=$(plutil -extract "$1" raw -o - "$flavour/flavour.json" 2>/dev/null) || v=$2; echo "$v"; }

# read by Apps/project.yml
FLAVOUR_DIR=$flavour
FLAVOUR_PRODUCT=$(json product uvpn)
FLAVOUR_BUNDLE=$(json apple.bundle io.uvpn)
native=$(json apple.native "")
# kept out of the app's own sources
FLAVOUR_NATIVE=${native:-native}
export FLAVOUR_DIR FLAVOUR_PRODUCT FLAVOUR_BUNDLE FLAVOUR_NATIVE

if [ -n "$native" ]; then
    case $native in */* | .*) die "apple.native: a folder of the flavour's, not $native" ;; esac
    [ -f "$flavour/$native/module.modulemap" ] ||
        die "apple.native: $native is no folder with a module.modulemap"
fi
mode=$(json mode vanilla)

# Apps/project.yml's include: what this flavour adds to the app of
# platform $1 (iOS, macOS)
app() {
    t=uvpn-$(echo "$1" | tr A-Z a-z)
    if [ "$mode" = managed ] && [ "$1" = macOS ]; then
        cat <<EOF
  $t:
    entitlements:
      properties:
        # the provider runs in the app: its controller, a sign-in's
        # redirect to 127.0.0.1, and its session in the Keychain
        com.apple.security.network.client: true
        com.apple.security.network.server: true
        keychain-access-groups: ["\$(AppIdentifierPrefix)\$(PRODUCT_BUNDLE_IDENTIFIER)"]
EOF
        [ -z "$native" ] || native_of "$1" "$t" written
    elif [ -n "$native" ]; then
        native_of "$1" "$t"
    fi
}

# the flavour's C code, with the engine's OpenSSL, for $1's app $2 ($3:
# the app's key is written already)
native_of() {
    [ -n "${3:-}" ] || echo "  $2:"
    cat <<EOF
    dependencies:
      - target: $2-native
      - framework: "$root/build/engine/OpenSSL.xcframework"
        embed: false
    settings:
      base:
        SWIFT_INCLUDE_PATHS: "\$(inherited) \"$flavour/$native\""
  $2-native:
    type: library.static
    platform: $1
    sources:
      - path: "$flavour/$native"
        excludes: ["*.xcconfig", "module.modulemap"]
    dependencies:
      - framework: "$root/build/engine/OpenSSL.xcframework"
        embed: false
        link: false
EOF
    [ -f "$flavour/$native/native.xcconfig" ] || return 0
    cat <<EOF
    configFiles:
      Debug: "$flavour/$native/native.xcconfig"
      Release: "$flavour/$native/native.xcconfig"
EOF
}

mkdir -p "$root/Apps/Generated"
{
    echo "# written by scripts/build-apps.sh for $flavour"
    if [ "$mode" = managed ] || [ -n "$native" ]; then
        echo "targets:"
        app iOS
        app macOS
    else
        echo "{}"
    fi
} > "$root/Apps/Generated/flavour.yml"

xcodegen --spec "$root/Apps/project.yml"
for t in "uvpn-ios:generic/platform=iOS Simulator" "uvpn-macos:platform=macOS"; do
    xcodebuild -project "$root/Apps/uvpn.xcodeproj" -scheme "${t%%:*}" \
        -destination "${t#*:}" -derivedDataPath "$build/apps" \
        CODE_SIGNING_ALLOWED=NO -quiet build
done
echo "$FLAVOUR_PRODUCT ($FLAVOUR_BUNDLE): $build/apps/Build/Products"
