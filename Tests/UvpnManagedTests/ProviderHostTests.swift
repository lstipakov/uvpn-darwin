// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Synchronization
import Testing
import UvpnNet
@testable import UvpnManaged

/// Records what the host sends it; sends what a test tells it to.
final class Recorder: Provider {
    let got = Mutex<[Message]>([])
    let link = Mutex<ProviderLink?>(nil)

    func start(link: ProviderLink) { self.link.withLock { $0 = link } }
    func receive(_ msg: Message) { got.withLock { $0.append(msg) } }

    func send(_ m: Message) { link.withLock { $0 }?.send(m) }
    func has(_ match: (Message) -> Bool) -> Bool { got.withLock { $0.contains(where: match) } }
}

@MainActor
final class FakeTunnel: ManagedTunnel {
    var phase = TunnelPhase.down
    var started: [Data] = []
    var stops = 0
    var forgot = 0

    func startManaged(_ profile: Data) { started.append(profile) }
    /// the profile the test says runs
    var running: Data?
    func runs(_ profile: Data) -> Bool { running == profile }
    func stopTunnel() { stops += 1 }
    func forgetManaged() { forgot += 1 }
}

/// Wait until @cond holds, a second at most.
@MainActor
private func until(_ cond: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if cond() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return cond()
}

@MainActor
@Suite struct ProviderHosting {
    let provider = Recorder()
    let tunnel = FakeTunnel()
    let host: ProviderHost
    let profile = Data("client\nremote vpn.example.com 1194\n".utf8)

    init() {
        host = ProviderHost(provider: provider, tunnel: tunnel, services: .none, log: { _ in })
    }

    private func started() async -> Bool {
        host.start()
        return await until { provider.link.withLock { $0 } != nil }
    }

    private func set(_ p: TunnelPhase, failure: String? = nil) {
        tunnel.phase = p
        host.tunnelChanged(p, failure: failure)
    }

    @Test func signInThenConnect() async {
        #expect(await started())
        #expect(host.status["account"] == "starting")
        #expect(await until { provider.has { $0["ev"] == "tunnel" && $0["state"] == "down" } })

        provider.send(.request("account-set", id: "1", [("state", "signed-out")]))
        #expect(await until { host.status["account"] == "signed-out" })
        #expect(host.status["state"] == "disconnected")
        #expect(host.status["tunnel-owner"] == "none")

        host.press("sign-in")
        #expect(host.status["account"] == "signing-in")
        #expect(await until { provider.has { $0["ev"] == "user" && $0["action"] == "sign-in" } })

        provider.send(.request("account-set", id: "2", [("state", "signed-in"), ("user", "ann")]))
        provider.send(.request("tunnel-up", id: "3", body: profile))
        #expect(await until { tunnel.started == [profile] })
        #expect(host.status["state"] == "connecting")
        #expect(host.status["tunnel-owner"] == "self")

        set(TunnelPhase(.connecting, managed: true))
        set(TunnelPhase(.up, managed: true))
        #expect(host.status["state"] == "connected")
        #expect(await until { provider.has { $0["ev"] == "tunnel" && $0["state"] == "up" && $0["owner"] == "self" } })
    }

    @Test func aTunnelThatOutlivedTheHostIsToldUp() async {
        // up when the host is made: the app started again (iOS), or the
        // agent
        tunnel.phase = TunnelPhase(.up, managed: true)
        tunnel.started = [profile]
        tunnel.running = profile
        #expect(await started())
        #expect(await until { provider.has { $0["ev"] == "tunnel" && $0["state"] == "up" } })
        #expect(!provider.has { $0["ev"] == "tunnel" && $0["state"] == "down" })

        // the provider's start with that very profile replaces nothing
        provider.send(.request("account-set", id: "1", [("state", "signed-in"), ("user", "ann")]))
        provider.send(.request("tunnel-up", id: "2", body: profile))
        #expect(await until { provider.has { $0["id"] == "2" } })
        #expect(tunnel.started == [profile] && tunnel.stops == 0)
        #expect(host.status["state"] == "connected")
    }

    @Test func disconnectHolds() async {
        #expect(await started())
        provider.send(.request("account-set", id: "1", [("state", "signed-in")]))
        provider.send(.request("tunnel-up", id: "2", body: profile))
        #expect(await until { tunnel.started.count == 1 })
        set(TunnelPhase(.up, managed: true))

        host.press("disconnect")
        #expect(tunnel.stops == 1)
        #expect(host.status["state"] == "disconnecting")
        set(.down)
        #expect(host.status["state"] == "disconnected")
        #expect(host.status["tunnel-reason"] == "user")
        #expect(await until { provider.has { $0["ev"] == "user" && $0["action"] == "disconnect" } })

        provider.send(.request("tunnel-up", id: "3", body: profile))
        #expect(await until { provider.has { $0["id"] == "3" && $0["errno"] == "EPERM" } })
        #expect(tunnel.started.count == 1)
    }

    @Test func stoppedElsewhereIsTheUsers() async {
        #expect(await started())
        provider.send(.request("account-set", id: "1", [("state", "signed-in")]))
        provider.send(.request("tunnel-up", id: "2", body: profile))
        #expect(await until { tunnel.started.count == 1 })
        set(TunnelPhase(.up, managed: true))
        // turned off in Settings: no failure, not the host's stop
        set(.down)
        #expect(await until { provider.has { $0["ev"] == "user" && $0["action"] == "disconnect" } })
        provider.send(.request("tunnel-up", id: "3", body: profile))
        #expect(await until { provider.has { $0["id"] == "3" && $0["errno"] == "EPERM" } })
    }

    @Test func aStopBeforeTheTunnelIsSeenEnds() async {
        #expect(await started())
        provider.send(.request("account-set", id: "1", [("state", "signed-in")]))
        provider.send(.request("tunnel-up", id: "2", body: profile))
        #expect(await until { tunnel.started.count == 1 })
        // connecting, before the host is told
        tunnel.phase = TunnelPhase(.connecting, managed: true)
        host.press("disconnect")
        #expect(tunnel.stops == 1)
        set(.down)
        #expect(host.status["state"] == "disconnected")
        // later, from Settings: not taken for a stop going on
        set(TunnelPhase(.up, managed: true))
        #expect(host.status["state"] == "connected")
    }

    @Test func failureIsShown() async {
        #expect(await started())
        provider.send(.request("account-set", id: "1", [("state", "signed-in")]))
        provider.send(.request("tunnel-up", id: "2", body: profile))
        #expect(await until { tunnel.started.count == 1 })
        set(.down, failure: "the engine refused the profile")
        #expect(host.status["tunnel-reason"] == "error")
        #expect(host.status["tunnel-text"] == "the engine refused the profile")
        #expect(host.status["state"] == "disconnected")
        #expect(await until { provider.has { $0["ev"] == "tunnel" && $0["error"] == "the engine refused the profile" } })
    }

    @Test func profilesChecked() async {
        #expect(await started())
        provider.send(.request("account-set", id: "1", [("state", "signed-in")]))
        provider.send(.request("tunnel-up", id: "2", body: Data("remote a 1\ntun-fd 3\n".utf8)))
        provider.send(.request("tunnel-up", id: "3", body: Data("remote a 1\nauth-user-pass\n".utf8)))
        #expect(await until { provider.has { $0["id"] == "2" && $0["errno"] == "EINVAL" } })
        #expect(await until { provider.has { $0["id"] == "3" && $0["errno"] == "EINVAL" } })
        #expect(tunnel.started.isEmpty)
        #expect(host.status["tunnel-text"] == "the profile must carry its credentials")
    }

    @Test func aProfileIsCheckedWhateverItsOp() async {
        #expect(await started())
        provider.send(.request("account-set", id: "1", [("state", "signed-in")]))
        // phost reads it as tunnel-up
        provider.send(Message([("op", "tunnel-up\r"), ("id", "2")], body: Data("remote a 1\nauth-user-pass\n".utf8)))
        #expect(await until { provider.has { $0["id"] == "2" && $0["errno"] == "EINVAL" } })
        #expect(tunnel.started.isEmpty)
    }

    @Test func theProvidersLinesAreBounded() async {
        final class Lines { var all: [String] = [] }
        let lines = Lines()
        let host = ProviderHost(provider: provider, tunnel: tunnel, services: .none, log: { lines.all.append($0) })
        host.start()
        #expect(await until { provider.link.withLock { $0 } != nil })
        for i in 0..<500 { provider.send(.request("log", id: "\(i)", [("text", "line \(i)")])) }
        #expect(await until { provider.has { $0["id"] == "499" } })
        // and the host's own: started, the first tunnel event
        #expect(lines.all.count == ProviderHost.logPerMinute + 2)
    }

    @Test func theOrganisationIsALabel() {
        #expect(ProviderHost.label("Example") == "Example")
        #expect(ProviderHost.label(nil) == "managed")
        #expect(ProviderHost.label(" \u{202E}\u{7}\n ") == "managed")
        #expect(ProviderHost.label("Ex\u{202E}ample\u{0}") == "Example")
        #expect(ProviderHost.label(String(repeating: "é", count: 100)).count == 64)
    }

    @Test func signOutForgetsTheProfile() async {
        #expect(await started())
        provider.send(.request("account-set", id: "1", [("state", "signed-in")]))
        provider.send(.request("tunnel-up", id: "2", body: profile))
        #expect(await until { tunnel.started.count == 1 })
        set(TunnelPhase(.up, managed: true))
        host.press("sign-out")
        #expect(tunnel.stops == 1)
        #expect(tunnel.forgot == 1)
        #expect(host.status["account"] == "signed-out")
    }

    @Test func aProviderLoggingFirstKeepsTheProfile() async {
        #expect(await started())
        provider.send(.request("log", id: "1", [("text", "starting")]))
        provider.send(.request("account-set", id: "2", [("state", "signed-in")]))
        #expect(await until { host.status["account"] == "signed-in" })
        #expect(tunnel.forgot == 0)
    }

    @Test func revokedWhileTheAppWasClosed() async {
        #expect(await started())
        provider.send(.request("log", id: "1", [("text", "starting")]))
        provider.send(.request("account-set", id: "2", [("state", "signed-out"), ("error", "revoked")]))
        #expect(await until { tunnel.forgot == 1 })
    }

    @Test func aRefusedAccountSetBeforeAnyForgets() async {
        // still at phost's first signed-out: on the safe side
        #expect(await started())
        provider.send(.request("log", id: "1", [("text", "starting")]))
        provider.send(.request("account-set", id: "2", [("state", "bogus")]))
        #expect(await until { provider.has { $0["id"] == "2" && $0["errno"] == "EINVAL" } })
        #expect(host.status["account"] == "signed-out")
        #expect(tunnel.forgot == 1)
    }

    @Test func aRevokedSessionForgetsTheProfileWithTheTunnelDown() async {
        #expect(await started())
        provider.send(.request("account-set", id: "1", [("state", "signed-in")]))
        provider.send(.request("tunnel-up", id: "2", body: profile))
        #expect(await until { tunnel.started.count == 1 })
        set(TunnelPhase(.up, managed: true))
        host.press("disconnect")
        set(.down)
        #expect(tunnel.forgot == 0)
        provider.send(.request("account-set", id: "3", [("state", "signed-out"), ("error", "revoked")]))
        #expect(await until { host.status["account"] == "signed-out" })
        #expect(tunnel.forgot == 1)
    }
}

/// The app's tunnel, answering when told: a start waits for saved(), the
/// system's state for report().
@MainActor
final class LateTunnel: ManagedTunnel {
    weak var host: ProviderHost?
    var system = TunnelPhase.State.down
    var start = ManagedStart()
    var saving: [(Int, Data)] = []
    var issued: [Data] = []
    var stops = 0

    var phase: TunnelPhase {
        start.wanted ? TunnelPhase(.connecting, managed: true) : TunnelPhase(system, managed: system != .down)
    }

    func startManaged(_ profile: Data) { saving.append((start.begin(system: system).generation, profile)) }
    func runs(_ profile: Data) -> Bool { false }

    func stopTunnel() {
        stops += 1
        start.cancel()
    }

    func forgetManaged() {}

    /// The configuration is saved: the starts on their way go on.
    func saved() {
        for (g, p) in saving where start.saved(g, at: 0, profileKept: true, enabled: true) == .go {
            issued.append(p)
        }
        saving = []
        report(at: 0)
    }

    /// A poll at @t, the system @s: the host is told.
    func report(_ s: TunnelPhase.State? = nil, at t: Double) {
        if let s { system = s }
        let failure = start.observe(system, at: t) == .failed ? "refused" : nil
        host?.tunnelChanged(phase, failure: failure)
    }
}

@MainActor
@Suite struct LateStarts {
    let provider = Recorder()
    let tunnel = LateTunnel()
    let host: ProviderHost
    let profile = Data("client\nremote vpn.example.com 1194\n".utf8)

    init() {
        host = ProviderHost(provider: provider, tunnel: tunnel, services: .none, log: { _ in })
        tunnel.host = host
    }

    private func signedIn() async -> Bool {
        host.start()
        guard await until({ provider.link.withLock { $0 } != nil }) else { return false }
        provider.send(.request("account-set", id: "1", [("state", "signed-in")]))
        return await until { host.status["account"] == "signed-in" }
    }

    @Test func aStopReachesAStartStillSaving() async {
        #expect(await signedIn())
        provider.send(.request("tunnel-up", id: "2", body: profile))
        #expect(await until { tunnel.saving.count == 1 })
        host.press("disconnect")
        #expect(tunnel.stops == 1)
        tunnel.saved()
        #expect(tunnel.issued.isEmpty)
        #expect(host.status["state"] == "disconnected")
    }

    @Test func twoTunnelUpsStartOnce() async {
        let other = Data("client\nremote other.example.com 1194\n".utf8)
        #expect(await signedIn())
        provider.send(.request("tunnel-up", id: "2", body: profile))
        provider.send(.request("tunnel-up", id: "3", body: other))
        #expect(await until { tunnel.saving.count == 2 })
        tunnel.saved()
        #expect(tunnel.issued == [other])
    }

    @Test func aStartRefusedUnseenFails() async {
        #expect(await signedIn())
        provider.send(.request("tunnel-up", id: "2", body: profile))
        #expect(await until { tunnel.saving.count == 1 })
        tunnel.saved()
        // never seen connecting by the polls
        tunnel.report(.down, at: 1)
        #expect(host.status["state"] == "connecting")
        tunnel.report(.down, at: ManagedStart.grace)
        #expect(host.status["state"] == "disconnected")
        #expect(host.status["tunnel-reason"] == "error")
        #expect(host.status["tunnel-text"] == "refused")
    }
}

extension ProviderServices {
    /// none: a store that keeps nothing, a page never shown
    static var none: ProviderServices { ProviderServices(secrets: NoSecrets(), browser: NoBrowser()) }
}

struct NoSecrets: ProviderSecrets {
    func get(_ name: String) throws -> Data? { nil }
    func put(_ name: String, _ data: Data) -> Bool { false }
    func delete(_ name: String) -> Bool { true }
}

struct NoBrowser: ProviderBrowser {
    func open(_ url: URL, ended: @escaping @Sendable (String) -> Void) { ended("no browser") }
    func close() {}
}
