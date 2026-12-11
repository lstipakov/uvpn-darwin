// SPDX-License-Identifier: MPL-2.0
// The model: parsing the status, cleaning what servers say, and the rates,
// peaks and graph it derives from polls.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation
import Testing
@testable import UVPNCore

func status(_ state: String, _ peers: [String], active: String = "work") -> Msg {
	var m = Msg.ok()
	m.set("state", state)
	m.set("active", active)
	for p in peers { m.set("peer", p) }
	return m
}

func up(_ name: String, _ rx: UInt64, _ tx: UInt64) -> String {
	"\(name) kind=server state=up remote=1.2.3.4:1194 proto=udp rx=\(rx) tx=\(tx)"
}

func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

@Suite struct ParseTests {
	@Test func peer() {
		var p = Peer(parsing: "serverA kind=server state=up remote=10.0.0.1:1194 proto=udp addr=10.0.0.1 "
			+ "vpn4=10.88.0.2 vpn6=fd88::2 rx=1000 tx=2000 uptime=42 dns=10.88.0.1,fd88::1 domains=a.vpn,b.vpn")
		#expect(p.name == "serverA" && p.kind == "server" && p.state == "up")
		#expect(p.remote == "10.0.0.1:1194" && p.proto == "udp" && p.vpn6 == "fd88::2")
		#expect(p.rx == 1000 && p.tx == 2000 && p.uptime == 42 && !p.redirect)
		#expect(p.dns == ["10.88.0.1", "fd88::1"] && p.domains == ["a.vpn", "b.vpn"])

		p = Peer(parsing: "profile kind=server state=up rx=1 tx=2 redirect=1 dns=1.1.1.1")
		#expect(p.redirect && p.dns.count == 1 && p.domains.isEmpty)
		p = Peer(parsing: "m kind=mesh state=down retry=7")
		#expect(p.state == "down" && p.retry == 7 && p.uptime == -1)
	}

	@Test func numbersAreDigitsOnly() {
		let p = Peer(parsing: "s state=up rx=12x tx=-5 retry=+3 uptime=7 stats-age= ")
		#expect(p.rx == 0 && p.tx == 0 && p.retry == -1 && p.uptime == 7 && p.statsAge == -1)
	}

	@Test func model() {
		var m = Model()
		var st = status("connected", [up("profile", 0, 0)])
		st.set("uptime", "90")
		st.set("dns-block", "1")
		st.set("profile", "work")
		st.set("profile", "home")
		m.update(st, nowMs: 1000)
		#expect(m.serviceUp && m.state == "connected" && m.active == "work")
		#expect(m.uptime == 90 && m.dnsBlock && m.profiles == ["work", "home"] && m.peersUp == 1)

		m.update(Msg.error("uvpn-service is not running"), nowMs: 2000)
		#expect(!m.serviceUp && m.error == "uvpn-service is not running")
		#expect(m.state == "disconnected" && m.peers.isEmpty && m.history.isEmpty)
	}

	@Test func auth() {
		var m = Model()
		var st = status("connecting", ["profile kind=server state=connecting"])
		st.set("auth", "3")
		st.set("auth-name", "work")
		st.set("auth-challenge", "Code\u{202e}:\nplease")
		st.set("auth-echo", "1")
		m.update(st, nowMs: 1000)
		#expect(m.authSeq == "3" && m.authName == "work" && m.authChallenge == "Code:\nplease" && m.authEcho)
		m.update(status("connecting", []), nowMs: 2000)
		#expect(m.authSeq.isEmpty && m.authChallenge.isEmpty && !m.authEcho)
	}

	@Test func peerFields() {
		let domains = (0..<100).map { "d\($0).vpn" }.joined(separator: ",")
		let p = Peer(parsing: bytes("ev\u{202e}il kind=server remote=h\u{1b}ost:1194 domains=" + domains))
		#expect(p.name == "evil" && p.remote == "host:1194")
		#expect(p.domains.count == Limit.items && p.domains[0] == "d0.vpn")
	}
}

@Suite struct RateTests {
	@Test func rates() {
		var m = Model()
		m.update(status("connected", [up("a", 0, 0), up("b", 0, 0)]), nowMs: 10000)
		#expect(m.history.isEmpty) // the first sample: nothing to compare with

		// polled again within the second: no sample
		m.update(status("connected", [up("a", 500, 0), up("b", 0, 0)]), nowMs: 10500)
		#expect(m.history.isEmpty)

		m.update(status("connected", [up("a", 1000, 100), up("b", 3000, 0)]), nowMs: 11000)
		#expect(m.history.count == 1)
		#expect(near(m.rate.rx, 4000) && near(m.rate.tx, 100))
		#expect(near(m.peers[0].rate.rx, 1000) && near(m.peers[1].rate.rx, 3000))
		#expect(m.rx == 4000 && m.tx == 100)

		// a poll within the second keeps the peers' rates
		m.update(status("connected", [up("a", 1100, 100), up("b", 3000, 0)]), nowMs: 11400)
		#expect(near(m.peers[0].rate.rx, 1000) && near(m.rate.rx, 4000))

		// three seconds late: three samples at the average
		m.update(status("connected", [up("a", 7000, 100), up("b", 3000, 0)]), nowMs: 14000)
		#expect(m.history.count == 4)
		#expect(near(m.history.last!.rx, 2000) && near(m.history[1].rx, 2000))
		#expect(near(m.peak.rx, 4000) && near(m.peak.tx, 100))

		// b went down and came up again: its counters start over
		m.update(status("connected", [up("a", 7000, 100), "b kind=server state=down retry=5"]), nowMs: 15000)
		#expect(near(m.rate.rx, 0) && m.peersUp == 1 && m.rx == 7000)
		m.update(status("connected", [up("a", 7000, 100), up("b", 200, 0)]), nowMs: 16000)
		#expect(near(m.peers[1].rate.rx, 200) && near(m.rate.rx, 200))

		// a minute at most
		m.update(status("connected", [up("a", 7000, 100), up("b", 200, 0)]), nowMs: 200_000)
		#expect(m.history.count == Model.history)
		#expect(near(m.peak.rx, 0))

		// disconnected, then a new session: a new graph
		m.update(status("disconnected", []), nowMs: 201_000)
		#expect(m.history.isEmpty && near(m.rate.rx, 0))
		m.update(status("connecting", []), nowMs: 202_000)
		m.update(status("connected", [up("a", 5000, 0)]), nowMs: 203_000)
		m.update(status("connected", [up("a", 6000, 0)]), nowMs: 204_000)
		#expect(m.history.count == 2 && near(m.history[0].rx, 5000) && near(m.rate.rx, 1000))
	}

	// uvpn reads the counters every 2 s; we ask every second, and the
	// service says how old they are: a steady rate stays steady
	@Test func statsAge() {
		func at(_ name: String, _ rx: UInt64, _ age: Int) -> String { up(name, rx, 0) + " stats-age=\(age)" }
		var m = Model()
		m.update(status("connected", [at("a", 0, 300)]), nowMs: 10000) // read at 9700
		m.update(status("connected", [at("a", 0, 1300)]), nowMs: 11000) // the same
		m.update(status("connected", [at("a", 2000, 300)]), nowMs: 12000) // read at 11700
		#expect(near(m.rate.rx, 1000))
		m.update(status("connected", [at("a", 2000, 1300)]), nowMs: 13000) // held, not 0
		#expect(near(m.rate.rx, 1000))
		m.update(status("connected", [at("a", 4000, 300)]), nowMs: 14000) // not 2000
		#expect(near(m.rate.rx, 1000) && near(m.peak.rx, 1000))
		// a reading 2.5 s after the last: over 2.5 s
		m.update(status("connected", [at("a", 4000, 1300)]), nowMs: 15000)
		m.update(status("connected", [at("a", 9000, 800)]), nowMs: 17000) // read at 16200
		#expect(near(m.rate.rx, 2000))
		// no reading for over 5 s: no rate
		m.update(status("connected", [at("a", 9000, 5800)]), nowMs: 22000)
		#expect(near(m.rate.rx, 0))
	}
}

@Suite struct RatedTests {
	// a peer's rate is known only from its second reading on
	@Test func rated() {
		var m = Model()
		m.update(status("connected", [up("a", 0, 0)]), nowMs: 10000)
		#expect(!m.peers[0].rated && m.sampledAt == 10000)
		m.update(status("connected", [up("a", 1000, 0)]), nowMs: 11000)
		#expect(m.peers[0].rated)
		m.update(status("connected", [up("a", 1000, 0), up("b", 0, 0)]), nowMs: 11500)
		#expect(m.peers[0].rated && !m.peers[1].rated) // kept between samples
		m.update(status("connected", [up("a", 2000, 0), up("b", 500, 0)]), nowMs: 12000)
		#expect(!m.peers[1].rated) // from 0, not from a reading
		m.update(status("connected", [up("a", 3000, 0), up("b", 900, 0)]), nowMs: 13000)
		#expect(m.peers[1].rated && m.rated)
		m.update(status("connected", [up("a", 3000, 0), "b kind=server state=down retry=3"]), nowMs: 14000)
		#expect(!m.peers[1].rated)
	}
}

@Suite struct GridTests {
	// polls a little early or late each make one sample, on whole seconds
	@Test func jitter() {
		var m = Model()
		var t: UInt64 = 10000
		m.update(status("connected", [up("a", 0, 0)]), nowMs: t)
		#expect(m.sampledAt == 10000)
		for (k, d) in [984, 1016, 999, 950, 1050, 1001, 985].enumerated() {
			t += UInt64(d)
			m.update(status("connected", [up("a", 0, 0)]), nowMs: t)
			#expect(m.sampledAt == 10000 + 1000 * UInt64(k + 1))
			#expect(m.history.count == k + 1)
		}
	}

	// too early is no sample; a gap of 3 s or more starts the grid again
	@Test func earlyAndGap() {
		var m = Model()
		m.update(status("connected", [up("a", 0, 0)]), nowMs: 10000)
		m.update(status("connected", [up("a", 0, 0)]), nowMs: 10850)
		#expect(m.sampledAt == 10000 && m.history.isEmpty)
		m.update(status("connected", [up("a", 0, 0)]), nowMs: 12100)
		#expect(m.sampledAt == 12000 && m.history.count == 2)
		m.update(status("connected", [up("a", 0, 0)]), nowMs: 15500)
		#expect(m.sampledAt == 15500 && m.history.count == 5)
	}
}
