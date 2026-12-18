// swift-tools-version: 6.0
// SPDX-License-Identifier: MPL-2.0
//
// UvpnKit: what the iOS and macOS apps and their packet tunnels share.
// The engine's xcframeworks come from Engine/build-engine.sh, into
// build/engine (scripts/mac-bootstrap.sh engine).
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import PackageDescription

let package = Package(
    name: "UvpnKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "UvpnKit", targets: ["UvpnKit"]),
        .library(name: "UvpnNet", targets: ["UvpnNet"]),
        .library(name: "UvpnUI", targets: ["UvpnUI"]),
    ],
    targets: [
        .binaryTarget(name: "UvpnEngine", path: "build/engine/UvpnEngine.xcframework"),
        .binaryTarget(name: "OpenSSL", path: "build/engine/OpenSSL.xcframework"),
        .target(name: "UvpnNet"),
        .target(name: "UvpnKit", dependencies: ["UvpnNet", "UvpnEngine", "OpenSSL"]),
        // the apps' screens and their side of the tunnel: no engine
        .target(name: "UvpnUI", dependencies: ["UvpnNet"]),
        .testTarget(name: "UvpnNetTests", dependencies: ["UvpnNet"]),
        .testTarget(name: "UvpnKitTests", dependencies: ["UvpnKit"],
                    resources: [.copy("Fixtures")]),
    ]
)
