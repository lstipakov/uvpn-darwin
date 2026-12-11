// SPDX-License-Identifier: MPL-2.0
// The connection, as the logo: an outline in the state's colour around a
// diamond, with a glow that breathes: slowly when connected, quickly while
// connecting, not at all when idle.  Frames only while something moves:
// 30 a second connecting, 15 for the slow pulse, none idle, hidden or with
// Reduce Motion on.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import SwiftUI
import UVPNCore

enum OrbState {
	case idle, connecting, connected

	init(_ m: Model) {
		if m.isConnected { self = .connected } else if m.isBusy { self = .connecting } else { self = .idle }
	}
}

struct OrbView: View {
	var state: OrbState
	var animate: Bool
	var radius: CGFloat = 34

	var body: some View {
		let moving = animate && state != .idle
		TimelineView(.animation(minimumInterval: state == .connecting ? 1.0 / 30 : 1.0 / 15, paused: !moving)) { ctx in
			// seconds as a Double: a float clock stops after days
			let t = moving ? ctx.date.timeIntervalSinceReferenceDate : 0
			Canvas { g, size in
				OrbView.draw(&g, centre: CGPoint(x: size.width / 2, y: size.height / 2), radius: radius, state: state, t: t)
			}
		}
	}

	static func draw(_ g: inout GraphicsContext, centre c: CGPoint, radius r: CGFloat, state s: OrbState, t: Double) {
		let edge = s == .connected ? Theme.accent : s == .connecting ? Theme.warn : Theme.idle
		let core = s == .connected ? Theme.download : s == .connecting ? Theme.upload : Theme.idle
		let outer = Diamond.path(centre: c, radius: r)
		let inner = Diamond.path(centre: c, radius: r * 0.43)
		let join = StrokeStyle(lineWidth: r * 0.076, lineJoin: .miter)
		if s != .idle {
			let speed = s == .connected ? 1.6 : 4.0
			let pulse = 0.5 + 0.5 * sin(t * speed)
			for i in stride(from: 6, through: 1, by: -1) {
				let a = 0.035 * Double(7 - i) * (0.6 + 0.4 * pulse)
				g.stroke(outer, with: .color(edge.opacity(a)),
					 style: StrokeStyle(lineWidth: r * (0.065 + CGFloat(i) * 0.087), lineJoin: .miter))
			}
			// a soft light from the core
			var glow = g
			glow.addFilter(.blur(radius: r * 0.25))
			glow.fill(inner, with: .color(core.opacity(0.45 + 0.2 * pulse)))
		}
		g.stroke(outer, with: .color(edge.opacity(s == .idle ? 0.7 : 1)), style: join)
		g.fill(inner, with: .color(core.opacity(s == .idle ? 0.5 : 1)))
	}
}

/// The last minute of traffic, download over upload, scaled to its peak.
/// It scrolls on between samples (a second apart) while frames may run:
/// 15 a second, as the orb's pulse.
struct GraphView: View {
	var model: Model
	var animate = false

	var body: some View {
		ZStack(alignment: .top) {
			TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !animate)) { _ in
				// how far into the second since the last sample
				// signed: a sample is stamped on the second, up to 100 ms after its poll
				let since = model.sampledAt == 0 ? 0 : Double(Int64(bitPattern: AppController.nowMs() &- model.sampledAt)) / 1000
				// up to 2: a late sample doesn't stop the scroll; the newest
				// value holds to the edge, and the grid lines up when it comes
				let phase = animate ? min(max(since, 0), 2) : 0
				Canvas { g, size in GraphView.draw(&g, size: size, model: model, phase: phase) }
			}
			HStack {
				SectionLabel(text: "LAST 60 SECONDS")
				Spacer()
				SectionLabel(text: "peak " + Format.rate(max(model.peak.rx, model.peak.tx)))
			}
			.padding(.horizontal, 14)
			.padding(.top, 11)
		}
		.card()
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Traffic in the last 60 seconds: peak download \(Format.rate(model.peak.rx)), peak upload \(Format.rate(model.peak.tx))")
	}

	static func draw(_ g: inout GraphicsContext, size: CGSize, model m: Model, phase: Double = 0) {
		let l: CGFloat = 14, rt = size.width - 14, top: CGFloat = 34, bot = size.height - 12
		for i in 1..<4 {
			let y = top + (bot - top) * CGFloat(i) / 4
			g.stroke(Path { $0.move(to: CGPoint(x: l, y: y)); $0.addLine(to: CGPoint(x: rt, y: y)) },
				 with: .color(.white.opacity(0.06)), lineWidth: 1)
		}
		let h = m.history
		guard h.count >= 2 else { return }
		// at least 1 KB/s full height: an idle tunnel stays flat
		let peak = max(m.peak.rx, m.peak.tx, 1024)
		let n = Model.history, off = n - h.count
		var plot = g
		plot.clip(to: Path(CGRect(x: l, y: 0, width: rt - l, height: size.height)))
		for k in 0..<2 {
			let c = k == 0 ? Theme.download : Theme.upload
			func pt(_ i: Int) -> CGPoint {
				let v = k == 0 ? h[i].rx : h[i].tx
				return CGPoint(x: l + (rt - l) * (CGFloat(off + i) - CGFloat(phase)) / CGFloat(n - 1),
					       y: bot - CGFloat(v / peak) * (bot - top) * 0.92)
			}
			var line = Path()
			line.move(to: pt(0))
			for i in 1..<h.count {
				// smooth: the control points halfway across
				let a = pt(i - 1), b = pt(i)
				line.addCurve(to: b, control1: CGPoint(x: (a.x + b.x) / 2, y: a.y), control2: CGPoint(x: (a.x + b.x) / 2, y: b.y))
			}
			// the newest value holds to the edge until the next sample
			let last = pt(h.count - 1)
			line.addLine(to: CGPoint(x: rt, y: last.y))
			var area = line
			area.addLine(to: CGPoint(x: rt, y: bot))
			area.addLine(to: CGPoint(x: pt(0).x, y: bot))
			area.closeSubpath()
			plot.fill(area, with: .linearGradient(Gradient(colors: [c.opacity(0.32), c.opacity(0)]),
							   startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bot)))
			var glow = plot
			glow.addFilter(.blur(radius: 3))
			glow.stroke(line, with: .color(c.opacity(0.5)), lineWidth: 2)
			plot.stroke(line, with: .color(c), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
		}
	}
}
