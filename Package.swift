// swift-tools-version: 6.0
// SPDX-License-Identifier: MPL-2.0
//
// UvpnKit: what the iOS and macOS apps and their packet tunnels share.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import PackageDescription

let package = Package(
    name: "UvpnKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "UvpnNet", targets: ["UvpnNet"]),
    ],
    targets: [
        .target(name: "UvpnNet"),
        .testTarget(name: "UvpnNetTests", dependencies: ["UvpnNet"]),
    ]
)
