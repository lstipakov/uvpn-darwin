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

	@Test func peerCases() throws {
		let cases = try vectors("peer")
		#expect(cases.count >= 12)
		for c in cases {
			let name = c["name"] as! String
			let e = c["expect"] as! [String: Any]
			let p = Peer(parsing: c["line"] as! String)
			func str(_ k: String) -> String { e[k] as? String ?? "" }
			func num(_ k: String) -> Int { e[k] as? Int ?? -1 }
			func list(_ k: String) -> [String] { e[k] as? [String] ?? [] }
			#expect(p.name == str("name"), "\(name): name")
			#expect(p.kind == str("kind") && p.state == str("state"), "\(name): kind, state")
			#expect(p.remote == str("remote") && p.proto == str("proto") && p.addr == str("addr"), "\(name): where")
			#expect(p.vpn4 == str("vpn4") && p.vpn6 == str("vpn6"), "\(name): vpn")
			// counters absent are 0 here: no rate from them either way
			#expect(p.rx == UInt64(e["rx"] as? Int ?? 0) && p.tx == UInt64(e["tx"] as? Int ?? 0), "\(name): rx, tx")
			#expect(p.statsAge == num("stats_age") && p.uptime == num("uptime") && p.retry == num("retry"), "\(name): numbers")
			#expect(p.redirect == (e["redirect"] as? Bool ?? false), "\(name): redirect")
			#expect(p.dns == list("dns") && p.domains == list("domains") && p.routes == list("routes"), "\(name): lists")
		}
	}
}
