// SPDX-License-Identifier: MPL-2.0
// A pretend uvpn service: answers protocol v1 the way the real one does,
// with sessions that connect, sign in, move traffic and log.  What a
// profile does depends on its name, so every state of the window can be
// seen without a tunnel:
//
//   office      split tunnel: two servers, DNS for a few domains, routes
//   home        full tunnel through one server, DNS outside it blocked
//   mesh-lab    a server and nine mesh peers: some up, one connecting,
//               one down and retrying
//   sso         asks to sign in on a web page, then connects
//   totp        asks for a code (any six digits), then connects
//   unreachable its server never answers: down, retrying
//   (anything else: one server, split tunnel)
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation

public actor MockService: Backend {
	public struct Options: Sendable {
		public var running = true
		/// Seconds each step of connecting takes
		public var pace = 1.0
		public init() {}
	}

	struct SimPeer {
		var name: String
		var kind = "server"
		var state = "connecting"
		var remote = "", proto = "udp", addr = ""
		var vpn4 = "", vpn6 = ""
		var redirect = false
		var dns: [String] = [], domains: [String] = [], routes: [String] = []
		var upAt: Double // when it comes up (session seconds); .infinity: never
		var downEvery: Double = 0 // goes down and retries, this often (0: never)
		var rx: UInt64 = 0, tx: UInt64 = 0 // as of uvpn's last reading
		var readAt: Double = 0 // when that was (session seconds)
		var since: Double = 0 // up since
		var load: Double // its typical bytes/s
		var phase: Double
	}

	public var options = Options()
	private var profiles: [(name: String, text: String)] = [
		("office", "remote vpn.office.example 1194 udp\n"),
		("home", "remote home.example 443 tcp\n"),
		("mesh-lab", "remote lab.example 1194 udp\n"),
		("sso", "remote sso.example 443 udp\n"),
		("totp", "remote mfa.example 1194 udp\n"),
		("unreachable", "remote 192.0.2.1 1194 udp\n"),
	]
	private var state = "disconnected", active = ""
	private var started = Date() // the session's
	private var connectedAt: Double = 0
	private var peers: [SimPeer] = []
	private var dnsBlock = false
	private var auth: (seq: Int, url: String?, challenge: String?, peer: String, until: Double)?
	private var authSeq = 0
	private var signedIn = false
	private var log: [String] = []
	private var logBase = 0 // the seq of log[0]
	private var epoch = 1
	private var rng = SplitMix(seed: 0x75_76_70_6e)

	public init(options: Options = Options()) {
		self.options = options
		log = [MockService.stamp() + " uvpn mock service started"]
	}

	public func setRunning(_ on: Bool) { options.running = on }

	public func send(_ request: Msg) async throws -> Msg {
		guard options.running else {
			throw NSError(domain: "uvpn", code: 1, userInfo: [NSLocalizedDescriptionKey: "The uvpn service is not running"])
		}
		advance()
		switch request.get("cmd") {
		case "hello":
			return Msg.ok(["version": "\(Msg.version)"])
		case "status":
			return status()
		case "add":
			return add(request.get("name"), request.bodyText)
		case "remove":
			return remove(request.get("name"))
		case "connect":
			return connect(request.get("name"))
		case "disconnect":
			disconnect("disconnected by the user")
			return Msg.ok()
		case "cr-response":
			return crResponse(request.get("text"))
		case "log":
			return await logLines(since: toInt(request.get("since")), wait: toInt(request.get("wait")))
		default:
			return Msg.error("unknown command")
		}
	}

	// MARK: the session

	private var now: Double { Date().timeIntervalSince(started) }

	static func stamp() -> String {
		let f = DateFormatter()
		f.dateFormat = "yyyy-MM-dd HH:mm:ss"
		return f.string(from: Date())
	}

	private func appendLog(_ line: String) {
		log.append(MockService.stamp() + " " + line)
		if log.count > 5000 {
			log.removeFirst(1000)
			logBase += 1000
		}
	}

	private func add(_ name: String, _ text: String) -> Msg {
		let valid = !name.isEmpty && name.count <= 64
			&& name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_. ".unicodeScalars.contains($0) }
		guard valid else { return Msg.error("A profile's name may have letters, digits, spaces and - _ . only") }
		guard !text.isEmpty else { return Msg.error("The profile is empty") }
		if let i = profiles.firstIndex(where: { $0.name == name }) {
			profiles[i].text = text
		} else {
			profiles.append((name, text))
		}
		appendLog("profile \(name) added")
		return Msg.ok()
	}

	private func remove(_ name: String) -> Msg {
		guard let i = profiles.firstIndex(where: { $0.name == name }) else {
			return Msg.error("No profile \(name)")
		}
		if name == active && state != "disconnected" {
			return Msg.error("\(name) is connected: disconnect it first")
		}
		profiles.remove(at: i)
		appendLog("profile \(name) removed")
		return Msg.ok()
	}

	private func connect(_ name: String) -> Msg {
		guard profiles.contains(where: { $0.name == name }) else { return Msg.error("No profile \(name)") }
		if state != "disconnected" { disconnect("switching to \(name)") }
		state = "connecting"
		active = name
		started = Date()
		connectedAt = 0
		signedIn = false
		auth = nil
		epoch += 1
		log = []
		logBase = 0
		appendLog("connecting profile \(name)")
		peers = scenario(name)
		dnsBlock = name == "home"
		return Msg.ok()
	}

	private func disconnect(_ why: String) {
		guard state != "disconnected" else { return }
		appendLog(why)
		state = "disconnected"
		peers = []
		auth = nil
		dnsBlock = false
	}

	private func crResponse(_ text: String) -> Msg {
		guard let a = auth, a.challenge != nil else { return Msg.error("Nothing is asking for a response") }
		guard text.utf8.count <= Limit.crResponseBytes else { return Msg.error("The response is too long") }
		auth = nil
		if text.count == 6 && text.allSatisfy(\.isNumber) {
			appendLog("\(a.peer): code accepted")
			signedIn = true
			if let i = peers.firstIndex(where: { $0.name == a.peer }) { peers[i].upAt = now + 1 }
		} else {
			appendLog("\(a.peer): AUTH_FAILED, the code was not accepted; asking again")
			authSeq += 1
			auth = (authSeq, nil, "The code was not accepted.\nEnter the 6-digit code from your authenticator app:", a.peer, now + 120)
		}
		return Msg.ok()
	}

	private func scenario(_ name: String) -> [SimPeer] {
		let p = options.pace
		func server(_ n: String, remote: String, proto: String = "udp", vpn: Int, upAt: Double, load: Double) -> SimPeer {
			SimPeer(name: n, remote: remote, proto: proto, addr: String(remote.split(separator: ":")[0]),
				vpn4: "10.8.\(vpn).2", vpn6: "fd00:8:\(vpn)::2", upAt: upAt, load: load, phase: rng.next() * 6)
		}
		switch name {
		case "office":
			var a = server("profile", remote: "198.51.100.10:1194", vpn: 0, upAt: 1.2 * p, load: 380_000)
			a.dns = ["10.8.0.1", "fd00:8::1"]
			a.domains = ["corp.example", "intranet.example", "git.corp.example", "build.corp.example", "wiki.corp.example"]
			a.routes = ["10.20.0.0/16", "10.30.0.0/16", "172.16.4.0/22"]
			var b = server("lab-gw", remote: "198.51.100.44:1194", vpn: 1, upAt: 2.4 * p, load: 60_000)
			b.routes = (0..<9).map { "10.\(100 + $0).0.0/16" }
			b.dns = ["10.9.0.53"]
			b.domains = ["lab.example"]
			return [a, b]
		case "home":
			var a = server("profile", remote: "203.0.113.7:443", proto: "tcp", vpn: 0, upAt: 1.5 * p, load: 1_400_000)
			a.redirect = true
			a.dns = ["10.8.0.1", "fd00:8::1"]
			return [a]
		case "mesh-lab":
			var s = server("profile", remote: "192.0.2.80:1194", vpn: 0, upAt: 1 * p, load: 120_000)
			s.dns = ["10.8.0.1"]
			s.domains = ["lab.internal"]
			s.routes = ["10.8.0.0/24"]
			var out = [s]
			let names = ["atlas", "borealis", "cobalt", "delta", "ember", "fjord", "garnet", "helix", "ion"]
			for (i, n) in names.enumerated() {
				var m = SimPeer(name: n, kind: "mesh", remote: "192.0.2.\(90 + i):1194", proto: i % 3 == 2 ? "tcp" : "udp",
						addr: "192.0.2.\(90 + i)", vpn4: "10.8.0.\(10 + i)", vpn6: "fd00:8::\(10 + i)",
						upAt: (1.6 + Double(i) * 0.45) * p, load: [20_000, 220_000, 4_000, 900_000, 60_000, 9_000, 140_000, 30_000, 2_000][i],
						phase: rng.next() * 6)
				if n == "fjord" { m.upAt = .infinity } // keeps connecting
				if n == "ion" {
					m.upAt = .infinity
					m.state = "down"
				}
				if n == "garnet" { m.downEvery = 40 }
				out.append(m)
			}
			return out
		case "sso", "totp":
			var a = server("profile", remote: "198.51.100.200:443", vpn: 0, upAt: .infinity, load: 250_000)
			a.dns = ["10.8.0.1"]
			a.domains = ["sso.example"]
			a.routes = ["10.40.0.0/16"]
			return [a]
		case "unreachable":
			var a = server("profile", remote: "192.0.2.1:1194", vpn: 0, upAt: .infinity, load: 0)
			a.state = "connecting"
			return [a]
		default:
			var a = server("profile", remote: "198.51.100.1:1194", vpn: 0, upAt: 1.2 * p, load: 200_000)
			a.dns = ["10.8.0.1"]
			return [a]
		}
	}

	/// The session, moved on to now
	private func advance() {
		guard state == "connecting" || state == "connected" else { return }
		let t = now
		// sign-in, while the server waits for it
		if !signedIn && (active == "sso" || active == "totp"), t > 1.5 * options.pace, auth == nil {
			authSeq += 1
			if active == "sso" {
				auth = (authSeq, "https://sso.example/login?session=4f2a9c", nil, "profile", t + 10)
				appendLog("profile: AUTH_PENDING, sign-in page sent by the server")
			} else {
				auth = (authSeq, nil, "Enter the 6-digit code from your authenticator app:", "profile", t + 120)
				appendLog("profile: AUTH_PENDING, the server asks for a code")
			}
		}
		if let a = auth, a.url != nil, t >= a.until {
			// the web sign-in completes on its own in the mock
			auth = nil
			signedIn = true
			appendLog("profile: signed in on the web page")
			if let i = peers.firstIndex(where: { $0.name == "profile" }) { peers[i].upAt = t + 0.8 }
		}
		for i in peers.indices {
			var p = peers[i]
			defer { peers[i] = p }
			if active == "unreachable" {
				// tries for 4 s, then waits 6 s, again
				let k = t.truncatingRemainder(dividingBy: 10)
				let s = k < 4 ? "connecting" : "down"
				if s != p.state { appendLog(s == "down" ? "profile: no answer from 192.0.2.1:1194, retrying in 6 s" : "profile: connecting to 192.0.2.1:1194 (udp)") }
				p.state = s
				continue
			}
			if p.state != "up" && t >= p.upAt {
				p.state = "up"
				p.since = t
				p.readAt = t
				appendLog("\(p.name): connected to \(p.remote) (\(p.proto)), \(p.vpn4) \(p.vpn6)")
			}
			if p.state == "up" && p.downEvery > 0 && t - p.since > p.downEvery {
				p.state = "down"
				p.upAt = t + 8
				p.rx = 0
				p.tx = 0
				appendLog("\(p.name): peer timed out, retrying in 8 s")
			}
			// uvpn reads the counters every 2 s
			if p.state == "up" && t - p.readAt >= 2 {
				let dt = t - p.readAt
				let wave = 0.55 + 0.45 * sin(t / 7 + p.phase) + (rng.next() < 0.08 ? 2.5 : 0)
				p.rx &+= UInt64(max(0, p.load * wave * dt * (0.8 + rng.next() * 0.4)))
				p.tx &+= UInt64(max(0, p.load * 0.22 * wave * dt * (0.7 + rng.next() * 0.6)))
				p.readAt = t
			}
		}
		if state == "connecting", let first = peers.first, first.state == "up" {
			state = "connected"
			connectedAt = t
			appendLog("session up")
		}
		if t.truncatingRemainder(dividingBy: 30) < 0.05 && state == "connected" {
			appendLog("keepalive ok")
		}
	}

	private func status() -> Msg {
		var m = Msg.ok()
		m.set("state", state)
		m.set("active", active)
		for p in profiles { m.set("profile", p.name) }
		let t = now
		if state == "connected" { m.set("uptime", "\(Int(t - connectedAt))") }
		if dnsBlock && state == "connected" { m.set("dns-block", "1") }
		for p in peers {
			var s = "\(p.name) kind=\(p.kind) state=\(p.state)"
			if !p.remote.isEmpty { s += " remote=\(p.remote) proto=\(p.proto) addr=\(p.addr)" }
			if p.state == "up" {
				s += " vpn4=\(p.vpn4) vpn6=\(p.vpn6) rx=\(p.rx) tx=\(p.tx)"
				s += " stats-age=\(Int((t - p.readAt) * 1000)) uptime=\(Int(t - p.since))"
				if p.redirect { s += " redirect=1" }
				if !p.dns.isEmpty { s += " dns=" + p.dns.joined(separator: ",") }
				if !p.domains.isEmpty { s += " domains=" + p.domains.joined(separator: ",") }
				if !p.routes.isEmpty { s += " routes=" + p.routes.joined(separator: ",") }
			} else if p.state == "down" {
				let retry = active == "unreachable" ? 10 - t.truncatingRemainder(dividingBy: 10)
					: p.upAt.isFinite ? p.upAt - t : 30 - t.truncatingRemainder(dividingBy: 30)
				s += " retry=\(max(0, Int(retry.rounded(.up))))"
			}
			m.set("peer", s)
		}
		if let a = auth {
			m.set("auth", "\(a.seq)")
			m.set("auth-name", active)
			m.set("auth-peer", a.peer)
			if let url = a.url { m.set("auth-url", url) }
			if let c = a.challenge { m.set("auth-challenge", c) }
			m.set("auth-echo", "0")
		}
		return m
	}

	private func logLines(since: Int, wait: Int) async -> Msg {
		let from = max(since, 0)
		var waited = 0
		let limit = min(max(wait, 0), 10_000)
		while logBase + log.count <= from && waited < limit {
			try? await Task.sleep(for: .milliseconds(200))
			waited += 200
			advance()
		}
		let start = max(from - logBase, 0)
		var m = Msg.ok(["next": "\(logBase + log.count)", "epoch": "\(epoch)"])
		if start < log.count {
			m.body = Array((log[start...].joined(separator: "\n") + "\n").utf8)
		}
		return m
	}
}

/// A small, seeded random source: the mock runs the same each time
struct SplitMix {
	var state: UInt64
	init(seed: UInt64) { state = seed }
	mutating func next() -> Double {
		state &+= 0x9e37_79b9_7f4a_7c15
		var z = state
		z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
		z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
		z ^= z >> 31
		return Double(z >> 11) / Double(1 << 53)
	}
}
