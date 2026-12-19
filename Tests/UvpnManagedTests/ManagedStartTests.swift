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

    @Test func downNeverConnectingIsAFailureAfterTheGrace() {
        // refused between two samples: connecting never seen
        var s = ManagedStart()
        _ = s.issue(s.begin(), at: 10)
        let early = s.observe(.down, at: 11)
        let late = s.observe(.down, at: 10 + ManagedStart.grace)
        #expect(early == .pending && late == .failed && !s.wanted)
    }
}
