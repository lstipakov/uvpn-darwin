// SPDX-License-Identifier: MPL-2.0
//
// UvpnUI: the orb, a diamond with a pulsing halo
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import SwiftUI

struct OrbView: View {
    enum Phase { case idle, connecting, connected }

    var phase: Phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: phase == .idle || reduceMotion)) { tl in
            Canvas { ctx, size in
                draw(&ctx, size: size, t: tl.date.timeIntervalSinceReferenceDate)
            }
        }
        .frame(width: 140, height: 140)
        .accessibilityHidden(true)
    }

    private var colours: (edge: Color, core: Color, edgeAlpha: Double, coreAlpha: Double, speed: Double) {
        switch phase {
        case .idle: (Theme.orbOff, Theme.orbOff, 0.7, 0.5, 0)
        case .connecting: (Theme.warn, Theme.upload, 1, 1, 4.0)
        case .connected: (Theme.orbOn, Theme.download, 1, 1, 1.6)
        }
    }

    private func diamond(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: c.x, y: c.y - r))
            p.addLine(to: CGPoint(x: c.x + r, y: c.y))
            p.addLine(to: CGPoint(x: c.x, y: c.y + r))
            p.addLine(to: CGPoint(x: c.x - r, y: c.y))
            p.closeSubpath()
        }
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let r = min(size.width, size.height) * 0.3
        let k = colours
        if phase != .idle {
            // 6 strokes moving out, each fading as it goes
            for i in 0..<6 {
                let f = (t * k.speed / 4 + Double(i) / 6).truncatingRemainder(dividingBy: 1)
                let rr = r * (1 + 0.65 * f)
                ctx.stroke(diamond(c, rr), with: .color(k.edge.opacity(0.45 * (1 - f))), lineWidth: 1.5)
            }
        }
        ctx.stroke(diamond(c, r), with: .color(k.edge.opacity(k.edgeAlpha)), lineWidth: 3)
        ctx.fill(diamond(c, r * 0.45), with: .color(k.core.opacity(k.coreAlpha)))
    }
}
