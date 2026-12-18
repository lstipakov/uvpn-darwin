// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Testing
@testable import UvpnManaged

/// uvpn's test/vectors/@name, from the submodule.
func vectors(_ name: String) throws -> [[String: Any]] {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("external/uvpn/test/vectors/\(name)")
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    return json["cases"] as! [[String: Any]]
}

@Suite struct FlavourVectors {
    @Test func cases() throws {
        for c in try vectors("flavour.json") {
            let name = c["name"] as! String
            if let key = c["refused"] as? String {
                #expect(throws: Flavour.Refused.self, "\(name)") { try Flavour.check(c["json"]!) }
                do {
                    _ = try Flavour.check(c["json"]!)
                } catch {
                    #expect(error.key == key, "\(name): \(error)")
                }
                continue
            }
            let ok = c["ok"] as! [String: Any]
            let f: Flavour
            do {
                f = try Flavour.check(c["json"]!)
            } catch {
                Issue.record("\(name): refused \(error)")
                continue
            }
            for (k, v) in ok {
                switch k {
                case "id": #expect(f.id == v as? String, "\(name)")
                case "product": #expect(f.product == v as? String, "\(name)")
                case "mode": #expect((f.managed ? "managed" : "vanilla") == v as? String, "\(name)")
                case "logo": #expect(f.logo == v as? String, "\(name)")
                case "icon": #expect(f.icon == v as? String, "\(name)")
                case "support": #expect(f.support == v as? String, "\(name)")
                case "colours": #expect(f.colours == v as? [String: String], "\(name)")
                case "texts":
                    for (t, text) in v as! [String: String] { #expect(f.text(t) == text, "\(name): \(t)") }
                default: Issue.record("\(name): unknown key \(k)")
                }
            }
        }
    }
}
