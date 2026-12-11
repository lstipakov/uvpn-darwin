// SPDX-License-Identifier: MPL-2.0
// What the GUI says about the model, as text, and in which order.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation

public enum Format {
	// 1024 a step, one decimal under @decimalsUnder ("9.4 MB", "12 MB"),
	// none in bytes
	static func scaled(_ value: Double, _ units: [String], decimalsUnder: Double) -> String {
		var v = value, i = 0
		while v >= 1000 && i + 1 < units.count {
			v /= 1024
			i += 1
		}
		return i > 0 && v < decimalsUnder
			? String(format: "%.1f %@", v, units[i])
			: String(format: "%.0f %@", v, units[i])
	}

	/// "847 KB/s", "5.1 MB/s": they change every second, so short
	public static func rate(_ bytesPerSecond: Double) -> String {
		scaled(bytesPerSecond, ["B/s", "KB/s", "MB/s", "GB/s"], decimalsUnder: 10)
	}

	/// "24.5 MB"
	public static func bytes(_ n: UInt64) -> String {
		scaled(Double(n), ["B", "KB", "MB", "GB", "TB"], decimalsUnder: 100)
	}

	/// "1:11:24", "0:42"
	public static func duration(_ secs: Int) -> String {
		let s = max(secs, 0)
		return s >= 3600
			? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
			: String(format: "%d:%02d", s / 60, s % 60)
	}

	static func join(_ v: [String], _ n: Int) -> String {
		v.prefix(n).joined(separator: ", ")
	}

	/// A peer's DNS on at most two lines: two servers at most, then how many
	/// more; then as many whole domains as @fits takes, then how many more
	public static func dns(_ p: Peer, fits: (String) -> Bool) -> String {
		if p.dns.isEmpty { return "" }
		let servers = 2 // an IPv4 and an IPv6, usually
		var head = "DNS " + join(p.dns, servers)
		if p.dns.count > servers { head += " +\(p.dns.count - servers)" }
		if p.domains.isEmpty { return head + " for all names" }
		// the first domain always, then as many as fit
		var best = ""
		for k in 1...p.domains.count {
			var line = head + " for " + join(p.domains, k)
			if k < p.domains.count { line += "  +\(p.domains.count - k) more" }
			if k > 1 && !fits(line) { break }
			best = line
		}
		return best
	}

	/// All of it, for a tooltip: a server or domain a line
	public static func dnsFull(_ p: Peer) -> String {
		var s = p.dns.joined(separator: "\n")
		if !p.dns.isEmpty { s += p.domains.isEmpty ? "\nfor all names" : "\nfor:" }
		for d in p.domains { s += "\n  " + d }
		return s
	}

	/// The name a row shows: the peer at the top of the profile is the
	/// profile's server, which status calls "profile"
	public static func name(_ p: Peer, active: String) -> String {
		p.name == "profile" && !active.isEmpty ? active : p.name
	}

	/// How a peer's traffic goes: "FULL TUNNEL", "SPLIT TUNNEL", "MESH"; or ""
	public static func tag(_ p: Peer) -> String {
		if p.isMesh { return "MESH" }
		if p.redirect { return "FULL TUNNEL" }
		return p.isUp ? "SPLIT TUNNEL" : ""
	}

	/// The right side of a row that is not up: "connecting…", "retry in 7 s"
	public static func state(_ p: Peer) -> String {
		switch p.state {
		case "connecting": return "connecting…"
		case "down" where p.retry >= 0: return "retry in \(p.retry) s"
		default: return p.state
		}
	}

	/// What the session does for the whole system, in a line
	public static func banner(_ m: Model) -> String {
		var s = ""
		for p in m.peers where p.redirect && p.isUp {
			s = "Full tunnel via " + name(p, active: m.active)
		}
		if m.dnsBlock { s += (s.isEmpty ? "" : " · ") + "DNS locked to the tunnel" }
		return s
	}

	static func rank(_ p: Peer) -> Int {
		if p.redirect { return 0 }
		if p.isUp { return p.isMesh ? 2 : 1 }
		if p.state == "connecting" { return 3 }
		return 4
	}

	/// The order of the rows: the server carrying all traffic, servers up,
	/// mesh peers up, connecting, the rest; then by name.  Not by traffic:
	/// rows would jump about.
	public static func sorted(_ peers: [Peer]) -> [Peer] {
		peers.enumerated().sorted { a, b in
			let ra = rank(a.element), rb = rank(b.element)
			if ra != rb { return ra < rb }
			if a.element.name != b.element.name { return a.element.name < b.element.name }
			return a.offset < b.offset
		}.map(\.element)
	}

	/// A peer's row's details: where, its addresses, its DNS
	public static func details(_ p: Peer, dns: String) -> String {
		var t = p.remote.isEmpty ? "no address yet" : p.remote + " / " + p.proto
		if p.uptime >= 0 { t += "   up " + duration(p.uptime) }
		if !p.vpn4.isEmpty || !p.vpn6.isEmpty {
			t += "\n" + p.vpn4 + (p.vpn4.isEmpty || p.vpn6.isEmpty ? "" : "   ") + p.vpn6
		}
		if !dns.isEmpty { t += "\n" + dns }
		return t
	}

	/// A peer's row in words, for VoiceOver
	public static func said(_ p: Peer, active: String, open: Bool) -> String {
		var s = name(p, active: active)
		let t = tag(p)
		if !t.isEmpty { s += ", " + t }
		s += p.isUp ? ", down \(rate(p.rate.rx)), up \(rate(p.rate.tx))" : ", " + state(p)
		if !open { return s + ", collapsed" }
		let full = details(p, dns: "")
			.replacingOccurrences(of: "\n", with: ", ")
			.replacingOccurrences(of: "   ", with: ", ")
		s += ", " + full
		if !p.dns.isEmpty {
			s += ", DNS " + p.dns.joined(separator: ", ")
			s += p.domains.isEmpty ? ", for all names" : ", for " + p.domains.joined(separator: ", ")
		}
		return s
	}
}
