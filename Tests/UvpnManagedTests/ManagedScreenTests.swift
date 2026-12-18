// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Testing
@testable import UvpnManaged

@Suite struct ManagedScreenVectors {
    @Test func cases() throws {
        let texts = Flavour.uvpn.texts
        for c in try vectors("managed.json") {
            let name = c["name"] as! String
            for (i, step) in (c["steps"] as! [[String: Any]]).enumerated() {
                let status = step["status"] as? [String: String]
                let expect = step["expect"] as! [String: Any]
                let s = ManagedScreen.of(status, texts: texts)
                let at = "\(name), step \(i + 1)"
                #expect(s.screen == expect["screen"] as? String, "\(at)")
                #expect(s.line == expect["line"] as? String, "\(at)")
                #expect(s.under == expect["under"] as? String, "\(at)")
                #expect(s.buttons == (expect["buttons"] as? [String] ?? []), "\(at)")
            }
        }
    }

    @Test func warnings() {
        #expect(ManagedScreen(screen: "signed-out", line: "error.network").warning)
        #expect(!ManagedScreen(screen: "signed-out", line: "set_up").warning)
    }
}
