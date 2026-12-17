// SPDX-License-Identifier: MPL-2.0
//
// UvpnKit: a peer and a sign-in request, as the engine reports them
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Darwin
import UvpnEngine

/// One peer of the running profile: a server pulled from, or a mesh peer.
public struct Peer: Hashable, Sendable {
    public enum State: String, Sendable {
        case down, connecting, up
        /// A <peer> without remotes, not connected.
        case waiting
    }

    public var name = ""
    /// The transport address in use, "host:port"; "" without one.
    public var remote = ""
    /// "udp" or "tcp".
    public var proto = ""
    public var state = State.down
    public var isServer = true
    public var redirect4 = false
    public var redirect6 = false
    public var uptime: UInt32 = 0
    /// Down: seconds to the next attempt, 0 if none.
    public var retryIn: UInt32 = 0
    public var rxBytes: UInt64 = 0
    public var txBytes: UInt64 = 0
    public var rxPackets: UInt64 = 0
    public var txPackets: UInt64 = 0
    /// The address its session's remote resolved to, while it has one.
    public var transport: String?
    /// Up: its VPN addresses.
    public var vpn4: String?
    public var vpn6: String?
    /// Up: a server's pushed addresses or a mesh peer's VPN addresses,
    /// "addr/prefix"; what a server pushed: DNS servers and the domains
    /// they are for; its routes or the networks behind it.
    public var addresses: [String] = []
    public var dnsServers: [String] = []
    public var dnsDomains: [String] = []
    public var routes: [String] = []
}

extension Peer {
    init(_ p: uvpn_peer) {
        self.init()
        func str(_ s: UnsafePointer<CChar>?) -> String? { s.map { String(cString: $0) } }
        func list(_ s: UnsafePointer<CChar>?) -> [String] {
            str(s).map { $0.split(separator: ",").map(String.init) } ?? []
        }
        name = str(p.name) ?? ""
        remote = str(p.remote) ?? ""
        proto = str(p.proto) ?? ""
        switch p.state {
        case UVPN_PEER_UP: state = .up
        case UVPN_PEER_CONNECTING: state = .connecting
        case UVPN_PEER_WAITING: state = .waiting
        default: state = .down
        }
        isServer = p.server
        redirect4 = p.redirect4
        redirect6 = p.redirect6
        uptime = p.uptime_secs
        retryIn = p.retry_secs
        rxBytes = p.rx_bytes
        txBytes = p.tx_bytes
        rxPackets = p.rx_pkts
        txPackets = p.tx_pkts
        transport = p.transport.flatMap(numericHost)
        vpn4 = str(p.vpn4)
        vpn6 = str(p.vpn6)
        addresses = list(p.addr)
        dnsServers = list(p.dns)
        dnsDomains = list(p.domains)
        routes = list(p.routes)
    }
}

private func numericHost(_ sa: UnsafePointer<sockaddr>) -> String? {
    // a dual-stack socket's IPv4 peer: shown as IPv4
    if sa.pointee.sa_family == sa_family_t(AF_INET6) {
        let b = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
            withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) }
        }
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff {
            return b[12...].map(String.init).joined(separator: ".")
        }
    }
    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count),
                      nil, 0, NI_NUMERICHOST) == 0 else { return nil }
    return host.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
}

/// A server's request that the user sign in off-band, as uvpn passes it.
public struct AuthRequest: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Open this page (WEB_AUTH, OPEN_URL).
        case url(String)
        /// Ask this question, then answer with Engine.respond(_:) (CR_TEXT).
        case challenge(String, echo: Bool)
        /// A kind uvpn passed on that this version does not know.
        case unknown(String)
    }

    public var peer: String
    public var kind: Kind
    /// Seconds the user has before uvpn gives up on the session.
    public var timeout: UInt32

    /// @extra is the server's INFO_PRE payload:
    /// "WEB_AUTH:<flags>:<url>", "OPEN_URL:<url>" or
    /// "CR_TEXT:<flags>:<challenge>", flags holding "E" to echo.
    init(peer: String, extra: String, timeout: UInt32) {
        self.peer = peer
        self.timeout = timeout
        let parts = extra.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        switch parts.first {
        case "WEB_AUTH" where parts.count == 3:
            kind = .url(String(parts[2]))
        case "OPEN_URL" where parts.count >= 2:
            kind = .url(String(extra.dropFirst("OPEN_URL:".count)))
        case "CR_TEXT" where parts.count == 3:
            kind = .challenge(String(parts[2]), echo: parts[1].contains("E"))
        default:
            kind = .unknown(extra)
        }
    }
}
