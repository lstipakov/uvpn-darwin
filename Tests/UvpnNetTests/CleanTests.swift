// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Testing
@testable import UvpnNet

/// uvpn's test/vectors/@name, from the submodule.
func vectors(_ name: String) throws -> [[String: Any]] {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("external/uvpn/test/vectors/\(name)")
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    return json["cases"] as! [[String: Any]]
}

func bytes(hex: String) -> [UInt8] {
    var out: [UInt8] = []
    var i = hex.startIndex
    while i < hex.endIndex {
        let j = hex.index(i, offsetBy: 2)
        out.append(UInt8(hex[i..<j], radix: 16)!)
        i = j
    }
    return out
}

@Suite struct CleanVectors {
    @Test func clean() throws {
        let cases = try vectors("clean.json")
        #expect(cases.count > 50)
        for c in cases {
            let out = Clean.text(bytes(hex: c["in_hex"] as! String), max: c["max"] as! Int,
                                 lines: c["lines"] as! Bool)
            #expect(out == c["out"] as! String, "\(c["name"]!)")
        }
    }
}
