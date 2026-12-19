// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Testing
@testable import UvpnManaged

@Suite struct ManagedStarts {
    @Test func aStopEndsTheStartOnItsWay() {
        var s = ManagedStart()
        let g = s.begin()
        #expect(s.wanted)
        // the system's prompt is open: then the user's Disconnect
        s.cancel()
        let issued = s.issue(g, at: 0)
        #expect(!s.wanted && !issued && !s.issued)
    }

    @Test func aNewerStartEndsTheOlder() {
        var s = ManagedStart()
        let old = s.begin()
        let new = s.begin()
        let (o, n) = (s.issue(old, at: 0), s.issue(new, at: 0))
        #expect(!o && n && s.issued)
    }

    @Test func aNewStartIsNotIssuedYet() {
        var s = ManagedStart()
        let issued = s.issue(s.begin(), at: 0)
        _ = s.begin()
        #expect(issued && s.wanted && !s.issued)
    }

    @Test func upRunsIt() {
        var s = ManagedStart()
        let g = s.begin()
        _ = s.issue(g, at: 0)
        let o = s.observe(.up, at: 1)
        #expect(o == .running && !s.wanted && !s.current(g))
    }

    @Test func notIssuedIsNoFailure() {
        var s = ManagedStart()
        _ = s.begin()
        let o = s.observe(.down, at: 100)
        #expect(o == .pending && s.wanted)
    }

    @Test func downAfterConnectingIsAFailure() {
        var s = ManagedStart()
        _ = s.issue(s.begin(), at: 0)
        // not connecting yet: no failure
        let early = s.observe(.down, at: 0.1)
        let connecting = s.observe(.connecting, at: 0.5)
        let refused = s.observe(.down, at: 0.9)
        #expect(early == .pending && connecting == .pending && refused == .failed && !s.wanted)
    }

    @Test func aStartWithTheTunnelDownStarts() {
        var s = ManagedStart()
        let (_, plan) = s.begin(system: .down)
        #expect(plan == .start)
    }

    @Test func aStartWithATunnelReplaces() {
        var s = ManagedStart()
        let (_, plan) = s.begin(system: .up)
        #expect(plan == .replace)
    }

    @Test func aStartIssuedNotYetRunningIsReplaced() {
        // the system still says down: started over, it would run twice
        var s = ManagedStart()
        let (g, _) = s.begin(system: .down)
        _ = s.issue(g, at: 0)
        let (_, plan) = s.begin(system: .down)
        #expect(plan == .replace)
    }

    @Test func savedAndCurrentGoesOn() {
        var s = ManagedStart()
        let (g, _) = s.begin(system: .down)
        let step = s.saved(g, at: 0, profileKept: true, enabled: true)
        #expect(step == .go && s.issued)
    }

    @Test func stoppedWhileSavingGivesUp() {
        var s = ManagedStart()
        let (g, _) = s.begin(system: .down)
        s.cancel()
        let step = s.saved(g, at: 0, profileKept: true, enabled: true)
        #expect(step == .giveUp && !s.issued)
    }

    @Test func signedOutWhileSavingDisables() {
        // the sign-out stopped it and forgot the profile before the manager
        // was there to disable
        var s = ManagedStart()
        let (g, _) = s.begin(system: .down)
        s.cancel()
        let step = s.saved(g, at: 0, profileKept: false, enabled: true)
        #expect(step == .disable)
    }

    @Test func stoppedBeforeTheTaskRanGivesUp() {
        var s = ManagedStart()
        let (g, _) = s.begin(system: .down)
        s.cancel()
        #expect(!s.current(g))
    }

    @Test func anErrorAfterAStopIsNoFailure() {
        var s = ManagedStart()
        let (g, _) = s.begin(system: .down)
        s.cancel()
        let reported = s.failed(g)
        #expect(!reported)
    }

    @Test func anErrorOfTheCurrentStartIsAFailure() {
        var s = ManagedStart()
        let (g, _) = s.begin(system: .down)
        let reported = s.failed(g)
        #expect(reported && !s.wanted)
    }

    @Test func forgettingDisablesOnlyTheProvidersEnabledConfiguration() {
        #expect(ManagedStart.mustDisable(managed: true, enabled: true, profileKept: false))
        #expect(!ManagedStart.mustDisable(managed: false, enabled: true, profileKept: false))
        #expect(!ManagedStart.mustDisable(managed: true, enabled: false, profileKept: false))
        #expect(!ManagedStart.mustDisable(managed: true, enabled: true, profileKept: true))
    }

    @Test func downNeverConnectingIsAFailureAfterTheGrace() {
        // refused between two samples: connecting never seen
        var s = ManagedStart()
        _ = s.issue(s.begin(), at: 10)
        let early = s.observe(.down, at: 11)
        let late = s.observe(.down, at: 10 + ManagedStart.grace)
        #expect(early == .pending && late == .failed && !s.wanted)
    }
}
