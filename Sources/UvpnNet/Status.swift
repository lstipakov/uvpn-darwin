// SPDX-License-Identifier: MPL-2.0
//
// UvpnNet: what an app shows, as protocol v1 carries it
//
// uvpn's docs/STATUS.md: the session, its peers and a sign-in request.
// A host makes the fields; an app reads them, cleaned.  Fields not known
// are ignored, and a field not sent takes its default.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation

public struct SessionStatus: Equatable, Sendable {
    public enum State: String, Sendable {
        case disconnected, connecting, connected, disconnecting
    }

    public var state: State = .disconnected
    /// The profile connected or being connected.
    public var active = ""
    public var profiles: [String] = []
    /// Seconds connected, while connected.
    public var uptime: Int?
    /// DNS outside the tunnel is blocked.
    public var dnsBlock = false
    public var peers: [PeerStatus] = []
    public var auth: AuthPrompt?

    public init() {}

    /// A status reply, as an app reads it.
    public init(_ m: Message) {
        state = m["state"].flatMap(State.init(rawValue:)) ?? .disconnected
        active = Clean.text(m["active"] ?? "", max: 64)
        profiles = m.all("profile").map { Clean.text($0, max: 64) }
        uptime = number(m["uptime"])
        dnsBlock = m["dns-block"] == "1"
        peers = m.all("peer").map(PeerStatus.init(line:))
        auth = AuthPrompt(m)
    }

    /// The reply's fields, as a host makes them.
    public var message: Message {
        var m = Message([("ok", "1"), ("state", state.rawValue)])
        if !active.isEmpty { m.add("active", active) }
        profiles.forEach { m.add("profile", $0) }
        if let uptime { m.add("uptime", String(uptime)) }
        if dnsBlock { m.add("dns-block", "1") }
        peers.forEach { m.add("peer", $0.line) }
        auth?.fields.forEach { m.add($0.0, $0.1) }
        return m
    }
}

public struct PeerStatus: Equatable, Sendable {
    public var name = ""
    /// "server" or "mesh".
    public var kind = ""
    /// "connecting", "up", "down" or "waiting".
    public var state = ""
    public var remote = ""
    public var proto = ""
    /// The address remote resolved to.
    public var addr = ""
    public var vpn4 = ""
    public var vpn6 = ""
    public var rx: UInt64 = 0
    public var tx: UInt64 = 0
    /// Milliseconds since rx and tx were read.
    public var statsAge: Int?
    public var uptime: Int?
    public var redirect = false
    public var dns: [String] = []
    public var domains: [String] = []
    public var routes: [String] = []
    /// Down: seconds to the next attempt, 0 when it is due.
    public var retry: Int?

    public init() {}

    /// A peer= value: its name, then key=value fields.
    public init(line: String) {
        var tokens = line.split(separator: " ", omittingEmptySubsequences: true)[...]
        name = Clean.text(String(tokens.popFirst() ?? ""), max: 64)
        func list(_ v: Substring, _ max: Int) -> [String] {
            v.split(separator: ",").prefix(64).map { Clean.text(String($0), max: max) }
        }
        for t in tokens {
            guard let eq = t.firstIndex(of: "=") else { continue }
            let v = t[t.index(after: eq)...]
            switch t[..<eq] {
            case "kind": kind = Clean.text(String(v), max: 16)
            case "state": state = Clean.text(String(v), max: 16)
            case "remote": remote = Clean.text(String(v), max: 256)
            case "proto": proto = Clean.text(String(v), max: 16)
            case "addr": addr = Clean.text(String(v), max: 64)
            case "vpn4": vpn4 = Clean.text(String(v), max: 64)
            case "vpn6": vpn6 = Clean.text(String(v), max: 64)
            case "rx": rx = number(String(v)).map(UInt64.init) ?? 0
            case "tx": tx = number(String(v)).map(UInt64.init) ?? 0
            case "stats-age": statsAge = number(String(v))
            case "uptime": uptime = number(String(v))
            case "redirect": redirect = v == "1"
            case "dns": dns = list(v, 64)
            case "domains": domains = list(v, 253)
            case "routes": routes = list(v, 64)
            case "retry": retry = number(String(v))
            default: break
            }
        }
    }

    /// The peer= value, as a host makes it: no value holds a space.
    public var line: String {
        func word(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "_") }
        var out = [word(name)]
        func add(_ k: String, _ v: String) { if !v.isEmpty { out.append("\(k)=\(word(v))") } }
        add("kind", kind)
        add("state", state)
        add("remote", remote)
        add("proto", proto)
        add("addr", addr)
        add("vpn4", vpn4)
        add("vpn6", vpn6)
        if rx > 0 { add("rx", String(rx)) }
        if tx > 0 { add("tx", String(tx)) }
        add("stats-age", statsAge.map(String.init) ?? "")
        add("uptime", uptime.map(String.init) ?? "")
        if redirect { add("redirect", "1") }
        add("dns", dns.joined(separator: ","))
        add("domains", domains.joined(separator: ","))
        add("routes", routes.joined(separator: ","))
        add("retry", retry.map(String.init) ?? "")
        return out.joined(separator: " ")
    }
}

/// A server's request that the user sign in.
public struct AuthPrompt: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Sign in on this page; open it only as openableURL allows.
        case url(String)
        /// Answer this question; show the answer as typed only with @echo.
        case challenge(String, echo: Bool)
    }

    /// New for each request: ask once per number.
    public var seq: Int
    /// What the server calls itself.
    public var name: String
    public var peer: String
    public var kind: Kind

    public init(seq: Int, name: String, peer: String, kind: Kind) {
        self.seq = seq
        self.name = name
        self.peer = peer
        self.kind = kind
    }

    init?(_ m: Message) {
        guard let seq = number(m["auth"]) else { return nil }
        if let url = m["auth-url"] {
            kind = .url(Clean.text(url, max: 2048))
        } else if let c = m["auth-challenge"] {
            kind = .challenge(Clean.text(c, max: 1024, lines: true), echo: m["auth-echo"] == "1")
        } else {
            return nil
        }
        self.seq = seq
        name = Clean.text(m["auth-name"] ?? "", max: 64)
        peer = Clean.text(m["auth-peer"] ?? "", max: 64)
    }

    /// The page to open: only an https:// one.
    public var openableURL: URL? {
        guard case .url(let s) = kind, s.lowercased().hasPrefix("https://") else { return nil }
        return URL(string: s)
    }

    var fields: [(String, String)] {
        var f = [("auth", String(seq)), ("auth-name", name)]
        if !peer.isEmpty { f.append(("auth-peer", peer)) }
        switch kind {
        case .url(let u): f.append(("auth-url", u))
        case .challenge(let c, let echo):
            f.append(("auth-challenge", c))
            if echo { f.append(("auth-echo", "1")) }
        }
        return f
    }
}
