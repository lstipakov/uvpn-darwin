// SPDX-License-Identifier: MPL-2.0
// The look (approved for Windows 2026-12-09, the same on the Mac): dark and
// translucent; the logo, a green diamond outline around a cyan diamond.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import AppKit
import SwiftUI

enum Theme {
	static let accent = Color(hex: 0x00ff9c) // the logo's green: connected
	static let download = Color(hex: 0x28d8ff) // the logo's cyan
	static let upload = Color(hex: 0xf0a35e)
	static let warn = Color(hex: 0xf0c060) // connecting, sign-in needed
	static let idle = Color(hex: 0x8a8f98) // disconnected
	static let text = Color.white
	static let textDim = Color(hex: 0xa8adb5)
	static let onAccent = Color(hex: 0x0b1a13)

	static let width: CGFloat = 440
	static let minHeight: CGFloat = 340
	static let margin: CGFloat = 20

	static let title = Font.system(size: 22, weight: .semibold)
	static let heading = Font.system(size: 15, weight: .semibold)
	static let body = Font.system(size: 12)
	static let label = Font.system(size: 10, weight: .semibold)
	static let mono = Font.system(size: 11, design: .monospaced)
	static let monoNS = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

	static func colour(_ hex: UInt32) -> Color { Color(hex: hex) }
}

extension Color {
	init(hex: UInt32, opacity: Double = 1) {
		self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
			  blue: Double(hex & 0xff) / 255, opacity: opacity)
	}
}

extension NSColor {
	convenience init(hex: UInt32, alpha: CGFloat = 1) {
		self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
			  blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
	}
}

/// The logo's shape
struct Diamond: Shape {
	func path(in r: CGRect) -> Path {
		Path { p in
			p.move(to: CGPoint(x: r.midX, y: r.minY))
			p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
			p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
			p.addLine(to: CGPoint(x: r.minX, y: r.midY))
			p.closeSubpath()
		}
	}

	static func path(centre c: CGPoint, radius r: CGFloat) -> Path {
		Diamond().path(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
	}
}

/// A raised surface over the backdrop
struct Card: ViewModifier {
	var fill = 0.055
	func body(content: Content) -> some View {
		content
			.background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(fill)))
			.overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.07), lineWidth: 1))
	}
}

extension View {
	func card(fill: Double = 0.055) -> some View { modifier(Card(fill: fill)) }
}

/// Small capitals over a section
struct SectionLabel: View {
	var text: String
	var colour = Theme.textDim
	var body: some View {
		Text(text)
			.font(Theme.label)
			.tracking(0.6)
			.foregroundStyle(colour.opacity(0.8))
	}
}

/// A quiet text button: "Show log", "Show map"
struct QuietButton: View {
	var title: String
	var action: () -> Void
	@State private var hover = false

	var body: some View {
		Button(action: action) {
			Text(title)
				.font(Theme.body)
				.foregroundStyle(Theme.textDim.opacity(hover ? 1 : 0.75))
				.padding(.horizontal, 10)
				.padding(.vertical, 5)
				.background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(hover ? 0.06 : 0)))
		}
		.buttonStyle(.plain)
		.onHover { hover = $0 }
	}
}
