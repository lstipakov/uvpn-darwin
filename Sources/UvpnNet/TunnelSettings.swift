// SPDX-License-Identifier: MPL-2.0
//
// UvpnNet: a net-set as the packet tunnel's settings, in plain values
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

/// What the tunnel is set to on iOS and macOS for one set: the values a
/// NEPacketTunnelNetworkSettings takes, without NetworkExtension, so the
/// rules are tested on their own.
///
/// - A family carries traffic only with an address of its own: its routes
///   are dropped otherwise (uvpn's platform contract: "a family without
///   one stays out of the tunnel").
/// - A redirect is the family's default route; a bypassed peer an
///   excluded host route, so the tunnel's own packets do not loop.
/// - The first DNS record wins: its servers, for its domains, or for all
///   names without any.  A set without DNS sends no DNS over the tunnel.
/// - dns-block has no equivalent: with DNS for all names the system
///   resolver uses the tunnel already.
public struct TunnelSettings: Hashable, Sendable {
    public struct Route: Hashable, Sendable {
        public let destination: String
        /// IPv4: the subnet mask; IPv6: the prefix length.
        public let prefixLength: Int
        public let gateway: String?

        /// The family's default route.
        public var isDefault: Bool { prefixLength == 0 }
    }

    public struct Family: Hashable, Sendable {
        public var addresses: [String] = []
        public var prefixLengths: [Int] = []
        public var includedRoutes: [Route] = []
        public var excludedRoutes: [Route] = []
    }

    public struct DNS: Hashable, Sendable {
        public let servers: [String]
        /// nil: for all names.
        public let matchDomains: [String]?
    }

    /// The peer the tunnel reports to the system as its server.
    public var remoteAddress: String
    public var ipv4: Family?
    public var ipv6: Family?
    public var dns: DNS?

    /// The settings for @set, nil for the empty set: no tunnel.
    public init?(_ set: NetSet) {
        if set.isEmpty { return nil }
        // the system wants one; the first peer kept outside is the best
        // there is, else the tunnel names none in particular
        remoteAddress = set.bypass.first?.text ?? "127.0.0.1"
        ipv4 = Self.family(.v4, of: set)
        ipv6 = Self.family(.v6, of: set)
        dns = set.dns.first.map {
            DNS(servers: $0.servers.map(\.text),
                matchDomains: $0.domains.isEmpty ? nil : $0.domains)
        }
    }

    private static func family(_ fam: IPAddress.Family, of set: NetSet) -> Family? {
        var f = Family()
        for a in set.addresses where a.family == fam {
            f.addresses.append(a.address.text)
            f.prefixLengths.append(a.length)
        }
        guard !f.addresses.isEmpty else { return nil }
        for r in set.routes where r.destination.family == fam {
            f.includedRoutes.append(Route(destination: r.destination.address.text,
                                          prefixLength: r.destination.length,
                                          gateway: r.gateway?.text))
        }
        for r in set.redirects where r.family == fam {
            f.includedRoutes.append(Route(destination: fam == .v4 ? "0.0.0.0" : "::",
                                          prefixLength: 0, gateway: r.gateway?.text))
        }
        for b in set.bypass where b.family == fam {
            f.excludedRoutes.append(Route(destination: b.text, prefixLength: b.maxPrefix,
                                          gateway: nil))
        }
        return f
    }
}

extension TunnelSettings {
    /// The dotted mask of an IPv4 prefix length, as NEIPv4Settings takes it.
    public static func ipv4Mask(_ length: Int) -> String {
        let bits: UInt32 = length == 0 ? 0 : ~UInt32(0) << UInt32(32 - length)
        return [24, 16, 8, 0].map { String((bits >> UInt32($0)) & 0xff) }.joined(separator: ".")
    }
}
