// SPDX-License-Identifier: MPL-2.0
//
// UvpnNet: the network settings uvpn commits, as uvpn_netset_format()
// writes them (uvpn's docs/PRIVSEP.md, "net-set")
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Network

/// An IPv4 or IPv6 address, kept in the canonical text form uvpn writes.
public struct IPAddress: Hashable, Sendable, CustomStringConvertible {
    public enum Family: Sendable { case v4, v6 }

    public let family: Family
    public let text: String

    public init?(_ text: String) {
        if IPv4Address(text) != nil {
            family = .v4
        } else if IPv6Address(text) != nil {
            family = .v6
        } else {
            return nil
        }
        self.text = text
    }

    /// The widest prefix of the family: 32 or 128.
    public var maxPrefix: Int { family == .v4 ? 32 : 128 }

    public var description: String { text }
}

/// An address with a prefix length, "A/P".
public struct IPPrefix: Hashable, Sendable, CustomStringConvertible {
    public let address: IPAddress
    public let length: Int

    public init?(_ text: some StringProtocol) {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let a = IPAddress(String(parts[0])),
              let p = Int(parts[1]), (0...a.maxPrefix).contains(p),
              String(p) == parts[1] else { return nil }
        address = a
        length = p
    }

    public var family: IPAddress.Family { address.family }
    public var description: String { "\(address)/\(length)" }
}

/// The complete network settings uvpn wants in force: every address,
/// route, default route, bypassed peer and DNS record.  The empty set
/// means none: the tunnel is down.
public struct NetSet: Hashable, Sendable {
    public struct Route: Hashable, Sendable {
        public let destination: IPPrefix
        /// The next hop; nil: on-link.
        public let gateway: IPAddress?
        /// The source address the route prefers, when uvpn names one.
        public let source: IPAddress?
    }

    /// The family's default route through the tunnel.
    public struct Redirect: Hashable, Sendable {
        public let family: IPAddress.Family
        public let gateway: IPAddress?
    }

    /// DNS servers, for these domains or, with none, for all names.
    public struct DNS: Hashable, Sendable {
        public let servers: [IPAddress]
        public let domains: [String]
    }

    public var addresses: [IPPrefix] = []
    public var routes: [Route] = []
    public var redirects: [Redirect] = []
    /// Peers' transport addresses, kept outside the tunnel.
    public var bypass: [IPAddress] = []
    public var dns: [DNS] = []
    /// DNS outside the tunnel blocked.
    public var dnsBlock = false

    public init() {}

    public var isEmpty: Bool { self == NetSet() }

    public struct ParseError: Error, Equatable, CustomStringConvertible {
        public let line: String
        public var description: String { "bad net-set record: \(line)" }
    }

    /// Parse the text of a set, one "key=value" record a line.  An
    /// unknown key is skipped, as a newer uvpn may add one; a known key
    /// with a bad value refuses the whole set.
    public init(text: String) throws(ParseError) {
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let eq = line.firstIndex(of: "=") else { throw ParseError(line: String(line)) }
            let key = line[..<eq]
            let words = line[line.index(after: eq)...].split(separator: " ")
            let ok: Bool
            switch key {
            case "addr": ok = addAddress(words)
            case "route": ok = addRoute(words)
            case "redirect": ok = addRedirect(words)
            case "bypass": ok = addBypass(words)
            case "dns": ok = addDNS(words)
            case "dns-block":
                ok = words == ["1"]
                dnsBlock = true
            default: ok = true
            }
            guard ok else { throw ParseError(line: String(line)) }
        }
    }

    private mutating func addAddress(_ w: [Substring]) -> Bool {
        guard w.count == 1, let p = IPPrefix(w[0]) else { return false }
        addresses.append(p)
        return true
    }

    /// "D/P[ via G][ src S]"
    private mutating func addRoute(_ w: [Substring]) -> Bool {
        guard let first = w.first, let dst = IPPrefix(first) else { return false }
        var gw: IPAddress?, src: IPAddress?
        var rest = w.dropFirst()
        while let k = rest.popFirst() {
            guard let v = rest.popFirst(), let a = IPAddress(String(v)),
                  a.family == dst.family else { return false }
            switch k {
            case "via" where gw == nil: gw = a
            case "src" where src == nil: src = a
            default: return false
            }
        }
        routes.append(Route(destination: dst, gateway: gw, source: src))
        return true
    }

    /// "4|6[ via G]"
    private mutating func addRedirect(_ w: [Substring]) -> Bool {
        let fam: IPAddress.Family
        switch w.first {
        case "4": fam = .v4
        case "6": fam = .v6
        default: return false
        }
        var gw: IPAddress?
        if w.count == 3, w[1] == "via", let a = IPAddress(String(w[2])), a.family == fam {
            gw = a
        } else if w.count != 1 {
            return false
        }
        redirects.append(Redirect(family: fam, gateway: gw))
        return true
    }

    private mutating func addBypass(_ w: [Substring]) -> Bool {
        guard w.count == 1, let a = IPAddress(String(w[0])) else { return false }
        bypass.append(a)
        return true
    }

    /// "S1[,S2...][ D1 D2...]"
    private mutating func addDNS(_ w: [Substring]) -> Bool {
        guard let first = w.first else { return false }
        var servers: [IPAddress] = []
        for s in first.split(separator: ",", omittingEmptySubsequences: false) {
            guard let a = IPAddress(String(s)) else { return false }
            servers.append(a)
        }
        dns.append(DNS(servers: servers, domains: w.dropFirst().map(String.init)))
        return true
    }
}
