// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Synchronization
import Testing
import UvpnNet
@testable import UvpnKit

/// A host with a client talking to it directly, and what it passed on.
final class HostRig: Sendable {
    final class Passed: Sendable {
        let answers = Mutex<[String]>([])
        let disconnects = Mutex(0)
    }

    let passed = Passed()
    let host: StatusHost
    let client: TunnelClient

    init() {
        let passed = passed
        let host = StatusHost(profile: "work", profiles: { ["home", "work"] },
                              respond: { t in passed.answers.withLock { $0.append(t) } },
                              disconnect: { passed.disconnects.withLock { $0 += 1 } })
        self.host = host
        client = TunnelClient { await host.handle($0) }
    }
}

@Suite struct StatusHostTests {
    @Test func hello() async throws {
        #expect(try await HostRig().client.hello() == 1)
    }

    @Test func session() async throws {
        let r = HostRig()
        var s = try await r.client.status()
        #expect(s.state == .connecting)
        #expect(s.active == "work")
        #expect(s.profiles == ["home", "work"])
        #expect(s.uptime == nil)

        r.host.peers([Peer(name: "lab", remote: "lab.example:1194", proto: "udp", state: .connecting,
                           transport: "192.0.2.7"),
                      Peer(name: "node1", state: .waiting, isServer: false)])
        s = try await r.client.status()
        #expect(s.state == .connecting)
        #expect(s.peers.map(\.name) == ["lab", "node1"])
        #expect(s.peers[0].addr == "192.0.2.7")
        #expect(s.peers[1].kind == "mesh")
        #expect(s.peers[1].remote.isEmpty)

        r.host.applied(try NetSet(text: "addr=10.8.0.2/24\ndns-block=1\n"))
        r.host.peers([Peer(name: "lab", remote: "lab.example:1194", proto: "udp", state: .up,
                           redirect4: true, uptime: 5, rxBytes: 100, txBytes: 50, vpn4: "10.8.0.2",
                           dnsServers: ["10.8.0.53"], dnsDomains: ["lab.example"], routes: ["10.9.0.0/16"])])
        s = try await r.client.status()
        #expect(s.state == .connected)
        #expect(s.uptime == 0)
        #expect(s.dnsBlock)
        let p = try #require(s.peers.first)
        #expect(p.state == "up")
        #expect(p.rx == 100 && p.tx == 50)
        #expect(p.redirect)
        #expect(p.vpn4 == "10.8.0.2")
        #expect(p.dns == ["10.8.0.53"] && p.domains == ["lab.example"])
        #expect(p.routes == ["10.9.0.0/16"])
        #expect(p.uptime == 5)
        #expect(p.statsAge != nil)

        r.host.peers([Peer(name: "lab", state: .down, retryIn: 30)])
        s = try await r.client.status()
        #expect(s.state == .connecting)
        #expect(s.uptime == nil)
        #expect(s.peers.first?.retry == 30)
        #expect(s.peers.first?.rx == 0)

        try await r.client.disconnect()
        #expect(r.passed.disconnects.withLock { $0 } == 1)
        #expect(try await r.client.status().state == .disconnecting)
        r.host.peers([])
        #expect(try await r.client.status().state == .disconnecting)

        r.host.exited()
        s = try await r.client.status()
        #expect(s.state == .disconnected)
        #expect(s.active.isEmpty)
        #expect(!s.dnsBlock)
        #expect(s.peers.isEmpty)
    }

    @Test func signIn() async throws {
        let r = HostRig()
        r.host.peers([Peer(name: "lab", state: .connecting)])
        r.host.authPending(AuthRequest(peer: "lab", extra: "CR_TEXT:R,E:Your PIN?", timeout: 60))
        let a = try #require(try await r.client.status().auth)
        #expect(a.kind == .challenge("Your PIN?", echo: true))
        #expect(a.name == "lab" && a.peer == "lab")

        try await r.client.respond("1234")
        #expect(r.passed.answers.withLock { $0 } == ["1234"])
        await #expect(throws: TunnelClient.Failure.self) {
            try await r.client.respond(String(repeating: "x", count: 512))
        }

        // a new request, a new number
        r.host.authPending(AuthRequest(peer: "lab", extra: "WEB_AUTH::https://sso.example/", timeout: 60))
        let b = try #require(try await r.client.status().auth)
        #expect(b.seq > a.seq)
        #expect(b.openableURL == URL(string: "https://sso.example/"))

        // still connecting: it stays; up: it goes
        r.host.peers([Peer(name: "lab", state: .connecting)])
        #expect(try await r.client.status().auth != nil)
        r.host.peers([Peer(name: "lab", state: .up)])
        #expect(try await r.client.status().auth == nil)

        // a kind not known is not shown
        r.host.peers([Peer(name: "lab", state: .connecting)])
        r.host.authPending(AuthRequest(peer: "lab", extra: "SOMETHING:else", timeout: 60))
        #expect(try await r.client.status().auth == nil)
    }

    @Test func signInGoesWithItsPeer() async throws {
        let r = HostRig()
        r.host.peers([Peer(name: "lab", state: .connecting)])
        r.host.authPending(AuthRequest(peer: "lab", extra: "OPEN_URL:https://a.example/", timeout: 60))
        r.host.peers([])
        #expect(try await r.client.status().auth == nil)
    }

    @Test func log() async throws {
        let r = HostRig()
        var l = try await r.client.log(since: 0)
        #expect(l.lines.isEmpty && l.next == 0 && l.epoch > 0)

        for i in 1...3 { r.host.log("line \(i)") }
        l = try await r.client.log(since: 0)
        #expect(l.lines == ["line 1", "line 2", "line 3"])
        #expect(l.next == 3)
        l = try await r.client.log(since: 2)
        #expect(l.lines == ["line 3"])

        // waiting: answered by the next line
        let host = r.host
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            host.log("line 4")
        }
        let start = ContinuousClock.now
        l = try await r.client.log(since: 3, wait: .seconds(5))
        #expect(l.lines == ["line 4"])
        #expect(ContinuousClock.now - start < .seconds(3))

        // waiting for nothing: an empty reply at the end of the wait
        l = try await r.client.log(since: 4, wait: .milliseconds(200))
        #expect(l.lines.isEmpty && l.next == 4)
    }

    // an app after a reconnect asks from the old epoch's next
    @Test func logSincePastTheEnd() async throws {
        let r = HostRig()
        r.host.log("only")
        var l = try await r.client.log(since: 50)
        #expect(l.lines.isEmpty && l.next == 1)
        let start = ContinuousClock.now
        l = try await r.client.log(since: 50, wait: .seconds(5))
        #expect(l.lines.isEmpty && l.next == 1)
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    @Test func logKeepsTheLast() async throws {
        let r = HostRig()
        for i in 0..<(StatusHost.logKept + 10) { r.host.log("l\(i)") }
        let l = try await r.client.log(since: 0)
        #expect(l.lines.first == "l10")
        #expect(l.lines.count == StatusHost.logPerReply)
        #expect(l.next == 10 + UInt64(StatusHost.logPerReply))
    }

    @Test func refused() async throws {
        let r = HostRig()
        let reply = try Message(data: await r.host.handle(Message([("cmd", "add"), ("name", "x")]).data))
        #expect(reply["ok"] == "0")
        #expect(reply["error"] == "unknown command: add")
    }
}
