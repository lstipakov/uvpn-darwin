// SPDX-License-Identifier: MPL-2.0
// Protocol v1 messages: key=value lines, an empty line, a body.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation
import Testing
@testable import UVPNCore

@Suite struct MsgTests {
	@Test func msgRoundTrip() {
		var m = Msg.request("add", ["name": "a\nb"])
		m.body = bytes("remote x 1194\n\nmore\n")
		let d = Msg.decode(m.encode())
		#expect(d.get("cmd") == "add" && d.get("name") == "ab")
		#expect(d.body == m.body)
		#expect(Msg.decode(bytes("ok=1\r\nx=y=z\n")).get("x") == "y=z")
	}
}
