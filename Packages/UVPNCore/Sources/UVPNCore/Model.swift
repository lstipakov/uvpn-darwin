// SPDX-License-Identifier: MPL-2.0
// What the GUI shows, from the service's status: the session, its peers,
// and what follows from polling them: rates, peaks and a minute of traffic
// for the graph.  No drawing here: the tests drive it with made-up statuses
// and clocks.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

public struct Rate: Sendable, Equatable {
	public var rx: Double = 0, tx: Double = 0 // bytes per second
	public init(rx: Double = 0, tx: Double = 0) {
		self.rx = rx
		self.tx = tx
	}
}

public struct Peer: Sendable, Equatable, Identifiable {
	public var name = "" // "profile" for the one at the top of the profile
	public var kind = "", state = "", remote = "", proto = "", addr = "", vpn4 = "", vpn6 = ""
	public var rx: UInt64 = 0, tx: UInt64 = 0 // bytes, while up
	public var statsAge = -1 // ms since uvpn read rx and tx; -1: not said
	public var retry = -1 // seconds to the next attempt, while down
	public var uptime = -1 // seconds, while up
	public var redirect = false // its server carries all traffic
	public var dns: [String] = [], domains: [String] = [] // no domains: for all names
	public var routes: [String] = []
	public var rate = Rate()
	/// Its rate is known: uvpn has read its counters twice since it came up
	public var rated = false

	public var id: String { name }
	public var isUp: Bool { state == "up" }
	public var isMesh: Bool { kind == "mesh" }

	public init() {}

	/// One peer field of the status: "name key=value key=value"
	public init(parsing line: [UInt8]) {
		let f = line.split(separator: UInt8(ascii: " "), omittingEmptySubsequences: true).map(Array.init)
		guard let first = f.first else { return }
		name = clean(first, max: Limit.name)
		for field in f.dropFirst() {
			guard let eq = field.firstIndex(of: UInt8(ascii: "=")) else { continue }
			let k = String(decoding: field[..<eq], as: UTF8.self)
			let v = Array(field[(eq + 1)...])
			switch k {
			case "kind": kind = clean(v, max: Limit.word)
			case "state": state = clean(v, max: Limit.word)
			case "remote": remote = clean(v, max: Limit.remote)
			case "proto": proto = clean(v, max: Limit.word)
			case "addr": addr = clean(v, max: Limit.address)
			case "vpn4": vpn4 = clean(v, max: Limit.address)
			case "vpn6": vpn6 = clean(v, max: Limit.address)
			case "rx": rx = toUInt64(v)
			case "tx": tx = toUInt64(v)
			case "stats-age": statsAge = toInt(v)
			case "retry": retry = toInt(v)
			case "uptime": uptime = toInt(v)
			case "redirect": redirect = v == Array("1".utf8)
			case "dns": dns = cleanList(v, each: Limit.address)
			case "domains": domains = cleanList(v, each: Limit.domain)
			case "routes": routes = cleanList(v, each: Limit.address)
			default: break
			}
		}
	}

	public init(parsing line: String) {
		self.init(parsing: Array(line.utf8))
	}
}

/// A number is decimal digits only; anything else is absent (-1)
func toInt(_ v: [UInt8]) -> Int {
	guard !v.isEmpty, v.count <= 9, v.allSatisfy({ (0x30...0x39).contains($0) }) else { return -1 }
	return v.reduce(0) { $0 * 10 + Int($1 - 0x30) }
}

func toInt(_ s: String) -> Int { toInt(Array(s.utf8)) }

/// Decimal digits only; anything else (or too big) is absent: 0
func toUInt64(_ v: [UInt8]) -> UInt64 {
	guard !v.isEmpty, v.allSatisfy({ (0x30...0x39).contains($0) }) else { return 0 }
	var n: UInt64 = 0
	for b in v {
		let (m, o1) = n.multipliedReportingOverflow(by: 10)
		let (a, o2) = m.addingReportingOverflow(UInt64(b - 0x30))
		if o1 || o2 { return 0 }
		n = a
	}
	return n
}

public struct Model: Sendable {
	public static let history = 60 // seconds in the graph

	public var serviceUp = false
	public var error = "" // why not, then
	public var state = "disconnected", active = ""
	public var uptime = -1 // seconds connected, while connected
	public var dnsBlock = false
	public var profiles: [String] = []
	public var peers: [Peer] = []
	public var authSeq = "", authName = "", authPeer = "", authURL = "", authChallenge = ""
	public var authEcho = false

	// over the peers up
	public var rx: UInt64 = 0, tx: UInt64 = 0
	public var rate = Rate()
	// oldest first, one a second; peak: the most of each in it
	public var history: [Rate] = []
	public var peak = Rate()

	public init() {}

	public var peersUp: Int { peers.filter(\.isUp).count }
	/// Some peer's rate is known: the totals' rates mean something
	public var rated: Bool { peers.contains(where: \.rated) }
	public var isIdle: Bool { !serviceUp || state == "disconnected" }
	public var isConnected: Bool { serviceUp && state == "connected" }
	public var isBusy: Bool { serviceUp && (state == "connecting" || state == "disconnecting") }

	// each peer's counters when they last changed hands, by peer name: at
	// is when uvpn read them (when we did, if the service does not say)
	private struct Seen {
		var name: String
		var rx: UInt64, tx: UInt64, at: UInt64
	}
	private var seen: [Seen] = []
	private var sampleAt: UInt64 = 0 // 0: none yet
	/// When the last sample was taken (the clock update() is given); 0: none
	public var sampledAt: UInt64 { sampleAt }

	/// A status (or a failed call) at @nowMs, a monotonic clock.  The rates
	/// move on once a second has passed since the last sample: polls may
	/// come more often, or late (then each missed second gets the average)
	public mutating func update(_ st: Msg, nowMs: UInt64) {
		let oldActive = active
		let wasIdle = isIdle
		let old = peers
		peers = []

		serviceUp = st.ok
		if !serviceUp {
			error = clean(st.raw("error") ?? [], max: Limit.error, lines: true)
			state = "disconnected"
			active = ""
			uptime = -1
			dnsBlock = false
			authSeq = ""
		} else {
			error = ""
			state = st.get("state")
			active = st.get("active")
			uptime = toInt(st.get("uptime"))
			dnsBlock = st.get("dns-block") == "1"
			profiles = st.all("profile").map { String(decoding: $0, as: UTF8.self) }
			peers = st.all("peer").map(Peer.init(parsing:))
			authSeq = st.get("auth")
		}
		if authSeq.isEmpty {
			authName = ""
			authPeer = ""
			authURL = ""
			authChallenge = ""
			authEcho = false
		} else {
			authName = clean(st.raw("auth-name") ?? [], max: Limit.name)
			authPeer = clean(st.raw("auth-peer") ?? [], max: Limit.name)
			authURL = clean(st.raw("auth-url") ?? [], max: Limit.authURL)
			authChallenge = clean(st.raw("auth-challenge") ?? [], max: Limit.authChallenge, lines: true)
			authEcho = st.get("auth-echo") == "1"
		}

		rx = 0
		tx = 0
		for i in peers.indices where peers[i].isUp {
			rx &+= peers[i].rx
			tx &+= peers[i].tx
			if let o = old.first(where: { $0.name == peers[i].name && $0.isUp }) {
				peers[i].rate = o.rate
				peers[i].rated = o.rated
			}
		}

		// a session starts over: a new graph
		if isIdle || wasIdle || active != oldActive {
			history = []
			seen = []
			sampleAt = 0
			rate = Rate()
			peak = Rate()
			for i in peers.indices {
				peers[i].rate = Rate()
				peers[i].rated = false
			}
		}
		if !isIdle { sample(nowMs) }
	}

	// A rate is the bytes between two readings of a peer's counters over the
	// time between them.  uvpn reads them every 2 s or so, and we ask every
	// second: dividing by our own interval would make every other second 0
	// and the next double.  Between readings a peer keeps its rate; with
	// none for staleMs it has none.
	//
	// Samples keep to a grid of whole seconds, so the graph scrolls evenly:
	// a poll up to earlyMs early still counts, and the sample is stamped on
	// the grid, not at the poll.  Gated on the poll's own time, a poll that
	// came a few ms under a second after the last was skipped, and the graph
	// stood still until the next.  After a gap of gapMs the grid starts again.
	public static let earlyMs: UInt64 = 100, gapMs: UInt64 = 3000
	private mutating func sample(_ now: UInt64) {
		let staleMs: UInt64 = 5000
		if sampleAt != 0 && now &+ Model.earlyMs < sampleAt &+ 1000 { return }
		rate = Rate()
		var next: [Seen] = []
		for i in peers.indices {
			var p = peers[i]
			defer { peers[i] = p }
			if !p.isUp {
				p.rate = Rate()
				p.rated = false
				continue
			}
			let at = now - min(UInt64(max(p.statsAge, 0)), now)
			var s = seen.first { $0.name == p.name }
			let real = s != nil // a reading of uvpn's to go from, not 0
			if s == nil {
				if sampleAt == 0 {
					p.rate = Rate()
					next.append(Seen(name: p.name, rx: p.rx, tx: p.tx, at: at))
					continue
				}
				// a peer not up at the last sample started from 0 since then
				s = Seen(name: p.name, rx: 0, tx: 0, at: sampleAt)
			}
			let o = s!
			// a new reading: uvpn's, or with no age from the service, ours
			let fresh = p.statsAge >= 0 ? at > o.at + 500 : at > o.at
			if fresh {
				let secs = Double(at - o.at) / 1000
				// counters that went back: it came up again, from 0
				p.rate.rx = Double(p.rx >= o.rx ? p.rx - o.rx : p.rx) / secs
				p.rate.tx = Double(p.tx >= o.tx ? p.tx - o.tx : p.tx) / secs
				p.rated = p.rated || real
				next.append(Seen(name: p.name, rx: p.rx, tx: p.tx, at: at))
			} else {
				if now &- o.at > staleMs { p.rate = Rate() }
				next.append(o)
			}
			rate.rx += p.rate.rx
			rate.tx += p.rate.tx
		}
		seen = next
		var stamp = now
		if sampleAt != 0 {
			// each second since the last sample, at the average
			let secs = (now &+ Model.earlyMs &- sampleAt) / 1000
			if now &- sampleAt < Model.gapMs { stamp = sampleAt + 1000 * secs }
			let n = min(Int(secs), Model.history)
			for _ in 0..<n { history.append(rate) }
			if history.count > Model.history { history.removeFirst(history.count - Model.history) }
			peak = Rate()
			for r in history {
				peak.rx = Swift.max(peak.rx, r.rx)
				peak.tx = Swift.max(peak.tx, r.tx)
			}
		}
		sampleAt = stamp
	}
}
