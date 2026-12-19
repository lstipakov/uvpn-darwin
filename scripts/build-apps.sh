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
agent=$(json apple.agent false)
if [ "$agent" = true ]; then
    [ "$mode" = managed ] || die "apple.agent: for managed mode only"
    [ -d "$flavour/apple" ] || die "apple.agent: the agent hosts the flavour's provider, apple/: there is none"
fi

# Apps/project.yml's include: what this flavour adds to the app of
# platform $1 (iOS, macOS).  XcodeGen merges it into the template's
# targets, lists appended (sources, dependencies), so each key is written
# once per target.  With apple.agent the macOS app is the agent's client:
# the flavour's code is the agent's, none of it the app's.
app() {
    t=uvpn-$(echo "$1" | tr A-Z a-z)
    if [ "$agent" = true ] && [ "$1" = macOS ]; then
        agent_app "$t"
        agent "$t"
        return
    fi
    [ -d "$flavour/apple" ] || [ -n "$native" ] || { [ "$mode" = managed ] && [ "$1" = macOS ]; } || return 0
    echo "  $t:"
    # the flavour's Swift: its provider, in managed mode
    if [ -d "$flavour/apple" ]; then
        cat <<EOF
    sources:
      - path: "$flavour/apple"
        group: Flavour
EOF
    fi
    if [ "$mode" = managed ] && [ "$1" = macOS ]; then
        cat <<EOF
    entitlements:
      properties:
        # the provider runs in the app: its controller, a sign-in's
        # redirect to 127.0.0.1, and its session in the Keychain
        com.apple.security.network.client: true
        com.apple.security.network.server: true
        keychain-access-groups: ["\$(AppIdentifierPrefix)\$(PRODUCT_BUNDLE_IDENTIFIER)"]
EOF
    fi
    [ -n "$native" ] || return 0
    echo "    dependencies:"
    native_dependencies "$t"
    echo "    settings:"
    echo "      base:"
    native_include
    native_target "$1" "$t"
}

# macOS's agent, for the app $1: the agent in the app's Contents/MacOS,
# its launchd property list, its Mach service the app group's
# (docs/MAC.md).  agent_app writes the app's keys, agent the agent's
# target: the flavour's provider and its native code.
agent_app() {
    cat <<EOF
  $1:
    dependencies:
      - target: $1-agent
        embed: true
        codeSign: true
        copy:
          destination: executables
    settings:
      base:
        # the agent trusts the app's signature: nothing loaded into it
        ENABLE_HARDENED_RUNTIME: YES
    postBuildScripts:
      - name: The agent's launchd property list
        inputFiles: ["\$(TARGET_BUILD_DIR)/\$(INFOPLIST_PATH)"]
        outputFiles: ["\$(TARGET_BUILD_DIR)/\$(CONTENTS_FOLDER_PATH)/Library/LaunchAgents/\$(PRODUCT_BUNDLE_IDENTIFIER).agent.plist"]
        script: |
EOF
    sed 's/^/          /' <<'EOF'
set -eu
b=/usr/libexec/PlistBuddy
group=$($b -c 'Print :UvpnAppGroup' "$TARGET_BUILD_DIR/$INFOPLIST_PATH")
dir=$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Library/LaunchAgents
p=$dir/$PRODUCT_BUNDLE_IDENTIFIER.agent.plist
mkdir -p "$dir"
rm -f "$p"
$b -c "Add :Label string $PRODUCT_BUNDLE_IDENTIFIER.agent" \
   -c "Add :BundleProgram string Contents/MacOS/uvpn-agent" \
   -c "Add :AssociatedBundleIdentifiers array" \
   -c "Add :AssociatedBundleIdentifiers:0 string $PRODUCT_BUNDLE_IDENTIFIER" \
   -c "Add :MachServices dict" \
   -c "Add :MachServices:$group.agent bool true" \
   -c "Add :RunAtLoad bool true" \
   -c "Add :KeepAlive dict" \
   -c "Add :KeepAlive:SuccessfulExit bool false" "$p"
EOF
}
agent() {
    cat <<EOF
  $1-agent:
    type: tool
    platform: macOS
    sources:
      - "$root/Apps/Agent"
      - path: "$flavour/apple"
        group: Flavour
    dependencies:
      - package: UvpnKit
        product: UvpnManaged
EOF
    [ -z "$native" ] || native_dependencies "$1-agent"
    cat <<EOF
    settings:
      base:
        PRODUCT_NAME: uvpn-agent
        PRODUCT_BUNDLE_IDENTIFIER: $FLAVOUR_BUNDLE.macos.agent
        # a sandboxed program's container is its bundle identifier's: in
        # an Info.plist in the program, its signing identifier too (the
        # one the app checks, Agent.identifier)
        CREATE_INFOPLIST_SECTION_IN_BINARY: YES
        ENABLE_HARDENED_RUNTIME: YES
        SKIP_INSTALL: YES
EOF
    [ -z "$native" ] || native_include
    cat <<EOF
    info:
      path: Generated/macos/agent-Info.plist
      properties:
        CFBundleIdentifier: \$(PRODUCT_BUNDLE_IDENTIFIER)
        CFBundleName: \$(PRODUCT_NAME)
        # the agent's own: its main bundle's dictionary is this embedded
        # Info.plist, not the app's (ProfileStore.appGroup, Agent.service)
        UvpnAppGroup: \$(TeamIdentifierPrefix)$FLAVOUR_BUNDLE
    entitlements:
      path: Generated/macos/agent.entitlements
      properties:
        # a sandboxed app's launch agent must be sandboxed (SMAppService);
        # the provider runs in it: its controller, a sign-in's redirect to
        # 127.0.0.1.  No keychain group: a program has no provisioning
        # profile; the provider's secrets are in the login keychain.
        com.apple.security.app-sandbox: true
        com.apple.security.network.client: true
        com.apple.security.network.server: true
        # the managed profile, where the tunnel reads it
        com.apple.security.application-groups: ["\$(TeamIdentifierPrefix)$FLAVOUR_BUNDLE"]
EOF
    [ -z "$native" ] || native_target macOS "$1-agent"
}

# The flavour's native code (apple.native), for the target $2 of platform
# $1: its dependencies (list items, under the target's dependencies), its
# Swift include path (under settings.base), its static library's target
# (after the target's keys).
native_dependencies() {
    cat <<EOF
      - target: $1-native
      - framework: "$root/build/engine/OpenSSL.xcframework"
        embed: false
EOF
}
native_include() {
    echo "        SWIFT_INCLUDE_PATHS: \"\$(inherited) \\\"$flavour/$native\\\"\""
}
native_target() {
    cat <<EOF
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
    if [ -d "$flavour/apple" ] || [ "$mode" = managed ] || [ -n "$native" ]; then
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
