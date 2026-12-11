// swift-tools-version: 6.0
// SPDX-License-Identifier: MPL-2.0
// UVPNCore: what the Mac GUI knows without drawing anything: the protocol's
// messages, the status model (rates, history), the text it shows, the map's
// physics, and the backends that answer requests (a mock one for now; the
// Network Extension's later).
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import PackageDescription

let package = Package(
	name: "UVPNCore",
	platforms: [.macOS(.v14)],
	products: [
		.library(name: "UVPNCore", targets: ["UVPNCore"]),
	],
	targets: [
		.target(name: "UVPNCore"),
		.testTarget(name: "UVPNCoreTests", dependencies: ["UVPNCore"], resources: [.copy("Vectors")]),
	]
)
