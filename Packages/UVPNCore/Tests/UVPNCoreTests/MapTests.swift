// SPDX-License-Identifier: MPL-2.0
// The map's physics: bodies come, settle on their orbits and go.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation
import Testing
@testable import UVPNCore

@Suite struct MapTests {
	func dist(_ s: MapSim, _ b: Body) -> Double { hypot(b.p.x - s.client.x, b.p.y - s.client.y) }

	@Test func bodiesComeSettleAndGo() {
		var m = Model()
		m.update(status("connected", [
			"profile kind=server state=up vpn4=10.8.0.1 rx=0 tx=0 dns=10.8.0.53 domains=corp.example,fi.corp.example routes=10.20.0.0/16,10.21.0.0/16",
			"lab kind=mesh state=connecting",
			"edge kind=server state=up redirect=1 dns=10.9.0.1",
		]), nowMs: 1000)
		var s = MapSim()
		s.update(m)
		#expect(s.connected && s.bodies.count == 3)
		#expect(s.bodies[0].label == "work")
		#expect(!s.bodies[0].allNames && s.bodies[2].allNames && s.bodies[2].redirect)
		let lab = s.bodies[1].id
		for _ in 0..<1200 { s.step(1 / 60, drift: false) }
		#expect(dist(s, s.bodies[0]) > 200 && dist(s, s.bodies[0]) < 330)
		#expect(dist(s, s.bodies[2]) < dist(s, s.bodies[0]))
		#expect(s.bodies[0].alpha > 0.95)
		#expect(s.pick(s.client).what == .client)
		#expect(s.pick(s.bodies[0].p) == MapSim.Hit(what: .body, id: s.bodies[0].id))
		#expect(s.pick(Vec(5000, 5000)).what == .none)
		// held, it stays where the mouse is; let go, it comes back
		s.hold(s.bodies[0].id, at: Vec(900, 900))
		s.step(0.1, drift: false)
		#expect(s.bodies[0].p == Vec(900, 900))
		s.release(s.bodies[0].id, velocity: Vec())
		for _ in 0..<1200 { s.step(1 / 60, drift: false) }
		#expect(dist(s, s.bodies[0]) < 330)

		// traffic: particles as the rate calls for, never past the cap
		m.update(status("connected", ["profile kind=server state=up rx=0 tx=0", "lab kind=mesh state=up rx=0 tx=0"]), nowMs: 2000)
		m.update(status("connected", ["profile kind=server state=up rx=50000000 tx=1000000", "lab kind=mesh state=up rx=0 tx=0"]), nowMs: 3000)
		s.update(m)
		for _ in 0..<120 { s.step(1 / 60, drift: true) }
		#expect(!s.particles.isEmpty && s.particles.count <= MapSim.maxParticles)
		#expect(!s.particles.contains { $0.body == lab })
		for _ in 0..<600 { s.step(1 / 60, drift: true) }
		#expect(s.bodies.count == 2) // edge left the status: faded and gone

		// a belt past a few routes, and it can be pointed at
		let many = "profile kind=server state=up routes=" + (0..<12).map { "10.100.\($0).0/24" }.joined(separator: ",")
		m.update(status("connected", [many]), nowMs: 4000)
		s.update(m)
		for _ in 0..<600 { s.step(1 / 60, drift: false) }
		let b = s.bodies[0]
		let R = s.orbits(b).routes
		#expect(b.peer.routes.count == 12)
		#expect(s.pick(Vec(b.p.x + cos(0.45) * R, b.p.y + sin(0.45) * R)).what == .belt)

		// disconnected: everything goes
		m.update(status("disconnected", []), nowMs: 5000)
		s.update(m)
		#expect(!s.connected)
		for _ in 0..<900 { s.step(1 / 60, drift: true) }
		#expect(s.bodies.isEmpty && s.particles.isEmpty)

		// left open for a week: the clock still moves by each frame
		s.t = 7 * 86400
		let before = s.t
		s.step(1 / 60, drift: true)
		#expect(s.t - before > 0.016 && s.t - before < 0.017)
	}

	// Busy peers share the particles: none takes them all
	@Test func share() {
		var a = status("connected", []), b = status("connected", [])
		for i in 0..<10 {
			a.set("peer", "p\(i) kind=mesh state=up rx=0 tx=0")
			b.set("peer", "p\(i) kind=mesh state=up rx=900000000 tx=900000000")
		}
		var m = Model()
		m.update(a, nowMs: 1000)
		m.update(b, nowMs: 2000)
		var s = MapSim()
		s.update(m)
		for _ in 0..<600 { s.step(1 / 60, drift: true) }
		let counts = s.bodies.map { body in s.particles.filter { $0.body == body.id }.count }
		#expect(s.particles.count <= MapSim.maxParticles)
		#expect(counts.max()! <= MapSim.maxParticles / 10 && counts.min()! > 0)
	}
}
