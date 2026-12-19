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

# some macOS versions print plutil's error on stdout
json() { v=$(plutil -extract "$1" raw -o - "$flavour/flavour.json" 2>/dev/null) || v=$2; echo "$v"; }

# read by Apps/project.yml
FLAVOUR_DIR=$flavour
FLAVOUR_PRODUCT=$(json product uvpn)
FLAVOUR_BUNDLE=$(json apple.bundle io.uvpn)
export FLAVOUR_DIR FLAVOUR_PRODUCT FLAVOUR_BUNDLE

xcodegen --spec "$root/Apps/project.yml"
for t in "uvpn-ios:generic/platform=iOS Simulator" "uvpn-macos:platform=macOS"; do
    xcodebuild -project "$root/Apps/uvpn.xcodeproj" -scheme "${t%%:*}" \
        -destination "${t#*:}" -derivedDataPath "$build/apps" \
        CODE_SIGNING_ALLOWED=NO -quiet build
done
echo "$FLAVOUR_PRODUCT ($FLAVOUR_BUNDLE): $build/apps/Build/Products"
