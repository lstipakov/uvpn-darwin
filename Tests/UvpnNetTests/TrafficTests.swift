// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Testing
@testable import UvpnNet

private func status(_ peers: [(String, String, UInt64, UInt64, Int?)], active: String = "work",
                    state: SessionStatus.State = .connected) -> SessionStatus {
    var s = SessionStatus()
    s.state = state
    s.active = active
    s.peers = peers.map { name, st, rx, tx, age in
        var p = PeerStatus()
        p.name = name
        p.state = st
        p.rx = rx
        p.tx = tx
        p.statsAge = age
        return p
    }
    return s
}

@Suite struct TrafficRates {
    @Test func rateBetweenReadings() {
        var t = Traffic()
        t.update(status([("a", "up", 1000, 500, 0)]), at: 10)
        #expect(t.rate == .init())
        t.update(status([("a", "up", 3000, 1500, 0)]), at: 12)
        #expect(t.rate == .init(rx: 1000, tx: 500))
        #expect(t.totalRx == 3000 && t.totalTx == 1500)
    }

    // polls faster than readings: divide by the time between readings
    @Test func readingsNotPolls() {
        var t = Traffic()
        t.update(status([("a", "up", 0, 0, 0)]), at: 10)
        // read 1.2 s ago, at 10.0: not a new reading (not > 500 ms later)
        t.update(status([("a", "up", 0, 0, 1200)]), at: 11.2)
        #expect(t.rate == .init())
        // read at 12.0: 2000 bytes over 2 s
        t.update(status([("a", "up", 2000, 0, 300)]), at: 12.3)
        #expect(t.rate.rx == 1000)
        // the same reading again: the rate stays
        t.update(status([("a", "up", 2000, 0, 1400)]), at: 13.4)
        #expect(t.rate.rx == 1000)
        // no new reading for 5 s: 0
        t.update(status([("a", "up", 2000, 0, 5100)]), at: 17.1)
        #expect(t.rate.rx == 0)
    }

    @Test func peerComingUpCountsFromTheLastSample() {
        var t = Traffic()
        t.update(status([("a", "down", 0, 0, nil)]), at: 10)
        t.update(status([("a", "up", 4000, 0, nil)]), at: 12)
        #expect(t.rate.rx == 2000)
    }

    @Test func lowerCountersCameUpAgain() {
        var t = Traffic()
        t.update(status([("a", "up", 10_000, 0, nil)]), at: 10)
        t.update(status([("a", "up", 300, 0, nil)]), at: 11)
        #expect(t.rate.rx == 300)
    }

    @Test func onlyPeersUpAndTheSum() {
        var t = Traffic()
        t.update(status([("a", "up", 0, 0, nil), ("b", "up", 0, 0, nil), ("c", "down", 0, 0, nil)]), at: 10)
        t.update(status([("a", "up", 100, 0, nil), ("b", "up", 50, 20, nil), ("c", "down", 999, 0, nil)]), at: 11)
        #expect(t.rate == .init(rx: 150, tx: 20))
        #expect(Set(t.peers.keys) == ["a", "b"])
        #expect(t.totalRx == 150)
    }

    @Test func oneSampleASecond() {
        var t = Traffic()
        t.update(status([("a", "up", 0, 0, nil)]), at: 10)
        t.update(status([("a", "up", 100, 0, nil)]), at: 10.5)
        #expect(t.history.count == 1)
        #expect(t.rate == .init())
        t.update(status([("a", "up", 100, 0, nil)]), at: 11)
        #expect(t.history.count == 2)
    }

    @Test func gapsHistoryAndPeaks() {
        var t = Traffic()
        t.update(status([("a", "up", 0, 0, nil)]), at: 0)
        t.update(status([("a", "up", 300, 0, nil)]), at: 3)
        // the 3 s gap counts 3 times, at the sample's rate
        #expect(t.history.count == 4)
        #expect(t.history.suffix(3).allSatisfy { $0.rx == 100 })
        t.update(status([("a", "up", 300, 500, nil)]), at: 4)
        #expect(t.peak == .init(rx: 100, tx: 500))
        for s in 5..<100 { t.update(status([("a", "up", 300, 500, nil)]), at: Double(s)) }
        #expect(t.history.count == Traffic.historyLength)
        #expect(t.peak == .init())
    }

    @Test func startsOver() {
        var t = Traffic()
        t.update(status([("a", "up", 0, 0, nil)]), at: 0)
        t.update(status([("a", "up", 100, 0, nil)]), at: 1)
        t.update(status([], active: "", state: .disconnected), at: 2)
        #expect(t == Traffic())
        t.update(status([("a", "up", 100, 0, nil)], active: "home"), at: 3)
        t.update(status([("a", "up", 200, 0, nil)], active: "other"), at: 4)
        #expect(t.history.count == 1)
    }
}
