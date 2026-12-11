// SPDX-License-Identifier: MPL-2.0
// The app icon, drawn: the logo (a green diamond outline around a cyan
// diamond) glowing on a dark, rounded square.  Writes the sizes the asset
// catalog needs:  swift scripts/make-icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func colour(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
	NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
		blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func diamond(_ c: CGPoint, _ r: CGFloat) -> CGPath {
	let p = CGMutablePath()
	p.move(to: CGPoint(x: c.x, y: c.y + r))
	p.addLine(to: CGPoint(x: c.x + r, y: c.y))
	p.addLine(to: CGPoint(x: c.x, y: c.y - r))
	p.addLine(to: CGPoint(x: c.x - r, y: c.y))
	p.closeSubpath()
	return p
}

func render(_ px: Int) -> Data {
	let s = CGFloat(px)
	let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
				   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
				   bytesPerRow: 0, bitsPerPixel: 0)!
	NSGraphicsContext.saveGraphicsState()
	NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
	let g = NSGraphicsContext.current!.cgContext
	// the macOS icon grid: a rounded square inset by about a tenth
	let inset = s * 0.098, box = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
	let shape = CGPath(roundedRect: box, cornerWidth: box.width * 0.225, cornerHeight: box.width * 0.225, transform: nil)
	g.saveGState()
	g.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: colour(0x000000, 0.5).cgColor)
	g.addPath(shape)
	g.setFillColor(colour(0x0b0e14).cgColor)
	g.fillPath()
	g.restoreGState()
	g.saveGState()
	g.addPath(shape)
	g.clip()
	let space = CGColorSpaceCreateDeviceRGB()
	let bg = CGGradient(colorsSpace: space, colors: [colour(0x1a2230).cgColor, colour(0x07090e).cgColor] as CFArray, locations: [0, 1])!
	g.drawLinearGradient(bg, start: CGPoint(x: 0, y: box.maxY), end: CGPoint(x: 0, y: box.minY), options: [])
	let c = CGPoint(x: s / 2, y: s / 2), r = box.width * 0.3
	// the glow
	let halo = CGGradient(colorsSpace: space, colors: [colour(0x00ff9c, 0.35).cgColor, colour(0x00ff9c, 0).cgColor] as CFArray, locations: [0, 1])!
	g.drawRadialGradient(halo, startCenter: c, startRadius: 0, endCenter: c, endRadius: r * 1.9, options: [])
	for i in stride(from: 6, through: 1, by: -1) {
		g.addPath(diamond(c, r))
		g.setStrokeColor(colour(0x00ff9c, 0.04 * CGFloat(7 - i)).cgColor)
		g.setLineWidth(r * (0.065 + CGFloat(i) * 0.087))
		g.setLineJoin(.miter)
		g.strokePath()
	}
	g.addPath(diamond(c, r))
	g.setStrokeColor(colour(0x00ff9c).cgColor)
	g.setLineWidth(r * 0.09)
	g.strokePath()
	g.setShadow(offset: .zero, blur: r * 0.3, color: colour(0x28d8ff, 0.8).cgColor)
	g.addPath(diamond(c, r * 0.43))
	g.setFillColor(colour(0x28d8ff).cgColor)
	g.fillPath()
	g.restoreGState()
	// a hairline edge
	g.addPath(shape)
	g.setStrokeColor(colour(0xffffff, 0.08).cgColor)
	g.setLineWidth(max(1, s / 512))
	g.strokePath()
	NSGraphicsContext.restoreGraphicsState()
	return rep.representation(using: .png, properties: [:])!
}

var images: [String] = []
for pt in [16, 32, 128, 256, 512] {
	for scale in [1, 2] {
		let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
		try! render(pt * scale).write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
		images.append("{\"size\":\"\(pt)x\(pt)\",\"idiom\":\"mac\",\"filename\":\"\(name)\",\"scale\":\"\(scale)x\"}")
	}
}
let json = "{\"images\":[\n" + images.joined(separator: ",\n") + "\n],\"info\":{\"version\":1,\"author\":\"xcode\"}}\n"
try! json.write(toFile: out + "/Contents.json", atomically: true, encoding: .utf8)
