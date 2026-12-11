// SPDX-License-Identifier: MPL-2.0
// The shared contract's cases (uvpn test/vectors, copied by
// scripts/update-vectors.sh): what every platform's GUI must make of the
// same server text and the same peer lines.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation
import Testing
@testable import UVPNCore

func vectors(_ name: String) throws -> [[String: Any]] {
	let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Vectors"))
	let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
	return try #require(json?["cases"] as? [[String: Any]])
}

func unhex(_ s: String) -> [UInt8] {
	var out: [UInt8] = []
	var i = s.startIndex
	while i < s.endIndex {
		let j = s.index(i, offsetBy: 2)
		out.append(UInt8(s[i..<j], radix: 16)!)
		i = j
	}
	return out
}

@Suite struct VectorTests {
	@Test func cleanCases() throws {
		let cases = try vectors("clean")
		#expect(cases.count >= 65)
		for c in cases {
			let name = c["name"] as! String
			let got = clean(unhex(c["in_hex"] as! String), max: c["max"] as! Int, lines: c["lines"] as! Bool)
			#expect(got == c["out"] as! String, "\(name)")
		}
	}

}
