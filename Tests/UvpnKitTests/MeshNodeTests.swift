// SPDX-License-Identifier: MPL-2.0
//
// One node of scripts/mesh-sim.sh's mesh: on this Mac or in a simulator
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Testing
import UvpnNet
@testable import UvpnKit

private let env = ProcessInfo.processInfo.environment

@Suite struct MeshNode {
    /// Node i is 10.99.0.(i+1).  It pings every other node until each
    /// answered 3 times, answers their pings until the run's stop file
    /// appears, then stops and writes result-i: one line per peer and
    /// the engine's exit status.
    @Test(.enabled(if: env["UVPN_MESH_DIR"] != nil, "scripts/mesh-sim.sh runs it"))
    func meshNode() async throws {
        let dir = URL(fileURLWithPath: env["UVPN_MESH_DIR"]!)
        let me = Int(env["UVPN_MESH_NODE"]!)!, nodes = Int(env["UVPN_MESH_NODES"]!)!
        let others = (0..<nodes).filter { $0 != me }
        func addr(_ i: Int) -> [UInt8] { [10, 99, 0, UInt8(i + 1)] }
        func file(_ name: String) -> URL { dir.appendingPathComponent(name) }

        let rec = Recorder()
        let flow = TestFlow(address: addr(me))
        let engine = Engine(flow: flow, events: rec.events)
        try engine.start(config: file("node\(me).conf").path)

        func answered(_ j: Int) -> Int {
            Set(flow.written.compactMap(ICMP.parse)
                .filter { $0.type == 0 && $0.src == addr(j) && $0.id == UInt16(me) }.map(\.seq)).count
        }
        let end = ContinuousClock.now + .seconds(120)
        var seq: UInt16 = 0
        while ContinuousClock.now < end {
            let missing = others.filter { answered($0) < 3 }
            if missing.isEmpty { break }
            seq &+= 1
            flow.inject(missing.map { ICMP.echo(src: addr(me), dst: addr($0), id: UInt16(me), seq: seq) })
            try await Task.sleep(for: .milliseconds(500))
        }
        let routes = Set(rec.applied.last?.routes.map(\.destination.description) ?? [])
        try Data().write(to: file("pinged-\(me)"))

        // the others may still be pinging: answer until the run is over
        let stopBy = ContinuousClock.now + .seconds(300)
        while !FileManager.default.fileExists(atPath: file("stop").path) && ContinuousClock.now < stopBy {
            try await Task.sleep(for: .milliseconds(200))
        }
        let status = await engine.stop()

        let lines = others.map { j in
            "\(j) answered=\(answered(j)) route=\(routes.contains("10.99.0.\(j + 1)/32") ? 1 : 0)"
        } + ["exit=\(status)"]
        try (lines.joined(separator: "\n") + "\n").write(to: file("result-\(me)"), atomically: true, encoding: .utf8)
        try (rec.log.joined(separator: "\n") + "\n").write(to: file("node\(me).log"), atomically: true, encoding: .utf8)

        for j in others {
            #expect(routes.contains("10.99.0.\(j + 1)/32"), "node \(j)")
            #expect(answered(j) >= 3, "node \(j)")
        }
        #expect(status == 0)
    }
}
