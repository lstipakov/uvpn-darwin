// SPDX-License-Identifier: MPL-2.0
// Debug builds only: with UVPN_SNAPSHOTS=<dir>, the app walks through the
// mock's scenarios and writes each window, as drawn, to <dir> as PNG.  For
// looking at the GUI from a script, where screen capture is not allowed.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

#if DEBUG
import AppKit

extension AppDelegate {
	func runSnapshots(to dir: String) {
		Task {
			@MainActor func shot(_ name: String, _ w: NSWindow?) {
				guard let w, let v = w.contentView else { return }
				// the backdrop does not draw offscreen: the window's dark instead
				let size = v.bounds.size
				guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
				v.cacheDisplay(in: v.bounds, to: rep)
				let img = NSImage(size: size)
				img.lockFocus()
				NSColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 1).setFill()
				NSRect(origin: .zero, size: size).fill()
				rep.draw(in: NSRect(origin: .zero, size: size))
				img.unlockFocus()
				guard let tiff = img.tiffRepresentation, let bmp = NSBitmapImageRep(data: tiff),
				      let png = bmp.representation(using: .png, properties: [:]) else { return }
				try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
			}
			func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
			let main = mainWindow
			if ProcessInfo.processInfo.environment["UVPN_SNAPSHOTS_CONNECTING"] != nil {
				// each profile while it connects, every half second
				await wait(2)
				for p in (ProcessInfo.processInfo.environment["UVPN_SNAPSHOTS_PROFILES"] ?? "office,home,sso,totp,unreachable,mesh-lab").split(separator: ",").map(String.init) {
					app.connect(p)
					for i in 0..<6 {
						await wait(0.5)
						if let w = main, let v = w.contentView {
							NSLog("uvpn shot %@-%d: window %.0f, content %.0f", p, i, w.frame.height, v.bounds.height)
						}
						shot("c-\(p)-\(i)", main)
					}
					app.disconnect()
					await wait(1.5)
				}
				NSApp.terminate(nil)
				return
			}
			await wait(2)
			shot("1-idle", main)
			app.connect("office")
			await wait(1)
			shot("2-connecting", main)
			await wait(6)
			shot("3-office", main)
			app.connect("home")
			await wait(7)
			shot("4-home", main)
			app.connect("mesh-lab")
			await wait(9)
			shot("5-mesh", main)
			showMap()
			await wait(4)
			shot("6-map", mapWindowForSnapshots)
			app.connect("totp")
			await wait(3)
			shot("7-totp", main)
			app.disconnect()
			app.setMockRunning(false)
			await wait(2)
			shot("8-down", main)
			NSApp.terminate(nil)
		}
	}
}
#endif
