// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

#if os(macOS)
import Foundation
import Testing
import UvpnNet
@testable import UvpnManaged

/// What the agent tells a client.
final class Heard: NSObject, AgentEvents, @unchecked Sendable {
    private let lock = NSLock()
    private var all: [[String: String]] = []
    var changes: [[String: String]] { lock.withLock { all } }
    func changed(_ fields: [String: String]) { lock.withLock { all.append(fields) } }
    func logged(_ lines: [String]) {}
}

@MainActor
@Suite struct AgentServing {
    /// Wait (2 s at most) for @done.
    private func until(_ done: () -> Bool) async throws -> Bool {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(5)) }
        return done()
    }

    @Test func nothingBeforeHello() async throws {
        let provider = Recorder()
        let host = ProviderHost(provider: provider, tunnel: FakeTunnel(), services: .none, log: { _ in })
        let listener = NSXPCListener.anonymous()
        let server = AgentServer(host: host, app: "io.uvpn.test", listener: listener)
        server.start()
        host.start()
        #expect(try await until { provider.link.withLock { $0 } != nil })

        let heard = Heard()
        let c = NSXPCConnection(listenerEndpoint: listener.endpoint)
        c.remoteObjectInterface = NSXPCInterface(with: AgentService.self)
        c.exportedInterface = NSXPCInterface(with: AgentEvents.self)
        c.exportedObject = heard
        c.resume()
        defer { c.invalidate() }

        // a connection that has not said hello hears nothing
        provider.send(.request("account-set", id: "1", [("state", "signed-out")]))
        #expect(try await until { host.status["account"] == "signed-out" })
        try await Task.sleep(for: .milliseconds(200))
        #expect(heard.changes.isEmpty)

        // hello: the fields now, then each change
        let proxy = try #require(c.remoteObjectProxy as? AgentService)
        let fields: [String: String] = await withCheckedContinuation { k in
            proxy.hello { fields, _ in k.resume(returning: fields) }
        }
        #expect(fields["account"] == "signed-out")
        provider.send(.request("account-set", id: "2", [("state", "signed-in"), ("user", "ann")]))
        #expect(try await until { heard.changes.last?["account"] == "signed-in" })
    }
}

@Suite struct AgentTrust {
    @Test func signedPeer() {
        #expect(Agent.peer("io.uvpn.macos.agent", team: "ABCDE12345") == .signed(
            "anchor apple generic and certificate leaf[subject.OU] = \"ABCDE12345\""
            + " and identifier \"io.uvpn.macos.agent\""))
    }

    @Test func onlyIdentifiersInARequirement() {
        #expect(Agent.peer("x\" or identifier \"y", team: "ABCDE12345") == .nobody)
        #expect(Agent.peer("io.uvpn.macos.agent", team: "AB\" or 1") == .nobody)
        #expect(Agent.peer("", team: "ABCDE12345") == .nobody)
        #expect(Agent.isIdentifier("ai.cipherscale.vpn-2.macos"))
    }

    @Test func unsignedPeer() {
        // a test build is a debug build: anyone; a release build: no one
        #expect(Agent.peer("io.uvpn.macos.agent", team: nil) == .anyone)
    }
}

#endif
