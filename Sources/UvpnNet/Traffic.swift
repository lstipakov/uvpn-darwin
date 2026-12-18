// SPDX-License-Identifier: MPL-2.0
//
// UvpnNet: rates, history and peaks from the status's byte counters
//
// uvpn's docs/STATUS.md, "Rates, history and peaks".
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

/// Fed each status poll (about once a second), with the poll's time in
/// seconds on a monotonic clock.
public struct Traffic: Equatable, Sendable {
    public struct Rate: Equatable, Sendable {
        /// Bytes per second.
        public var rx: Double = 0
        public var tx: Double = 0

        public init(rx: Double = 0, tx: Double = 0) {
            self.rx = rx
            self.tx = tx
        }
    }

    public static let historyLength = 60

    /// Each peer up, by name.
    public private(set) var peers: [String: Rate] = [:]
    /// The session's: the sum over the peers up.
    public private(set) var rate = Rate()
    /// One a second, the last 60, oldest first.
    public private(set) var history: [Rate] = []
    /// The most received and the most sent in the history, each its own.
    public private(set) var peak = Rate()
    /// rx and tx summed over the peers up.
    public private(set) var totalRx: UInt64 = 0
    public private(set) var totalTx: UInt64 = 0

    private struct Reading: Equatable {
        var time: Double
        var rx: UInt64
        var tx: UInt64
        var rate = Rate()
    }

    private var readings: [String: Reading] = [:]
    private var lastSample: Double?
    private var active = ""

    public init() {}

    /// The status @s, polled at @now.
    public mutating func update(_ s: SessionStatus, at now: Double) {
        // a session starts over when it disconnects or changes profile
        if s.state == .disconnected || s.active != active {
            self = Traffic()
            active = s.active
            if s.state == .disconnected { return }
        }
        // at most one sample a second
        if let last = lastSample, now - last < 1 { return }

        var seen: [String: Reading] = [:]
        var sum = Rate()
        totalRx = 0
        totalTx = 0
        for p in s.peers where p.state == "up" {
            totalRx += p.rx
            totalTx += p.tx
            let time = now - Double(p.statsAge ?? 0) / 1000
            // not up at the last sample: from 0 at that sample
            var r = readings[p.name]
                ?? lastSample.map { Reading(time: $0, rx: 0, tx: 0) }
                ?? Reading(time: time, rx: p.rx, tx: p.tx)
            let isNew = p.statsAge == nil ? time > r.time : time - r.time > 0.5
            if isNew {
                let dt = time - r.time
                // lower counters: it came up again, from 0
                let base: (rx: UInt64, tx: UInt64) = p.rx < r.rx || p.tx < r.tx ? (0, 0) : (r.rx, r.tx)
                r.rate = Rate(rx: Double(p.rx - base.rx) / dt, tx: Double(p.tx - base.tx) / dt)
                (r.time, r.rx, r.tx) = (time, p.rx, p.tx)
            } else if now - r.time >= 5 {
                // no new reading for 5 s
                r.rate = Rate()
            }
            seen[p.name] = r
            sum.rx += r.rate.rx
            sum.tx += r.rate.tx
        }
        readings = seen
        peers = seen.mapValues(\.rate)
        rate = sum

        // a gap counts for each whole second of it
        let count = lastSample.map { max(1, Int(now - $0)) } ?? 1
        history.append(contentsOf: repeatElement(sum, count: min(count, Self.historyLength)))
        history.removeFirst(max(0, history.count - Self.historyLength))
        peak = Rate(rx: history.map(\.rx).max() ?? 0, tx: history.map(\.tx).max() ?? 0)
        lastSample = now
    }

    /// The host could not be reached: start over.
    public mutating func reset() { self = Traffic() }
}
