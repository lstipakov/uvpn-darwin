// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

#if os(macOS)
import Foundation
import Testing
import UvpnNet
@testable import UvpnManaged

/// A VPN configuration's connection, by hand.
@MainActor
final class FakeConnection: TunnelConnection {
    var status = ConnectionStatus.down
    var changed: ((ConnectionStatus) -> Void)?
    var found = true
    var starts = 0, stops = 0
    var startTakes = true, stopTakes = true
    var stopAsked: Bool? = true

    func resolve() -> Bool { found }
    func start() -> Bool { starts += 1; return startTakes }
    func stop() -> Bool { stops += 1; return stopTakes }

    /// The tunnel is now @s.
    func now(_ s: ConnectionStatus) {
        status = s
        changed?(s)
    }
}

@MainActor
@Suite struct ManagedTunnelBySC {
    let connection = FakeConnection()
    let tunnel: SCTunnel
    /// what the host is told: the phase's state, and a failure
    var told: [(TunnelPhase.State, String?)] { record.told }
    let record = Record()

    @MainActor final class Record {
        var told: [(TunnelPhase.State, String?)] = []
        var stored: [Data] = []
    }

    init() {
        tunnel = SCTunnel(connection: connection, log: { _ in },
                          store: { [record] in record.stored.append($0) }, forget: {},
                          stored: { [record] in record.stored.last }, limit: .milliseconds(50))
        tunnel.tunnelChanged = { [record] in record.told.append(($0.state, $1)) }
    }

    @Test func startsAndComesUp() {
        tunnel.startManaged(Data("p".utf8))
        #expect(connection.starts == 1 && record.stored.count == 1)
        #expect(tunnel.phase == TunnelPhase(.connecting, managed: true))
        connection.now(.connecting)
        connection.now(.up)
        #expect(tunnel.phase == TunnelPhase(.up, managed: true))
        #expect(told.allSatisfy { $0.1 == nil })
    }

    @Test func aStartThatFailsThroughDisconnecting() {
        tunnel.startManaged(Data("p".utf8))
        connection.now(.connecting)
        connection.now(.disconnecting)
        // not a stop command's end
        connection.stopAsked = false
        connection.now(.down)
        #expect(tunnel.phase == .down)
        #expect(told.last?.1 == "the tunnel could not connect")
    }

    @Test func aDownBeforeTheStartShowsIsNotItsFailure() {
        tunnel.startManaged(Data("p".utf8))
        connection.now(.down)
        #expect(tunnel.phase.state == .connecting)
        #expect(told.allSatisfy { $0.1 == nil })
    }

    @Test func aStopWhileTheStartShowsNothing() {
        tunnel.startManaged(Data("p".utf8))
        tunnel.stopTunnel()
        // the start handed on is stopped too; the host is told at once
        #expect(connection.stops == 1)
        #expect(told.last?.0 == .down)
        #expect(tunnel.phase == .down)
        // what the cancelled start shows is not the host's to hear (its
        // down would be the user's Disconnect)
        let heard = told.count
        connection.now(.connecting)
        connection.now(.disconnecting)
        connection.now(.down)
        #expect(told.count == heard)
        // and a later Disconnect elsewhere is heard again
        connection.now(.up)
        connection.now(.down)
        #expect(told.last?.0 == .down && told.count == heard + 2)
    }

    @Test func aRepeatedDownDoesNotEndTheCancel() {
        tunnel.startManaged(Data("p".utf8))
        tunnel.stopTunnel()
        let heard = told.count
        // SystemConfiguration repeats down before the start shows
        connection.now(.down)
        connection.now(.connecting)
        connection.now(.disconnecting)
        connection.now(.down)
        #expect(told.count == heard)
        #expect(tunnel.pending == .idle)
    }

    @Test func aCancelThatShowsNothingEndsAtTheLimit() async throws {
        tunnel.startManaged(Data("p".utf8))
        tunnel.stopTunnel()
        try await until { tunnel.pending == .idle }
        #expect(tunnel.pending == .idle)
        // a tunnel the user starts elsewhere is theirs: heard, not stopped
        let heard = told.count
        connection.now(.connecting)
        connection.now(.up)
        #expect(told.count == heard + 2 && connection.stops == 1)
    }

    // Known: Connect, Disconnect, Connect within the cancelled start's
    // echo takes the old start's down for the new one's ("could not
    // connect"); the user connects again.

    @Test func aCancelledStartThatComesUpIsStoppedAgain() {
        tunnel.startManaged(Data("p".utf8))
        tunnel.stopTunnel()
        let heard = told.count
        connection.now(.connecting)
        connection.now(.up)
        #expect(connection.stops == 2)
        connection.now(.disconnecting)
        connection.now(.down)
        #expect(told.count == heard)
    }

    @Test func anyEndWhileConnectingIsAFailure() {
        // LastCause may be an older stop's: not read for a start
        tunnel.startManaged(Data("p".utf8))
        connection.now(.connecting)
        connection.stopAsked = true
        connection.now(.down)
        #expect(told.last?.0 == .down && told.last?.1 == "the tunnel could not connect")
    }

    @Test func aRepeatedDownIsNoEnd() {
        // an older session that ended itself
        connection.stopAsked = false
        connection.now(.down)
        #expect(told.allSatisfy { $0.1 == nil })
        tunnel.startManaged(Data("p".utf8))
        connection.now(.down)
        #expect(told.allSatisfy { $0.1 == nil })
        #expect(tunnel.phase.state == .connecting)
    }

    @Test func aStartThatShowsNothingInTime() async throws {
        tunnel.startManaged(Data("p".utf8))
        try await until { told.last?.1 != nil }
        #expect(told.last?.1 == "the tunnel did not start")
        #expect(connection.stops == 1)
        #expect(tunnel.phase == .down)
    }

    @Test func aReplaceWhoseStopShowsNothingInTime() async throws {
        connection.now(.up)
        tunnel.startManaged(Data("p2".utf8))
        try await until { tunnel.pending != .replacing(Data("p2".utf8)) }
        // asked again; the old one still up, the new one not started
        #expect(connection.stops == 2 && connection.starts == 0)
        #expect(tunnel.phase.state == .up)
        // its down at last: the failure, which the host takes on a down
        connection.now(.down)
        #expect(told.last?.0 == .down && told.last?.1 == "the running tunnel did not stop")
        #expect(connection.starts == 0)
    }

    @Test func anAbandonedStopThatShowsNothingEndsAtTheLimit() async throws {
        connection.now(.up)
        tunnel.startManaged(Data("p2".utf8))
        try await until { tunnel.pending == .idle }
        // the user's Disconnect later is theirs, not the replace's failure
        connection.now(.down)
        #expect(told.last?.0 == .down && told.last?.1 == nil)
    }

    /// Wait (5 s at most) for @done.
    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<1000 where !done() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(done())
    }

    @Test func noLastCauseIsAFailure() {
        connection.now(.up)
        connection.stopAsked = nil
        connection.now(.down)
        #expect(told.last?.0 == .down && told.last?.1 == "the tunnel stopped by itself")
    }

    @Test func aReplaceStopsThenStarts() {
        connection.now(.up)
        tunnel.startManaged(Data("p2".utf8))
        #expect(connection.stops == 1 && connection.starts == 0)
        #expect(tunnel.phase == TunnelPhase(.connecting, managed: true))
        connection.now(.disconnecting)
        connection.now(.down)
        #expect(connection.starts == 1)
        // never down on the way: the host would take it for a Disconnect
        #expect(!told.contains { $0.0 == .down })
        connection.now(.connecting)
        connection.now(.up)
        #expect(tunnel.phase.state == .up)
    }

    @Test func aReplaceWhoseStopIsRefused() {
        connection.now(.up)
        connection.stopTakes = false
        tunnel.startManaged(Data("p2".utf8))
        #expect(told.last?.1 == "the running tunnel cannot be stopped")
        #expect(tunnel.phase.state == .up)
    }

    @Test func aDisconnectElsewhere() {
        connection.now(.up)
        connection.now(.disconnecting)
        connection.now(.down)
        #expect(told.last?.0 == .down && told.last?.1 == nil)
    }

    @Test func aTunnelThatEndsItself() {
        connection.now(.up)
        connection.stopAsked = false
        connection.now(.down)
        #expect(told.last?.1 == "the tunnel stopped by itself")
    }

    @Test func runsItsStoredProfileOnlyWhileUp() {
        #expect(!tunnel.runs(Data("p".utf8)))
        tunnel.startManaged(Data("p".utf8))
        connection.now(.connecting)
        connection.now(.up)
        #expect(tunnel.runs(Data("p".utf8)))
        #expect(!tunnel.runs(Data("p2".utf8)))
        // on its way down: no longer running
        connection.now(.disconnecting)
        #expect(!tunnel.runs(Data("p".utf8)))
    }

    @Test func aRefusedReplaceKeepsTheRunningProfileStored() {
        tunnel.startManaged(Data("p".utf8))
        connection.now(.up)
        connection.stopTakes = false
        tunnel.startManaged(Data("p2".utf8))
        #expect(record.stored == [Data("p".utf8)])
        #expect(tunnel.runs(Data("p".utf8)) && !tunnel.runs(Data("p2".utf8)))
    }

    @Test func noConfiguration() {
        connection.found = false
        tunnel.startManaged(Data("p".utf8))
        #expect(connection.starts == 0)
        #expect(told.last?.1 == "there is no VPN configuration: open the app once")
    }

    @Test func aStartRefusedAtOnce() {
        connection.startTakes = false
        tunnel.startManaged(Data("p".utf8))
        #expect(told.last?.1 == "the tunnel cannot be started")
        #expect(tunnel.phase == .down)
    }
}

#endif
