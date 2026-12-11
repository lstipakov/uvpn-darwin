// SPDX-License-Identifier: MPL-2.0
// uvpn for the Mac: a menu-bar app.  The icon opens its one window; closing
// it (or Esc) hides it again.  The log and the map have windows of their own.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import AppKit
import SwiftUI
import UVPNCore

@main
struct UVPNApp: App {
	@NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

	var body: some Scene {
		Settings { EmptyView() }
	}
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
	let app = AppController()
	private var statusItem: NSStatusItem!
	private var main: MainWindowController!
	private var logWindow: LogWindowController?
	private var mapWindow: MapWindowController?
	private var iconState = -1

	func applicationDidFinishLaunching(_ note: Notification) {
		NSApp.appearance = NSAppearance(named: .darkAqua)
		main = MainWindowController(app: app, actions: .init(
			showLog: { [weak self] in self?.showLog() },
			showMap: { [weak self] in self?.showMap() }))

		statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
		if let b = statusItem.button {
			b.target = self
			b.action = #selector(statusClicked(_:))
			b.sendAction(on: [.leftMouseUp, .rightMouseUp])
			b.setAccessibilityLabel("uvpn")
		}
		updateIcon()
		app.onChange.append { [weak self] in self?.updateIcon() }
		app.start()
		showMain()
		#if DEBUG
		if let dir = ProcessInfo.processInfo.environment["UVPN_SNAPSHOTS"] { runSnapshots(to: dir) }
		#endif
	}

	var mainWindow: NSWindow? { main.window }
	var mapWindowForSnapshots: NSWindow? { mapWindow?.window }

	func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
		showMain()
		return false
	}

	@objc func showMain() { main.show() }

	@objc private func statusClicked(_ sender: NSStatusBarButton) {
		let e = NSApp.currentEvent
		if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
			let menu = buildMenu()
			statusItem.menu = menu
			statusItem.button?.performClick(nil)
			statusItem.menu = nil
		} else if main.window?.isVisible == true && main.window?.isKeyWindow == true {
			main.window?.orderOut(nil)
		} else {
			showMain()
		}
	}

	private func buildMenu() -> NSMenu {
		let m = NSMenu()
		m.addItem(withTitle: "Open uvpn", action: #selector(showMain), keyEquivalent: "").target = self
		let model = app.model
		if model.serviceUp {
			if model.isIdle {
				let c = m.addItem(withTitle: "Connect \(app.profile)", action: #selector(menuPrimary), keyEquivalent: "")
				c.target = self
				c.isEnabled = !app.profile.isEmpty
			} else {
				m.addItem(withTitle: "Disconnect \(model.active)", action: #selector(menuPrimary), keyEquivalent: "").target = self
			}
		}
		m.addItem(.separator())
		m.addItem(withTitle: "Show Log", action: #selector(showLogItem), keyEquivalent: "").target = self
		m.addItem(withTitle: "Show Map", action: #selector(showMapItem), keyEquivalent: "").target = self
		if app.mock != nil {
			m.addItem(.separator())
			let svc = m.addItem(withTitle: "Mock Service Running", action: #selector(toggleMock), keyEquivalent: "")
			svc.target = self
			svc.state = app.mockRunning ? .on : .off
		}
		m.addItem(.separator())
		m.addItem(withTitle: "Quit uvpn", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
		return m
	}

	@objc private func menuPrimary() { app.primary() }
	@objc private func showLogItem() { showLog() }
	@objc private func showMapItem() { showMap() }
	@objc private func toggleMock() { app.setMockRunning(!app.mockRunning) }

	func showLog() {
		if logWindow == nil { logWindow = LogWindowController(store: app.log) }
		logWindow?.show()
	}

	func showMap() {
		if mapWindow == nil { mapWindow = MapWindowController(app: app) }
		mapWindow?.show()
	}

	/// The menu-bar icon: the logo, in the state's colours
	private func updateIcon() {
		let m = app.model
		let s = m.isConnected ? 2 : m.isIdle ? 0 : 1
		guard s != iconState else { return }
		iconState = s
		statusItem.button?.image = AppDelegate.icon(state: s)
		statusItem.button?.setAccessibilityValue(s == 2 ? "Connected" : s == 1 ? "Connecting" : "Not connected")
	}

	static func icon(state: Int) -> NSImage {
		let size = NSSize(width: 18, height: 18)
		let img = NSImage(size: size, flipped: false) { r in
			let c = CGPoint(x: r.midX, y: r.midY)
			func diamond(_ rad: CGFloat) -> NSBezierPath {
				let p = NSBezierPath()
				p.move(to: CGPoint(x: c.x, y: c.y + rad))
				p.line(to: CGPoint(x: c.x + rad, y: c.y))
				p.line(to: CGPoint(x: c.x, y: c.y - rad))
				p.line(to: CGPoint(x: c.x - rad, y: c.y))
				p.close()
				return p
			}
			let edge: NSColor, core: NSColor
			switch state {
			case 2: (edge, core) = (NSColor(hex: 0x00ff9c), NSColor(hex: 0x28d8ff))
			case 1: (edge, core) = (NSColor(hex: 0xf0c060), NSColor(hex: 0xf0a35e))
			default: (edge, core) = (NSColor(hex: 0xd0d3d8), NSColor(hex: 0xd0d3d8, alpha: 0.55))
			}
			let outer = diamond(7.2)
			outer.lineWidth = 1.7
			outer.lineJoinStyle = .miter
			edge.setStroke()
			outer.stroke()
			core.setFill()
			diamond(3.1).fill()
			return true
		}
		img.isTemplate = false
		return img
	}
}
