// SPDX-License-Identifier: MPL-2.0
//
// UvpnKit: a packet tunnel's side of protocol v1
//
// The host of uvpn's docs/STATUS.md: it keeps the session's status from
// what the engine reports and answers the app's requests, which arrive
// through NEPacketTunnelProvider.handleAppMessage.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Synchronization
import UvpnNet

public final class StatusHost: Sendable {
    /// Log lines kept, and sent at most in one reply.
    static let logKept = 2000
    static let logPerReply = 500

    private struct State {
        var state: SessionStatus.State = .connecting
        var connectedSince: ContinuousClock.Instant?
        var peers: [Peer] = []
        var peersAt: ContinuousClock.Instant?
        var dnsBlock = false
        // new for each request, across restarts of the extension too
        var authSeq = Int(Date().timeIntervalSince1970)
        var auth: (prompt: AuthPrompt, until: ContinuousClock.Instant?)?
        var log: [String] = []
        var logNext: UInt64 = 0
    }

    private let profile: String
    private let profiles: @Sendable () -> [String]
    private let respond: @Sendable (String) -> Void
    private let disconnect: @Sendable () -> Void
    private let epoch = UInt64(UInt32.random(in: 1...UInt32.max))
    private let s = Mutex(State())

    /// The session of @profile, starting.  @profiles lists every profile
    /// the user can connect; @respond passes a challenge's answer to the
    /// engine (Engine.respond); @disconnect ends the tunnel.
    public init(profile: String,
                profiles: @escaping @Sendable () -> [String],
                respond: @escaping @Sendable (String) -> Void,
                disconnect: @escaping @Sendable () -> Void) {
        self.profile = profile
        self.profiles = profiles
        self.respond = respond
        self.disconnect = disconnect
    }

    // MARK: what the engine reports (Engine.Events)

    public func applied(_ set: NetSet) { s.withLock { $0.dnsBlock = set.dnsBlock } }

    public func peers(_ peers: [Peer]) {
        let now = ContinuousClock.now
        s.withLock { s in
            s.peers = peers
            s.peersAt = now
            if s.state != .disconnecting && s.state != .disconnected {
                let up = peers.contains { $0.state == .up }
                s.state = up ? .connected : .connecting
                s.connectedSince = up ? s.connectedSince ?? now : nil
            }
            // a request lasts until its peer is up, down or gone
            if let a = s.auth, !peers.contains(where: { $0.name == a.prompt.peer && $0.state == .connecting }) {
                s.auth = nil
            }
        }
    }

    public func authPending(_ r: AuthRequest) {
        let kind: AuthPrompt.Kind
        switch r.kind {
        case .url(let u): kind = .url(u)
        case .challenge(let c, let echo): kind = .challenge(c, echo: echo)
        case .unknown: return
        }
        s.withLock { s in
            s.authSeq += 1
            s.auth = (AuthPrompt(seq: s.authSeq, name: r.peer, peer: r.peer, kind: kind),
                      r.timeout > 0 ? .now + .seconds(r.timeout) : nil)
        }
    }

    public func log(_ line: String) {
        s.withLock { s in
            s.log.append(line)
            s.logNext += 1
            if s.log.count > Self.logKept { s.log.removeFirst(s.log.count - Self.logKept) }
        }
    }

    /// The engine has exited.
    public func exited() {
        s.withLock { s in
            s.state = .disconnected
            s.connectedSince = nil
            s.peers = []
            s.auth = nil
        }
    }

    // MARK: the app's requests

    /// The reply to @request.
    public func handle(_ request: Data) async -> Data {
        do {
            return try await reply(Request(Message(data: request))).data
        } catch {
            return Message([("ok", "0"), ("error", "\(error)")]).data
        }
    }

    private func reply(_ r: Request) async throws(ProtocolError) -> Message {
        switch r {
        case .hello:
            return Message([("ok", "1"), ("version", "1")])
        case .status:
            return status().message
        case .disconnect:
            s.withLock { if $0.state != .disconnected { $0.state = .disconnecting } }
            disconnect()
            return Message([("ok", "1")])
        case .crResponse(let text):
            guard text.utf8.count <= 511 else { throw ProtocolError("cr-response: longer than 511 bytes") }
            respond(text)
            return Message([("ok", "1")])
        case .log(let since, let wait):
            if let wait {
                let end = ContinuousClock.now + .milliseconds(min(wait, 10_000))
                // past the end (another epoch's since): answered at once
                while s.withLock({ $0.logNext == since }) && .now < end {
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            return logReply(since: since)
        }
    }

    func status() -> SessionStatus {
        let now = ContinuousClock.now
        let names = profiles()
        return s.withLock { s in
            if let a = s.auth, let until = a.until, now >= until { s.auth = nil }
            var st = SessionStatus()
            st.state = s.state
            st.active = s.state == .disconnected ? "" : profile
            st.profiles = names
            st.uptime = s.connectedSince.map { Int((now - $0).components.seconds) }
            st.dnsBlock = s.dnsBlock && s.state != .disconnected
            let age = s.peersAt.map { Int((now - $0) / .milliseconds(1)) }
            st.peers = s.peers.map { PeerStatus($0, statsAge: age) }
            st.auth = s.auth?.prompt
            return st
        }
    }

    private func logReply(since: UInt64) -> Message {
        s.withLock { s in
            let first = s.logNext - UInt64(s.log.count)
            let from = min(max(since, first), s.logNext)
            let lines = s.log[Int(from - first)...].prefix(Self.logPerReply)
            let body = lines.map { $0 + "\n" }.joined()
            return Message([("ok", "1"), ("next", String(from + UInt64(lines.count))),
                            ("epoch", String(epoch))], body: Data(body.utf8))
        }
    }
}

extension PeerStatus {
    /// @p as the status shows it; @statsAge: ms since the engine reported.
    init(_ p: Peer, statsAge: Int?) {
        self.init()
        name = p.name
        kind = p.isServer ? "server" : "mesh"
        state = p.state.rawValue
        if p.state != .waiting {
            remote = p.remote
            proto = p.proto
        }
        addr = p.transport ?? ""
        if p.state == .up {
            vpn4 = p.vpn4 ?? ""
            vpn6 = p.vpn6 ?? ""
            rx = p.rxBytes
            tx = p.txBytes
            self.statsAge = statsAge
            uptime = Int(p.uptime)
            redirect = p.redirect4 || p.redirect6
            dns = p.dnsServers
            domains = p.dnsServers.isEmpty ? [] : p.dnsDomains
            routes = p.routes
        }
        if p.state == .down { retry = Int(p.retryIn) }
    }
}
