// SPDX-License-Identifier: MPL-2.0
// The map: the connection as a small solar system (UVPNCore's MapSim), in a
// window of its own.  This Mac is the star; peers are planets coloured by
// state that grow with their traffic; DNS domains are moons, routes
// satellites or a belt.  Drag a planet or the star and it springs back; drag
// the sky to pan; scroll or pinch to zoom; double-click recentres.  It
// animates only while it can be seen.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import AppKit
import SwiftUI
import UVPNCore

@Observable
final class MapVisibility {
	var visible = false
}

final class MapWindowController: NSWindowController, NSWindowDelegate {
	let app: AppController
	let scene = MapScene()
	let visibility = MapVisibility()
	nonisolated(unsafe) private var monitor: Any?

	init(app: AppController) {
		self.app = app
		let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 700),
				 styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
				 backing: .buffered, defer: false)
		w.title = "uvpn map"
		w.titlebarAppearsTransparent = true
		w.appearance = NSAppearance(named: .darkAqua)
		w.backgroundColor = NSColor(hex: 0x07090e)
		w.isReleasedWhenClosed = false
		w.setFrameAutosaveName("uvpn.map")
		w.contentMinSize = NSSize(width: 480, height: 360)
		super.init(window: w)
		w.contentView = NSHostingView(rootView: MapView(app: app, scene: scene, visibility: visibility))
		w.delegate = self
		w.center()
		app.onChange.append { [weak self] in
			guard let self, self.visibility.visible else { return }
			self.scene.sim.update(self.app.model)
		}
		// the wheel zooms, about the mouse
		monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
			guard let self, e.window === self.window, let v = self.window?.contentView else { return e }
			let p = v.convert(e.locationInWindow, from: nil)
			self.scene.zoom(by: exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.004 : 0.04)),
					at: CGPoint(x: p.x, y: v.bounds.height - p.y))
			return nil
		}
	}

	required init?(coder: NSCoder) { fatalError() }

	isolated deinit {
		if let monitor { NSEvent.removeMonitor(monitor) }
	}

	func show() {
		scene.sim.update(app.model)
		NSApp.activate()
		showWindow(nil)
		window?.makeKeyAndOrderFront(nil)
	}

	func windowDidChangeOcclusionState(_ note: Notification) {
		visibility.visible = window?.occlusionState.contains(.visible) ?? false
		if visibility.visible { scene.sim.update(app.model) }
	}
}

/// The map's state between frames: the simulation, the camera, the sky
final class MapScene {
	var sim = MapSim()
	var cam = CGPoint.zero, zoom: CGFloat = 1
	var userZoom = false
	var size = CGSize.zero
	var last: Date?
	var hover = MapSim.Hit(), held = MapSim.Hit()
	var mouse = CGPoint(x: -1000, y: -1000)
	var panning = false, panFrom = CGPoint.zero, panCam = CGPoint.zero
	var lastWorld = Vec(), heldV = Vec(), lastMove = Date()

	struct Star {
		var u, v, f, size, a, tw, ph: Double
		var layer: Int
	}
	let stars: [Star]

	init() {
		// the sky: three layers, the nearer ones bigger and moving more
		var seed: UInt32 = 777
		func rnd() -> Double {
			seed = seed &* 1_664_525 &+ 1_013_904_223
			return Double(seed >> 8) / 16_777_216
		}
		var s: [Star] = []
		for (l, layer) in [(260, 0.12, 0.7), (130, 0.3, 1.1), (45, 0.6, 1.7)].enumerated() {
			for _ in 0..<layer.0 {
				s.append(Star(u: rnd(), v: rnd(), f: layer.1, size: layer.2 * (0.5 + rnd() * 0.7),
					      a: 0.35 + rnd() * 0.6, tw: 0.5 + rnd() * 2.5, ph: rnd() * 6.28, layer: l))
			}
		}
		stars = s
	}

	func world(_ s: CGPoint) -> Vec {
		Vec((s.x - size.width / 2) / zoom + cam.x - sim.drift.x, (s.y - size.height / 2) / zoom + cam.y - sim.drift.y)
	}

	func zoom(by k: CGFloat, at s: CGPoint) {
		let before = world(s)
		zoom = min(3, max(0.3, zoom * k))
		userZoom = true
		let after = world(s)
		cam.x += before.x - after.x
		cam.y += before.y - after.y
	}

	func recentre() {
		cam = .zero
		userZoom = false
	}

	/// A frame at @date: the simulation moves on, the camera fits
	func advance(to date: Date, drift: Bool) {
		let dt = min(0.05, last.map { date.timeIntervalSince($0) } ?? 0)
		last = date
		sim.step(dt, drift: drift)
		// fit everything in, unless the user zoomed
		if !userZoom && size.width > 0 {
			var reach = 120.0 // this Mac's label
			for b in sim.bodies where b.alpha >= 0.3 {
				reach = max(reach, hypot(b.p.x - sim.client.x, b.p.y - sim.client.y) + sim.orbits(b).routes + 30)
			}
			let half = min(size.width / 2 - 20, size.height / 2 - 24)
			let want = max(0.7, min(1, half / reach))
			zoom += (want - zoom) * min(1, dt * 1.5)
		}
		if held.what == .none && !panning && mouse.x > -1000 { hover = sim.pick(world(mouse)) }
	}
}

struct MapView: View {
	let app: AppController
	let scene: MapScene
	let visibility: MapVisibility
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !visibility.visible)) { ctx in
			Canvas { g, size in
				scene.size = size
				scene.advance(to: ctx.date, drift: !reduceMotion)
				MapPainter(scene: scene, model: app.model).draw(&g, size: size)
			}
		}
		.background(Color(hex: 0x07090e))
		.ignoresSafeArea()
		.onContinuousHover { phase in
			switch phase {
			case .active(let p): scene.mouse = p
			case .ended: scene.mouse = CGPoint(x: -1000, y: -1000)
				scene.hover = MapSim.Hit()
			}
		}
		.gesture(drag)
		.simultaneousGesture(TapGesture(count: 2).onEnded { scene.recentre() })
		.simultaneousGesture(MagnifyGesture().onChanged { v in
			scene.zoom(by: 1 + (v.magnification - 1) * 0.08, at: v.startLocation)
		})
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(summary)
	}

	var drag: some Gesture {
		DragGesture(minimumDistance: 0)
			.onChanged { v in
				let s = scene
				s.mouse = v.location
				if s.held.what == .none && !s.panning {
					let hit = s.sim.pick(s.world(v.startLocation))
					if hit.what == .body || hit.what == .client {
						s.held = hit
					} else {
						s.panning = true
						s.panFrom = v.startLocation
						s.panCam = s.cam
					}
				}
				if s.held.what != .none {
					let w = s.world(v.location)
					let now = Date()
					let dt = now.timeIntervalSince(s.lastMove)
					if dt > 0.001 && dt < 0.2 {
						s.heldV = Vec((w.x - s.lastWorld.x) / dt, (w.y - s.lastWorld.y) / dt)
					}
					s.lastWorld = w
					s.lastMove = now
					s.sim.hold(s.held.id, at: w)
				} else if s.panning {
					s.cam = CGPoint(x: s.panCam.x - (v.location.x - s.panFrom.x) / s.zoom,
							y: s.panCam.y - (v.location.y - s.panFrom.y) / s.zoom)
				}
			}
			.onEnded { _ in
				let s = scene
				if s.held.what != .none { s.sim.release(s.held.id, velocity: s.heldV) }
				s.held = MapSim.Hit()
				s.heldV = Vec()
				s.panning = false
			}
	}

	var summary: String {
		let m = app.model
		if !m.isConnected { return "Map: not connected" }
		let names = m.peers.map { Format.name($0, active: m.active) + " " + $0.state }
		return "Map of \(m.active): this Mac and \(m.peers.count) peers, " + names.joined(separator: ", ")
	}
}

/// One frame of the map
struct MapPainter {
	let scene: MapScene
	let model: Model
	static let sky: UInt32 = 0x07090e, sheet: UInt32 = 0x10131a, moon: UInt32 = 0xd9e2f2, route: UInt32 = 0xc4ccd9
	static let tau = 2 * Double.pi

	/// @x within one @period: a float clock would lose the frames of a map
	/// left open for days
	func cyc(_ x: Double, _ period: Double) -> Double { x.truncatingRemainder(dividingBy: period) }

	func c(_ hex: UInt32, _ a: Double = 1) -> Color { Color(hex: hex, opacity: a) }

	func glow(_ g: inout GraphicsContext, _ colour: UInt32, _ at: CGPoint, _ r: Double, _ alpha: Double, spark: Bool = false) {
		let rect = CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)
		let stops: [Gradient.Stop] = spark
			? [.init(color: .white.opacity(alpha), location: 0), .init(color: c(colour, 0.9 * alpha), location: 0.22),
			   .init(color: c(colour, 0), location: 1)]
			: [.init(color: c(colour, alpha), location: 0), .init(color: c(colour, 0), location: 1)]
		g.fill(Path(ellipseIn: rect), with: .radialGradient(Gradient(stops: stops), center: at, startRadius: 0, endRadius: r))
	}

	func text(_ g: inout GraphicsContext, _ s: String, _ font: Font, _ colour: Color, at p: CGPoint, anchor: UnitPoint) {
		g.draw(Text(s).font(font).foregroundStyle(colour), at: p, anchor: anchor)
	}

	func draw(_ g: inout GraphicsContext, size: CGSize) {
		let s = scene, sim = s.sim
		let W = size.width, H = size.height, z = s.zoom, t = sim.t
		let ox = s.cam.x - sim.drift.x, oy = s.cam.y - sim.drift.y
		let name = Font.system(size: 13, weight: .semibold), small = Font.system(size: 11)
		let mono = Font.system(size: 11, design: .monospaced)

		// the sky, nebulae, stars
		g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(c(MapPainter.sky)))
		glow(&g, 0x503caa, CGPoint(x: W * 0.78 - ox * 0.05, y: H * 0.25 - oy * 0.05), 380, 0.13)
		glow(&g, 0x14788c, CGPoint(x: W * 0.18 - ox * 0.05, y: H * 0.8 - oy * 0.05), 320, 0.1)
		let TW = W + 80, TH = H + 80
		func fmodPos(_ a: Double, _ m: Double) -> Double {
			let r = a.truncatingRemainder(dividingBy: m)
			return r < 0 ? r + m : r
		}
		for st in s.stars {
			let sx = fmodPos(st.u * TW - ox * st.f - (sim.wander * 3 * st.f).truncatingRemainder(dividingBy: TW), TW) - 40
			let sy = fmodPos(st.v * TH - oy * st.f, TH) - 40
			let a = st.a * (0.65 + 0.35 * sin(cyc(t * st.tw + st.ph, MapPainter.tau)))
			g.fill(Path(CGRect(x: sx, y: sy, width: st.size, height: st.size)), with: .color(c(st.layer == 2 ? 0xdfe8ff : 0xffffff, a)))
		}

		// the world: centred, panned, zoomed, wandering
		var w = g
		w.translateBy(x: W / 2 - ox * z, y: H / 2 - oy * z)
		w.scaleBy(x: z, y: z)
		let cl = CGPoint(x: sim.client.x, y: sim.client.y)
		func hot(_ b: Body) -> Bool { s.hover.id == b.id && s.hover.what != .none }

		// links: two lanes each, in and out; the one carrying all traffic, a beam
		for b in sim.bodies where b.alpha >= 0.02 {
			let up = b.peer.isUp
			let bp = CGPoint(x: b.p.x, y: b.p.y)
			if b.redirect && up {
				w.stroke(Path { $0.move(to: cl); $0.addLine(to: bp) },
					 with: .color(Theme.accent.opacity((0.07 + 0.03 * sin(cyc(t * 2, MapPainter.tau))) * b.alpha)),
					 style: StrokeStyle(lineWidth: 26, lineCap: .round))
			}
			for side in [1, -1] {
				let mid = sim.lane(b, side: side, t: 0.5, jitter: 0).mid
				let path = Path { $0.move(to: cl); $0.addQuadCurve(to: bp, control: CGPoint(x: mid.x, y: mid.y)) }
				let a = (up ? (hot(b) ? 0.35 : 0.16) : 0.08) * b.alpha
				w.stroke(path, with: .color((side > 0 ? Theme.download : Theme.upload).opacity(a)),
					 style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: up ? [] : [3, 5]))
			}
		}

		// traffic: sparks, added on, so where they cross they glow
		var add = w
		add.blendMode = .plusLighter
		for q in sim.particles {
			guard let b = sim.body(q.body) else { continue }
			let at = sim.lane(b, side: q.side, t: q.side > 0 ? 1 - q.t : q.t, jitter: q.jitter).point
			glow(&add, q.side > 0 ? 0x28d8ff : 0xf0a35e, CGPoint(x: at.x, y: at.y), 6 * q.size, sin(q.t * .pi) * b.alpha, spark: true)
		}

		// this Mac: a star; a dotted shield while DNS outside the tunnel is blocked
		let on = sim.connected
		let star: UInt32 = on ? 0x00ff9c : 0x8a8f98
		if on && sim.dnsBlock {
			w.stroke(Path(ellipseIn: CGRect(x: cl.x - 50, y: cl.y - 50, width: 100, height: 100)),
				 with: .color(Theme.accent.opacity(0.35)),
				 style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1.5, 3.5], dashPhase: cyc(t * 4, 5)))
		}
		let pulse = on ? 1 + 0.05 * sin(cyc(t * 1.6, MapPainter.tau)) : 1
		glow(&w, star, cl, 80 * pulse, on ? 0.26 : 0.1)
		glow(&w, star, cl, 30, on ? 0.45 : 0.2)
		glow(&w, on ? 0xc9ffe9 : 0x9aa0a8, cl, 19, 1, spark: true)
		text(&w, "This Mac", name, Theme.text, at: CGPoint(x: cl.x, y: cl.y + 30), anchor: .top)
		if !on {
			text(&w, model.serviceUp ? "Not connected" : "The uvpn service is not running", small, Theme.textDim,
			     at: CGPoint(x: cl.x, y: cl.y + 50), anchor: .top)
		}

		// the peers, with their moons (DNS domains) and satellites or belt (routes)
		for b in sim.bodies where b.alpha >= 0.02 {
			drawBody(&w, b, hot: hot(b), t: t, fonts: (name, small, mono))
		}

		// the heading, the hint, the tooltip: on the screen, not the world
		text(&g, sim.profile.isEmpty ? "uvpn" : sim.profile, Theme.heading, Theme.text, at: CGPoint(x: 20, y: 30), anchor: .topLeading)
		let up = sim.bodies.filter { !$0.gone && $0.peer.isUp }.count
		if on && !sim.bodies.isEmpty {
			text(&g, "\(up) of \(model.peers.count) peers up", small, Theme.textDim, at: CGPoint(x: 20, y: 54), anchor: .topLeading)
		}
		text(&g, "Drag the planets or the sky  ·  scroll to zoom  ·  double-click to recentre", small,
		     Theme.textDim.opacity(0.6), at: CGPoint(x: 20, y: H - 12), anchor: .bottomLeading)
		tooltip(&g, size: size, fonts: (name, small, mono))
	}

	func drawBody(_ w: inout GraphicsContext, _ b: Body, hot h: Bool, t: Double, fonts: (Font, Font, Font)) {
		let sim = scene.sim
		let A = b.alpha, x = b.p.x, y = b.p.y, r = b.r
		let bp = CGPoint(x: x, y: y)
		let up = b.peer.isUp
		let o = sim.orbits(b)
		if b.redirect && up {
			for i in 0..<3 {
				let k = (t * 0.5 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
				let rr = r + 10 + k * 40
				w.stroke(Path(ellipseIn: CGRect(x: x - rr, y: y - rr, width: 2 * rr, height: 2 * rr)),
					 with: .color(Theme.accent.opacity(0.35 * (1 - k) * A)), lineWidth: 1.5)
			}
		}
		if up && b.allNames {
			let rr = o.moons
			w.stroke(Path(ellipseIn: CGRect(x: x - rr, y: y - rr, width: 2 * rr, height: 2 * rr)),
				 with: .color(c(0xdce6ff, 0.4 * A)),
				 style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [0.2, 1.4], dashPhase: -cyc(t * 1.6, 1.6)))
			text(&w, "DNS: all names", fonts.1, c(0xdce6ff, 0.75 * A), at: CGPoint(x: x + rr + 6, y: y - rr * 0.55), anchor: .leading)
		} else if up {
			for (i, d) in b.peer.domains.enumerated() {
				let rr = o.moons + Double(i) * 13
				let a = cyc(t * (0.45 / Double(i + 1)), MapPainter.tau) + b.phase + Double(i) * 2.1
				w.stroke(Path(ellipseIn: CGRect(x: x - rr, y: y - rr, width: 2 * rr, height: 2 * rr)),
					 with: .color(.white.opacity(0.06 * A)), lineWidth: 1)
				let mx = x + cos(a) * rr, my = y + sin(a) * rr * 0.92
				// its name only on the upper side: below, the planet's own is
				let la = max(0, min(1, (0.35 - sin(a)) / 0.35))
				w.fill(Path(ellipseIn: CGRect(x: mx - 3.2, y: my - 3.2, width: 6.4, height: 6.4)),
				       with: .color(c(MapPainter.moon, A * (0.3 + 0.7 * la))))
				if la > 0.01 {
					let right = mx >= x
					text(&w, d, fonts.1, c(MapPainter.moon, (h ? 0.95 : 0.7) * A * la),
					     at: CGPoint(x: mx + (right ? 7 : -7), y: my), anchor: right ? .leading : .trailing)
				}
			}
		}
		let routes = b.peer.routes
		if up && !routes.isEmpty && routes.count <= MapSim.fewRoutes {
			for (i, rt) in routes.enumerated() {
				let a = -cyc(t * 0.18, MapPainter.tau) + b.phase + Double(i) * MapPainter.tau / Double(routes.count)
				let sx = x + cos(a) * o.routes, sy = y + sin(a) * o.routes
				var sat = w
				sat.translateBy(x: sx, y: sy)
				sat.rotate(by: .radians(a * 2))
				sat.fill(Path(CGRect(x: -3, y: -3, width: 6, height: 6)), with: .color(c(MapPainter.route, A)))
				sat.fill(Path(CGRect(x: -8, y: -1.2, width: 4, height: 2.4)), with: .color(Theme.download.opacity(0.6 * A)))
				sat.fill(Path(CGRect(x: 4, y: -1.2, width: 4, height: 2.4)), with: .color(Theme.download.opacity(0.6 * A)))
				let la = max(0, min(1, (0.35 - sin(a)) / 0.35))
				if la > 0.01 {
					let right = sx >= x
					text(&w, rt, fonts.2, c(MapPainter.route, (h ? 0.95 : 0.6) * A * la),
					     at: CGPoint(x: sx + (right ? 10 : -10), y: sy), anchor: right ? .leading : .trailing)
				}
			}
		} else if up && routes.count > MapSim.fewRoutes {
			let bh = scene.hover.what == .belt && scene.hover.id == b.id
			var belt = w
			belt.translateBy(x: x, y: y)
			belt.rotate(by: .radians(0.45))
			let n = 70
			for i in 0..<n {
				let a = Double(i) * MapPainter.tau / Double(n) + cyc(t * 0.12, MapPainter.tau)
				let j = Double((i * 37) % 11) / 11
				let bx = cos(a) * (o.routes + j * 8), by = sin(a) * (o.routes + j * 8) * 0.38
				let sz = 2 + j
				belt.fill(Path(CGRect(x: bx - 1, y: by - 1, width: sz, height: sz)),
					  with: .color(c(MapPainter.route, (bh || h ? 0.9 : 0.5) * (by < 0 ? 0.55 : 1) * A)))
			}
			text(&w, "\(routes.count) routes", fonts.1, c(MapPainter.route, (bh || h ? 1 : 0.75) * A),
			     at: CGPoint(x: x + o.routes + 14, y: y + o.routes * 0.42), anchor: .leading)
		}

		// the planet: a halo, a ringed one for a mesh peer, its state's ring
		glow(&w, b.colour, bp, r * 2.6, 0.28 * A)
		let mesh = b.peer.isMesh
		func ring(front: Bool) {
			var rg = w
			rg.translateBy(x: x, y: y)
			rg.rotate(by: .degrees(-20))
			let rx = r * 1.9, ry = r * 0.55
			var p = Path()
			let start = front ? 0.0 : Double.pi
			for k in 0...24 {
				let a = start + Double.pi * Double(k) / 24
				let pt = CGPoint(x: cos(a) * rx, y: sin(a) * ry)
				if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
			}
			rg.stroke(p, with: .color(c(b.colour, (front ? 0.75 : 0.55) * A)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
		}
		if mesh { ring(front: false) }
		let mixWhite = mix(b.colour, 0.55, 0xffffff), mixBlack = mix(b.colour, 0.75, 0x000000)
		w.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
		       with: .radialGradient(Gradient(stops: [.init(color: c(mixWhite, A), location: 0), .init(color: c(b.colour, A), location: 0.55),
							       .init(color: c(mixBlack, A), location: 1)]),
					     center: CGPoint(x: x - r * 0.4, y: y - r * 0.45), startRadius: 0, endRadius: r * 1.45))
		for i in -1...1 { // bands
			let k = (1 - pow(Double(i) * 0.38, 2)).squareRoot()
			w.stroke(Path(ellipseIn: CGRect(x: x - r * k, y: y + Double(i) * r * 0.38 - r * 0.08, width: 2 * r * k, height: r * 0.16)),
				 with: .color(.white.opacity(0.05 * A)), lineWidth: 1)
		}
		if mesh { ring(front: true) }
		let st = b.peer.state
		let sc: Color = st == "up" ? Theme.accent : st == "connecting" ? Theme.warn : Theme.idle
		w.stroke(Path(ellipseIn: CGRect(x: x - r - 6, y: y - r - 6, width: 2 * r + 12, height: 2 * r + 12)),
			 with: .color(sc.opacity((h ? 1 : 0.8) * A)),
			 style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: st == "connecting" ? [2.5, 2.5] : [], dashPhase: -cyc(t * 10, 5)))
		let ly = y + r + 12 + (mesh ? 4 : 0)
		text(&w, b.label, fonts.0, Theme.text.opacity(A), at: CGPoint(x: x, y: ly), anchor: .top)
		if up {
			text(&w, "in " + Format.rate(b.rx), fonts.1, Theme.download.opacity(A), at: CGPoint(x: x - 5, y: ly + 18), anchor: .topTrailing)
			text(&w, "out " + Format.rate(b.tx), fonts.1, Theme.upload.opacity(A), at: CGPoint(x: x + 5, y: ly + 18), anchor: .topLeading)
		} else {
			text(&w, b.gone ? "gone" : Format.state(b.peer), fonts.1, sc.opacity(A), at: CGPoint(x: x, y: ly + 18), anchor: .top)
		}
		if b.redirect && up {
			text(&w, "carries all traffic", fonts.1, Theme.accent.opacity(A), at: CGPoint(x: x, y: ly + 33), anchor: .top)
		}
	}

	func mix(_ c: UInt32, _ k: Double, _ to: UInt32) -> UInt32 {
		func ch(_ s: UInt32) -> UInt32 {
			let a = Double((c >> s) & 0xff), b = Double((to >> s) & 0xff)
			return UInt32(a + (b - a) * k) << s
		}
		return ch(16) | ch(8) | ch(0)
	}

	func tooltip(_ g: inout GraphicsContext, size: CGSize, fonts: (Font, Font, Font)) {
		let s = scene, sim = s.sim
		guard s.hover.what != .none, s.held.what == .none, !s.panning else { return }
		var L: [(String, Color, Font)] = []
		func join(_ xs: [String]) -> String {
			let shown = 4
			var r = xs.prefix(shown).joined(separator: ", ")
			if xs.count > shown { r += "  +\(xs.count - shown) more" }
			return r
		}
		let b = sim.body(s.hover.id)
		switch s.hover.what {
		case .client:
			L.append(("This Mac", Theme.text, fonts.0))
			if !sim.connected {
				L.append(("Not connected", Theme.textDim, fonts.1))
			} else {
				L.append(("Profile \(sim.profile), \(model.state)", Theme.textDim, fonts.1))
				L.append((sim.dnsBlock ? "DNS outside the tunnel: blocked" : "DNS outside the tunnel: not blocked",
					  sim.dnsBlock ? Theme.accent : Theme.textDim, fonts.1))
				let via = sim.bodies.last { $0.redirect && $0.peer.isUp }?.label ?? ""
				L.append((via.isEmpty ? "Only the routes go through the tunnel" : "All traffic via " + via, Theme.textDim, fonts.1))
			}
		case .belt:
			guard let b else { return }
			let rs = b.peer.routes
			L.append(("\(b.label): \(rs.count) routes", Theme.text, fonts.0))
			for r in rs.prefix(16) { L.append((r, c(MapPainter.route), fonts.2)) }
			if rs.count > 16 { L.append(("and \(rs.count - 16) more", Theme.textDim, fonts.1)) }
		case .body:
			guard let b else { return }
			let pe = b.peer
			let up = pe.isUp && !b.gone
			L.append(("\(b.label)  (\(pe.isMesh ? "mesh peer" : "server"), \(b.gone ? "gone" : pe.state))", Theme.text, fonts.0))
			let vpn = [pe.vpn4, pe.vpn6].filter { !$0.isEmpty }.joined(separator: ", ")
			if !vpn.isEmpty { L.append(("VPN address " + vpn, Theme.textDim, fonts.1)) }
			if !pe.remote.isEmpty { L.append(("Remote \(pe.remote)" + (pe.proto.isEmpty ? "" : " (\(pe.proto))"), Theme.textDim, fonts.1)) }
			if up {
				L.append(("In \(Format.rate(b.rx))   Out \(Format.rate(b.tx))", Theme.text, fonts.1))
				if pe.uptime >= 0 { L.append(("Up " + Format.duration(pe.uptime), Theme.textDim, fonts.1)) }
				if !pe.dns.isEmpty {
					L.append(("DNS " + join(pe.dns), Theme.textDim, fonts.1))
					L.append(("Domains: " + (b.allNames ? "all names" : join(pe.domains)), Theme.textDim, fonts.1))
				}
				if b.redirect { L.append(("Carries all traffic", Theme.accent, fonts.1)) }
				L.append(("Routes: \(pe.routes.count)", Theme.textDim, fonts.1))
			} else if !b.gone {
				L.append((Format.state(pe), Theme.textDim, fonts.1))
			}
		case .none:
			return
		}
		let resolved = L.map { g.resolve(Text($0.0).font($0.2).foregroundStyle($0.1)) }
		let w = resolved.map { $0.measure(in: CGSize(width: 2000, height: 100)).width }.max() ?? 0
		let bw = min(w + 26, max(60, size.width - 16)), bh = Double(L.count) * 18 + 14
		var bx = s.mouse.x + 16, by = s.mouse.y + 16
		if bx + bw > size.width - 8 { bx = max(8, s.mouse.x - bw - 12) }
		if by + bh > size.height - 8 { by = max(8, size.height - 8 - bh) }
		let rr = Path(roundedRect: CGRect(x: bx, y: by, width: bw, height: bh), cornerRadius: 8)
		g.fill(rr, with: .color(c(MapPainter.sheet, 0.95)))
		g.stroke(rr, with: .color(.white.opacity(0.1)), lineWidth: 1)
		for (i, t) in resolved.enumerated() {
			g.draw(t, at: CGPoint(x: bx + 13, y: by + 7 + Double(i) * 18), anchor: .topLeading)
		}
	}
}
