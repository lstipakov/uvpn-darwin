// SPDX-License-Identifier: MPL-2.0
// What the map shows, and how it moves: this Mac as a star, each peer a
// planet held at a distance by a spring, kept apart from the others, slowly
// orbiting; its traffic as particles along the link, its DNS domains as
// moons, its routes as satellites or, past a few, a belt.  No drawing here:
// the tests drive it.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation

public struct Vec: Sendable, Equatable {
	public var x: Double = 0, y: Double = 0
	public init(_ x: Double = 0, _ y: Double = 0) {
		self.x = x
		self.y = y
	}
}

public struct Body: Sendable, Identifiable {
	public var id: UInt32 = 0
	public var name = "", label = "" // the status's name, and what the map says
	public var peer = Peer() // as the last status had it
	public var redirect = false // carries all traffic
	public var allNames = false // its DNS answers every name
	public var gone = false // not in the status any more: fades out, then goes
	public var p = Vec(), v = Vec()
	public var alpha = 0.0 // 0...1
	public var r = 15.0 // radius: grows with traffic
	public var phase = 0.0 // where its moons start
	public var colour: UInt32 = 0 // 0xRRGGBB
	public var rx = 0.0, tx = 0.0 // bytes/s, eased
	var accRx = 0.0, accTx = 0.0
}

public struct Particle: Sendable {
	public var body: UInt32
	public var side: Int // +1: in (rx), toward this Mac; -1: out (tx)
	public var t: Double, speed: Double // 0...1 along the link
	public var jitter: Double, size: Double
}

/// Where the rings around a body are, out from its centre
public struct Orbits: Sendable {
	public var moons: Double // the first moon's (or the "all names" halo's)
	public var routes: Double // the satellites' or the belt's
}

public struct MapSim: Sendable {
	public static let fewRoutes = 4 // more: a belt
	public static let maxParticles = 600
	// the planets' colours: told apart by lightness too, not hue alone
	public static let hues: [UInt32] = [0x6f8cff, 0x2fd0b5, 0xff7aa8, 0xb48cff, 0xffd166, 0x5ec8ff]

	public var bodies: [Body] = []
	public var particles: [Particle] = []
	public var client = Vec(), clientV = Vec()
	public var connected = false, dnsBlock = false
	public var profile = ""
	public var t = 0.0 // seconds since it began
	public var wander = 0.0 // seconds of drift
	public var drift = Vec() // the whole map's slow wander

	public enum What: Sendable { case none, client, body, belt }
	public struct Hit: Sendable, Equatable {
		public var what: What = .none
		public var id: UInt32 = 0
		public init(what: What = .none, id: UInt32 = 0) {
			self.what = what
			self.id = id
		}
	}

	static let none: UInt32 = 0xffff_ffff
	private var seed: UInt32 = 12345, nextID: UInt32 = 1, held: UInt32 = MapSim.none

	public init() {}

	static func hue(of name: String) -> UInt32 {
		var h: UInt32 = 2_166_136_261 // FNV-1a: a peer keeps its colour
		for c in name.utf8 { h = (h ^ UInt32(c)) &* 16_777_619 }
		return hues[Int(h % UInt32(hues.count))]
	}

	/// 0...1, the same each run
	mutating func rnd() -> Double {
		seed = seed &* 1_664_525 &+ 1_013_904_223
		return Double(seed >> 8) / 16_777_216
	}

	/// How far from this Mac a body rests
	static func rest(_ b: Body) -> Double {
		if b.gone { return 600 }
		if b.redirect { return 185 }
		switch b.peer.state {
		case "up": return 245
		case "connecting": return 340
		default: return 400
		}
	}

	static func ease(_ dt: Double, _ rate: Double) -> Double { min(1, dt * rate) }

	/// A new status: bodies for new peers, far out; the gone fade.  While
	/// not connected, every peer goes.
	public mutating func update(_ m: Model) {
		connected = m.serviceUp && m.state != "disconnected"
		dnsBlock = m.dnsBlock
		profile = m.active
		for i in bodies.indices { bodies[i].gone = true }
		guard connected else { return }
		for p in m.peers {
			var i = bodies.firstIndex { $0.name == p.name }
			if i == nil {
				var n = Body()
				n.id = nextID
				nextID += 1
				n.name = p.name
				n.colour = MapSim.hue(of: p.name)
				n.phase = rnd() * 2 * .pi
				// in from far out, each at its own angle
				let a = Double(bodies.count) * 2.39996 + rnd() * 0.5
				n.p = Vec(client.x + cos(a) * 520, client.y + sin(a) * 520)
				bodies.append(n)
				i = bodies.count - 1
			}
			bodies[i!].gone = false
			bodies[i!].peer = p
			bodies[i!].label = Format.name(p, active: m.active)
			bodies[i!].redirect = p.redirect
			bodies[i!].allNames = p.isUp && !p.dns.isEmpty && p.domains.isEmpty
		}
	}

	public func body(_ id: UInt32) -> Body? { bodies.first { $0.id == id } }

	public func orbits(_ b: Body) -> Orbits {
		let moons = b.r + 22
		var next = moons
		if b.peer.isUp { next += b.allNames ? 14 : Double(b.peer.domains.count) * 13 }
		return Orbits(moons: moons, routes: next + 16)
	}

	/// A point on body @b's link, @t from this Mac (0) to it (1): two lanes,
	/// in on one side, out on the other.  Also the curve's control point.
	public func lane(_ b: Body, side: Int, t: Double, jitter: Double) -> (point: Vec, mid: Vec) {
		let dx = b.p.x - client.x, dy = b.p.y - client.y
		let len = max(1, hypot(dx, dy))
		let nx = -dy / len, ny = dx / len, off = Double(side) * len * 0.1 + jitter
		let m = Vec((client.x + b.p.x) / 2 + nx * off, (client.y + b.p.y) / 2 + ny * off)
		let u = 1 - t
		let p = Vec(u * u * client.x + 2 * u * t * m.x + t * t * b.p.x,
			    u * u * client.y + 2 * u * t * m.y + t * t * b.p.y)
		return (p, m)
	}

	/// @dt seconds on; @drift: the slow orbit and wander
	public mutating func step(_ dt: Double, drift driftOn: Bool) {
		t += dt
		if driftOn { wander += dt }
		drift = Vec(sin(wander * 0.07) * 40 + sin(wander * 0.023) * 25, cos(wander * 0.053) * 28)

		// this Mac: back to the middle
		if held != 0 {
			let k = exp(-3 * dt)
			clientV.x = (clientV.x - client.x * 5 * dt) * k
			clientV.y = (clientV.y - client.y * 5 * dt) * k
			client.x += clientV.x * dt
			client.y += clientV.y * dt
		}

		// the particles: each peer with traffic its share, so a busy one
		// leaves some for the others
		let busy = bodies.filter { $0.peer.isUp && !$0.gone && ($0.rx >= 500 || $0.tx >= 500) }.count
		let share = MapSim.maxParticles / max(1, busy)
		let snapshot = bodies

		for i in bodies.indices {
			var b = bodies[i]
			var mine = particles.filter { $0.body == b.id }.count
			let dx = b.p.x - client.x, dy = b.p.y - client.y
			let d = max(1, hypot(dx, dy)), ux = dx / d, uy = dy / d
			let spring = -2.2 * (d - MapSim.rest(b))
			var fx = spring * ux, fy = spring * uy
			// a slow orbit; one connecting spirals in
			let orbit = b.peer.state == "connecting" && !b.gone ? 70.0 : driftOn ? 9.0 : 0
			fx += -uy * orbit
			fy += ux * orbit
			for o in snapshot where o.id != b.id && o.alpha >= 0.05 {
				let ex = b.p.x - o.p.x, ey = b.p.y - o.p.y
				let e2 = max(900, ex * ex + ey * ey), e = e2.squareRoot()
				let f = 2.4e6 / e2
				fx += f * ex / e
				fy += f * ey / e
			}
			if held != b.id {
				let k = exp(-1.7 * dt)
				b.v.x = (b.v.x + fx * dt) * k
				b.v.y = (b.v.y + fy * dt) * k
				b.p.x += b.v.x * dt
				b.p.y += b.v.y * dt
			}
			let want = b.gone ? 0.0 : b.peer.isUp || b.peer.state == "connecting" ? 1.0 : 0.5
			b.alpha += (want - b.alpha) * MapSim.ease(dt, want > b.alpha ? 2 : 0.7)

			// traffic: eased toward the model's rates; the planet grows with it
			let up = b.peer.isUp && !b.gone
			let rx = up ? b.peer.rate.rx : 0, tx = up ? b.peer.rate.tx : 0
			b.rx += (rx - b.rx) * MapSim.ease(dt, 3)
			b.tx += (tx - b.tx) * MapSim.ease(dt, 3)
			let r = 15 + 3.2 * log10(1 + (b.rx + b.tx) / 5e4)
			b.r += (r - b.r) * MapSim.ease(dt, 2)
			let id = b.id
			func spawn(_ rate: Double, _ acc: inout Double, _ side: Int) {
				guard up, rate >= 500 else { return }
				acc += min(45, 2 + 9 * log10(1 + rate / 4e4)) * dt
				while acc >= 1 {
					acc -= 1
					if particles.count < MapSim.maxParticles && mine < share {
						mine += 1
						particles.append(Particle(body: id, side: side, t: 0, speed: 0.35 + rnd() * 0.3,
									  jitter: (rnd() - 0.5) * 14, size: 0.6 + rnd() * 0.7))
					}
				}
			}
			var accRx = b.accRx, accTx = b.accTx
			spawn(b.rx, &accRx, 1)
			spawn(b.tx, &accTx, -1)
			b.accRx = accRx
			b.accTx = accTx
			bodies[i] = b
		}

		for i in particles.indices { particles[i].t += particles[i].speed * dt }
		let live = Dictionary(uniqueKeysWithValues: bodies.map { ($0.id, !$0.gone && $0.peer.isUp) })
		particles.removeAll { $0.t >= 1 || live[$0.body] != true }
		bodies.removeAll { $0.gone && $0.alpha < 0.01 }
	}

	/// What is at @w (world coordinates)
	public func pick(_ w: Vec) -> Hit {
		func dist(_ a: Vec, _ b: Vec) -> Double { hypot(a.x - b.x, a.y - b.y) }
		if dist(w, client) < 26 { return Hit(what: .client) }
		for b in bodies where b.alpha >= 0.3 && dist(w, b.p) < b.r + 9 {
			return Hit(what: .body, id: b.id)
		}
		// a belt: an ellipse, tilted as the map draws it
		for b in bodies where b.alpha >= 0.3 && b.peer.isUp && b.peer.routes.count > MapSim.fewRoutes {
			let R = orbits(b).routes, a = -0.45, dx = w.x - b.p.x, dy = w.y - b.p.y
			let rx = dx * cos(a) - dy * sin(a), ry = (dx * sin(a) + dy * cos(a)) / 0.38
			let d = hypot(rx, ry)
			if d > R - 8 && d < R + 16 { return Hit(what: .belt, id: b.id) }
		}
		return Hit()
	}

	/// A body (or, id 0, this Mac) held at @w
	public mutating func hold(_ id: UInt32, at w: Vec) {
		held = id
		if id == 0 {
			client = w
			clientV = Vec()
			return
		}
		if let i = bodies.firstIndex(where: { $0.id == id }) {
			bodies[i].p = w
			bodies[i].v = Vec()
		}
	}

	/// Let go, with velocity @v
	public mutating func release(_ id: UInt32, velocity v: Vec) {
		held = MapSim.none
		let c = Vec(max(-900, min(900, v.x)), max(-900, min(900, v.y)))
		if id == 0 { clientV = c }
		if let i = bodies.firstIndex(where: { $0.id == id }) { bodies[i].v = c }
	}
}
