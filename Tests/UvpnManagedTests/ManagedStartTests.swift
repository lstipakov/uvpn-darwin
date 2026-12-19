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
        let issued = s.issue(g)
        #expect(!s.wanted && !issued && !s.issued)
    }

    @Test func aNewerStartEndsTheOlder() {
        var s = ManagedStart()
        let old = s.begin()
        let new = s.begin()
        let (o, n) = (s.issue(old), s.issue(new))
        #expect(!o && n && s.issued)
    }

    @Test func aNewStartIsNotIssuedYet() {
        var s = ManagedStart()
        let issued = s.issue(s.begin())
        _ = s.begin()
        #expect(issued && s.wanted && !s.issued)
    }

    @Test func runningEndsIt() {
        var s = ManagedStart()
        let g = s.begin()
        let issued = s.issue(g)
        s.ran()
        #expect(issued && !s.wanted && !s.issued && !s.current(g))
    }
}
