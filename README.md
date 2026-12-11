<!--
SPDX-License-Identifier: MPL-2.0
Copyright (C) 2026 Clavenza Srl
Author: Lev Stipakov <lev@lestisoftware.fi>
-->

# uvpn for macOS

The Mac app for [uvpn](https://github.com/microvpn/uvpn): a standard Mac app with a menu-bar item and
one window, dark and translucent, showing the connection, its traffic and its
peers, with a log and a map.

Today the app talks to a mock service (`MockService`), so every state can be
seen without a tunnel; the Network Extension that embeds uvpn comes next.

## Layout

- `App/`: the app (SwiftUI and AppKit)
- `Packages/UVPNCore/`: what it knows without drawing: protocol-v1 messages,
  the status model and rates, cleaning what servers say, text, the map's
  physics, the backends.  `swift test` runs its tests, including the shared
  contract's cases (uvpn `docs/STATUS.md`, `test/vectors`), copied by
  `scripts/update-vectors.sh <pin>`
- `project.yml`: the Xcode project, made by [XcodeGen](https://github.com/yonaskolb/XcodeGen)

## Building

    brew install xcodegen
    xcodegen
    open UVPN.xcodeproj           # or: xcodebuild -scheme UVPN build
    scripts/package.sh            # dist/: uvpn-<version>.dmg and .pkg

Needs Xcode 26; runs on macOS 14 and later.  With the mock, each profile
shows a state: `office` (split tunnel), `home` (full tunnel, DNS blocked),
`mesh-lab` (ten peers), `sso` and `totp` (signing in), `unreachable`.
