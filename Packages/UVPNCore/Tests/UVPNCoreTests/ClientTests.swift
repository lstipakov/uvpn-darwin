// SPDX-License-Identifier: MPL-2.0
// The client's deadlines and the mock service.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation
import Testing
@testable import UVPNCore

struct Stuck: Backend {
	func send(_ request: Msg) async throws -> Msg {
		try await Task.sleep(for: .seconds(60))
		return Msg.ok()
	}
}

@Suite struct ClientTests {
	@Test func deadline() async {
		let c = ServiceClient(Stuck())
		let start = ContinuousClock.now
		let r = await c.call(Msg.request("status"), deadline: .milliseconds(100))
		#expect(!r.ok && r.get("error").contains("in time"))
		#expect(ContinuousClock.now - start < .seconds(5))
	}

	@Test func mockSession() async throws {
		var o = MockService.Options()
		o.pace = 0.05
		let svc = MockService(options: o)
		let c = ServiceClient(svc)
		#expect(await c.call(Msg.request("hello")).get("version") == "1")
		var st = await c.call(Msg.request("status"))
		#expect(st.get("state") == "disconnected" && st.all("profile").count >= 5)

		#expect(await c.call(Msg.request("connect", ["name": "office"])).ok)
		try await Task.sleep(for: .milliseconds(300))
		st = await c.call(Msg.request("status"))
		var m = Model()
		m.update(st, nowMs: 1000)
		#expect(m.state == "connected" && m.peers.count == 2 && m.peersUp == 2)
		#expect(m.peers[0].domains.contains("corp.example"))

		// the log: lines, and where to go on from
		let log = await c.call(Msg.request("log", ["since": "0"]))
		#expect(log.ok && log.bodyText.contains("connecting profile office"))

		// a profile in use cannot go
		#expect(!(await c.call(Msg.request("remove", ["name": "office"])).ok))
		#expect(await c.call(Msg.request("disconnect")).ok)
		#expect(await c.call(Msg.request("remove", ["name": "office"])).ok)

		// a code to sign in
		#expect(await c.call(Msg.request("connect", ["name": "totp"])).ok)
		try await Task.sleep(for: .milliseconds(150))
		m.update(await c.call(Msg.request("status")), nowMs: 2000)
		#expect(!m.authSeq.isEmpty && m.authChallenge.contains("6-digit"))
		#expect(await c.call(Msg.request("cr-response", ["text": "123456"])).ok)
		try await Task.sleep(for: .milliseconds(1100))
		m.update(await c.call(Msg.request("status")), nowMs: 3500)
		#expect(m.authSeq.isEmpty && m.state == "connected")

		// the service stops: an error, not a hang
		await svc.setRunning(false)
		m.update(await c.call(Msg.request("status")), nowMs: 4000)
		#expect(!m.serviceUp && m.error == "The uvpn service is not running")
	}
}
