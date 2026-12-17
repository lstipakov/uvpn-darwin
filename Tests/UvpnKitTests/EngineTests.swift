// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import NetworkExtension
import Testing
import UvpnNet
@testable import UvpnKit

// One engine per process: every test that runs one runs alone.
@Suite(.serialized) struct EngineTests {
    @Test func startStopRestart() async throws {
        let dir = try TestDir()
        defer { dir.remove() }
        // a peer that never answers: the engine runs, waiting for it
        let conf = try dir.writeConfig(node: "A", addr: "10.98.0.1", port: 11951,
                                       peer: "B", dial: 11959)
        let rec = Recorder()
        let engine = Engine(flow: TestFlow(address: [10, 98, 0, 1]), events: rec.events)

        for run in 1...2 {
            let before = rec.applied.count
            try engine.start(config: conf)
            #expect(await eventually(10) { rec.applied.count > before }, "run \(run): no commit")
            #expect(rec.applied.last?.addresses.map(\.description) == ["10.98.0.1/32"],
                    "run \(run)")

            // the process holds one engine
            let other = Engine(flow: TestFlow(address: []), events: Recorder().events)
            #expect(throws: Engine.Error.busy) { try other.start(config: conf) }

            #expect(await engine.stop() == 0)
            #expect(rec.applied.last?.isEmpty == true, "run \(run): no empty set at the end")
        }
    }

    // uvpn clears a stop asked before it runs: stop() must ask again
    @Test(.timeLimit(.minutes(1))) func stopRightAfterStart() async throws {
        let dir = try TestDir()
        defer { dir.remove() }
        let conf = try dir.writeConfig(node: "A", addr: "10.98.0.1", port: 11981,
                                       peer: "B", dial: 11989)
        let engine = Engine(flow: TestFlow(address: [10, 98, 0, 1]), events: Recorder().events)
        for _ in 1...5 {
            try engine.start(config: conf)
            #expect(await engine.stop() == 0)
        }
    }

#if os(macOS)
    // embed-host runs on the Mac, as a process of its own
    @Test(.enabled(if: ProcessInfo.processInfo.environment["UVPN_EMBED_HOST"] != nil,
                   "UVPN_EMBED_HOST names uvpn's embed-host"))
    func tunnelToEmbedHost() async throws {
        let dir = try TestDir()
        defer { dir.remove() }
        let a = try dir.writeConfig(node: "A", addr: "10.98.0.1", port: 11961, peer: "B", dial: 11962)
        let b = try dir.writeConfig(node: "B", addr: "10.98.0.2", port: 11962, peer: "A")

        // the far end: uvpn's own embedded host, answering pings
        let far = Process()
        far.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["UVPN_EMBED_HOST"]!)
        far.arguments = [b, "10.98.0.1", "3"]
        let farLog = dir.url.appendingPathComponent("B.log")
        FileManager.default.createFile(atPath: farLog.path, contents: nil)
        far.standardOutput = try FileHandle(forWritingTo: farLog)
        far.standardError = far.standardOutput
        try far.run()
        defer { if far.isRunning { far.terminate() } }

        let us: [UInt8] = [10, 98, 0, 1], them: [UInt8] = [10, 98, 0, 2]
        let rec = Recorder()
        let flow = TestFlow(address: us)
        let rig = HostRig()
        var events = rec.events
        events.peers = { rig.host.peers($0) }
        let engine = Engine(flow: flow, events: events)
        try engine.start(config: a)

        let routed = await eventually(20) {
            rec.applied.last?.routes.contains { $0.destination.description == "10.98.0.2/32" } == true
        }
        #expect(routed, "no route to the far end: \(rec.log.suffix(5))")

        flow.inject((1...3).map { ICMP.echo(src: us, dst: them, seq: UInt16($0)) })
        let replies = { flow.written.compactMap(ICMP.parse).filter { $0.type == 0 && $0.src == them } }
        #expect(await eventually(10) { replies().count >= 3 },
                "\(replies().count) of 3 replies; far end: \((try? String(contentsOf: farLog, encoding: .utf8)) ?? "")")
        #expect(Set(replies().map(\.seq)) == [1, 2, 3])

        // the app's view, from the engine's peer reports
        var st = try await rig.client.status()
        for _ in 0..<50 where st.peers.first?.rx ?? 0 == 0 {
            try await Task.sleep(for: .milliseconds(100))
            st = try await rig.client.status()
        }
        #expect(st.state == .connected)
        let peer = try #require(st.peers.first)
        #expect(peer.name == "node-B" && peer.kind == "mesh" && peer.state == "up")
        #expect(peer.remote == "127.0.0.1:11962" && peer.proto == "udp")
        #expect(peer.addr == "127.0.0.1", "\(peer)")
        #expect(peer.vpn4 == "10.98.0.2")
        #expect(peer.rx > 0 && peer.tx > 0)

        #expect(await engine.stop() == 0)
        #expect(rec.applied.last?.isEmpty == true)
    }
#endif

    @Test func checkConfig() throws {
        let dir = try TestDir()
        defer { dir.remove() }
        let good = try dir.writeConfig(node: "A", addr: "10.98.0.1", port: 11971, peer: "B", dial: 11972)
        #expect(Engine.checkConfig(at: good).valid)

        let bad = try dir.writeConfig(node: "A", addr: "10.98.0.1", port: 11971, peer: "B",
                                      dial: 11972, key: dir.path("tc.key"))
        let r = Engine.checkConfig(at: bad)
        #expect(!r.valid)
        #expect(r.messages.contains { $0.contains("key") }, "\(r.messages)")
    }
}

@Suite struct NetworkSettingsConversion {
    @Test func privsepExample() throws {
        let set = try NetSet(text: """
            addr=10.8.0.2/24
            addr=fd00:8::2/64
            route=10.9.0.0/16 via 10.8.0.1
            route=fd00:9::/48
            redirect=4 via 10.8.0.1
            bypass=203.0.113.7
            dns=10.8.0.1,10.8.0.53 corp.example

            """)
        let s = try #require(TunnelSettings(set)).networkSettings
        #expect(s.tunnelRemoteAddress == "203.0.113.7")

        let v4 = try #require(s.ipv4Settings)
        #expect(v4.addresses == ["10.8.0.2"])
        #expect(v4.subnetMasks == ["255.255.255.0"])
        let r4 = try #require(v4.includedRoutes)
        #expect(r4.map(\.destinationAddress) == ["10.9.0.0", "0.0.0.0"])
        #expect(r4.map(\.destinationSubnetMask) == ["255.255.0.0", "0.0.0.0"])
        #expect(r4.map(\.gatewayAddress) == ["10.8.0.1", "10.8.0.1"])
        #expect(v4.excludedRoutes?.map(\.destinationAddress) == ["203.0.113.7"])
        #expect(v4.excludedRoutes?.map(\.destinationSubnetMask) == ["255.255.255.255"])

        let v6 = try #require(s.ipv6Settings)
        #expect(v6.addresses == ["fd00:8::2"])
        #expect(v6.networkPrefixLengths == [64])
        #expect(v6.includedRoutes?.map(\.destinationAddress) == ["fd00:9::"])
        #expect(v6.includedRoutes?.map(\.destinationNetworkPrefixLength) == [48])

        let dns = try #require(s.dnsSettings)
        #expect(dns.servers == ["10.8.0.1", "10.8.0.53"])
        #expect(dns.matchDomains == ["corp.example"])
    }
}

@Suite struct AuthRequestParsing {
    @Test func webAuth() {
        let r = AuthRequest(peer: "srv", extra: "WEB_AUTH::https://sso.example/a?b=c:d", timeout: 60)
        #expect(r.kind == .url("https://sso.example/a?b=c:d"))
        #expect(r.timeout == 60)
    }

    @Test func openURL() {
        #expect(AuthRequest(peer: "", extra: "OPEN_URL:https://x.example/", timeout: 0).kind
                == .url("https://x.example/"))
    }

    @Test func challenge() {
        #expect(AuthRequest(peer: "", extra: "CR_TEXT:R,E:Your code?", timeout: 0).kind
                == .challenge("Your code?", echo: true))
        #expect(AuthRequest(peer: "", extra: "CR_TEXT:R:Code: here", timeout: 0).kind
                == .challenge("Code: here", echo: false))
    }

    @Test func unknown() {
        #expect(AuthRequest(peer: "", extra: "SOMETHING:else", timeout: 0).kind
                == .unknown("SOMETHING:else"))
    }

    @Test func packetFamily() {
        #expect(TunnelPacketFlow.family(Data([0x45])) == NSNumber(value: AF_INET))
        #expect(TunnelPacketFlow.family(Data([0x60])) == NSNumber(value: AF_INET6))
    }
}
