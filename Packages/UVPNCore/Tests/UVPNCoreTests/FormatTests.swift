// SPDX-License-Identifier: MPL-2.0
// What the GUI writes: units, durations, DNS, tags, names and the order
// of peers.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation
import Testing
@testable import UVPNCore

@Suite struct FormatTests {
	@Test func units() {
		#expect(Format.rate(0) == "0 B/s")
		#expect(Format.rate(999) == "999 B/s")
		#expect(Format.rate(867_328) == "847 KB/s")
		#expect(Format.rate(5.1 * 1024 * 1024) == "5.1 MB/s")
		#expect(Format.bytes(25_690_112) == "24.5 MB")
		#expect(Format.bytes(512) == "512 B")
		#expect(Format.duration(42) == "0:42")
		#expect(Format.duration(4284) == "1:11:24")
		#expect(Format.duration(-3) == "0:00")
	}

	@Test func dns() {
		var p = Peer(parsing: "s kind=server state=up dns=1.1.1.1")
		#expect(Format.dns(p) { _ in true } == "DNS 1.1.1.1 for all names")
		#expect(Format.dns(Peer(parsing: "s state=up")) { _ in true } == "")

		// two servers at most; the domains that fit, the first one always
		p = Peer(parsing: "s state=up dns=10.0.0.1,10.0.0.2,fd::1,fd::2 domains=a.vpn,b.vpn,longer.example.vpn")
		#expect(Format.dns(p) { _ in true } == "DNS 10.0.0.1, 10.0.0.2 +2 for a.vpn, b.vpn, longer.example.vpn")
		#expect(Format.dns(p) { $0.utf8.count <= 52 } == "DNS 10.0.0.1, 10.0.0.2 +2 for a.vpn, b.vpn  +1 more")
		#expect(Format.dns(p) { _ in false } == "DNS 10.0.0.1, 10.0.0.2 +2 for a.vpn  +2 more")
		#expect(Format.dnsFull(p) == "10.0.0.1\n10.0.0.2\nfd::1\nfd::2\nfor:\n  a.vpn\n  b.vpn\n  longer.example.vpn")
	}

	@Test func tagsNamesOrder() {
		#expect(Format.tag(Peer(parsing: "s kind=server state=up redirect=1 domains=x")) == "FULL TUNNEL")
		#expect(Format.tag(Peer(parsing: "s kind=server state=up domains=x")) == "SPLIT TUNNEL")
		#expect(Format.tag(Peer(parsing: "m kind=mesh state=up")) == "MESH")
		#expect(Format.tag(Peer(parsing: "s kind=server state=down")) == "")
		#expect(Format.state(Peer(parsing: "m kind=mesh state=down retry=7")) == "retry in 7 s")
		#expect(Format.name(Peer(parsing: "profile kind=server state=up"), active: "work") == "work")
		#expect(Format.name(Peer(parsing: "nas kind=mesh state=up"), active: "work") == "nas")

		var m = Model()
		var st = status("connected", [up("profile", 0, 0) + " redirect=1", up("b", 0, 0)])
		st.set("dns-block", "1")
		m.update(st, nowMs: 1000)
		#expect(Format.banner(m) == "Full tunnel via work · DNS locked to the tunnel")
		m.update(status("connected", [up("b", 0, 0)]), nowMs: 2000)
		#expect(Format.banner(m) == "")

		let peers = ["zed kind=mesh state=down", "nas kind=mesh state=up", "b kind=server state=up",
			     "c kind=server state=up redirect=1", "ci kind=mesh state=connecting", "a kind=server state=up"]
			.map { Peer(parsing: $0) }
		#expect(Format.sorted(peers).map(\.name) == ["c", "a", "b", "nas", "ci", "zed"])
	}
}
