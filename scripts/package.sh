#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# Builds uvpn.app (Release) and packs it as a disk image and an installer
# package:  scripts/package.sh [out-dir]   (default: dist)
#
# Unsigned unless SIGN_APP (a "Developer ID Application: …" identity) and
# SIGN_PKG (a "Developer ID Installer: …" identity) are set; notarizing
# comes with them, later.
#
# Copyright (C) 2026 Clavenza Srl
# Author: Lev Stipakov <lev@lestisoftware.fi>

set -eu
cd "$(dirname "$0")/.."
out=${1:-dist}
build=build/release

xcodegen generate --quiet
xcodebuild -project UVPN.xcodeproj -scheme UVPN -configuration Release \
	-derivedDataPath "$build" -destination 'generic/platform=macOS' \
	ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" ${SIGN_APP:+CODE_SIGN_IDENTITY="$SIGN_APP"} \
	-quiet build
app="$build/Build/Products/Release/uvpn.app"
test -d "$app" || { echo "no $app: the build failed" >&2; exit 1; }
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")

rm -rf "$out"
mkdir -p "$out"

# the disk image: the app, and a link to drag it to
stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname "uvpn $version" -srcfolder "$stage" -fs HFS+ -format UDZO "$out/uvpn-$version.dmg"
rm -rf "$stage"

# the installer: the app into /Applications
root=$(mktemp -d)
mkdir -p "$root/Applications"
cp -R "$app" "$root/Applications/"
pkgbuild --quiet --root "$root" --identifier net.microvpn.uvpn --version "$version" \
	--install-location / "$out/uvpn-component.pkg"
productbuild --quiet --package "$out/uvpn-component.pkg" ${SIGN_PKG:+--sign "$SIGN_PKG"} "$out/uvpn-$version.pkg"
rm -rf "$root" "$out/uvpn-component.pkg"

(cd "$out" && shasum -a 256 uvpn-* > SHA256SUMS)
ls -l "$out"
