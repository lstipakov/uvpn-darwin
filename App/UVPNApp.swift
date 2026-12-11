// SPDX-License-Identifier: MPL-2.0
// uvpn for the Mac, as a Mac app: in the Dock, with the standard menus,
// and a menu-bar item for the connection.  Closing the window (Cmd-W) leaves
// uvpn running; the Dock icon, the menu-bar item or Cmd-0 bring it back;
// Cmd-Q quits.  The log and the map have windows of their own.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import AppKit
import ServiceManagement
import SwiftUI
import UVPNCore

@main
struct UVPNApp: App {
	@NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

	var body: some Scene {
		Settings { SettingsView(delegate: delegate) }
			.commands {
				CommandGroup(replacing: .newItem) {
					Button("Add Profile…") { delegate.app.addProfile() }
						.keyboardShortcut("o")
				}
				CommandMenu("Connection") {
					let m = delegate.app.model
					Button(m.isIdle ? "Connect \(delegate.app.profile)" : "Disconnect \(m.active)") {
						delegate.app.primary()
					}
					.keyboardShortcut("k")
					.disabled(!m.serviceUp || m.state == "disconnecting" || (m.isIdle && delegate.app.profile.isEmpty))
				}
				CommandGroup(before: .windowList) {
					Button("uvpn") { delegate.showMain() }
						.keyboardShortcut("0")
					Button("Log") { delegate.showLog() }
						.keyboardShortcut("l")
					Button("Map") { delegate.showMap() }
						.keyboardShortcut("m", modifiers: [.command, .shift])
					Divider()
				}
			}
	}
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
	let app = AppController()
	private var statusItem: NSStatusItem!
	private var main: MainWindowController!
	private var logWindow: LogWindowController?
	private var mapWindow: MapWindowController?
	private var iconState = -1
	static let menuBarKey = "showInMenuBar"

	func applicationDidFinishLaunching(_ note: Notification) {
		NSApp.appearance = NSAppearance(named: .darkAqua)
		UserDefaults.standard.register(defaults: [AppDelegate.menuBarKey: true])
		main = MainWindowController(app: app, actions: .init(
			showLog: { [weak self] in self?.showLog() },
			showMap: { [weak self] in self?.showMap() }))

		// the menu-bar item: a menu, as menu-bar items have
		statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
		statusItem.button?.setAccessibilityLabel("uvpn")
		let menu = NSMenu()
		menu.delegate = self
		statusItem.menu = menu
		statusItem.isVisible = UserDefaults.standard.bool(forKey: AppDelegate.menuBarKey)
		updateIcon()
		app.onChange.append { [weak self] in self?.updateIcon() }
		app.start()
		showMain()
		#if DEBUG
		if let dir = ProcessInfo.processInfo.environment["UVPN_SNAPSHOTS"] { runSnapshots(to: dir) }
		// UVPN_DEMO=<profile>: connect it 3 s after launch, for recording
		if let p = ProcessInfo.processInfo.environment["UVPN_DEMO"] {
			Task {
				try? await Task.sleep(for: .seconds(3))
				app.connect(p)
			}
		}
		#endif
	}

	var mainWindow: NSWindow? { main.window }
	var mapWindowForSnapshots: NSWindow? { mapWindow?.window }

	/// The Dock icon clicked, or uvpn opened again: its window
	func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
		if !hasVisibleWindows { showMain() }
		return true
	}

	func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

	@objc func showMain() { main.show() }

	func setMenuBarItem(_ on: Bool) {
		UserDefaults.standard.set(on, forKey: AppDelegate.menuBarKey)
		statusItem.isVisible = on
	}

	/// The menu-bar item's menu, as things are when it opens
	func menuNeedsUpdate(_ m: NSMenu) {
		m.removeAllItems()
		let model = app.model
		let state: String
		if !model.serviceUp { state = "The uvpn service is not running" }
		else if model.isConnected { state = "\(model.active): connected" + (model.uptime >= 0 ? ", " + Format.duration(model.uptime) : "") }
		else if model.isIdle { state = "Not connected" }
		else if !model.authSeq.isEmpty { state = "\(model.active): sign-in needed" }
		else { state = "\(model.active): \(model.state)…" }
		m.addItem(withTitle: state, action: nil, keyEquivalent: "").isEnabled = false
		if model.serviceUp && model.state != "disconnecting" {
			let title = model.isIdle ? "Connect \(app.profile)" : model.isConnected ? "Disconnect" : "Cancel"
			let c = m.addItem(withTitle: title, action: #selector(menuPrimary), keyEquivalent: "")
			c.target = self
			c.isEnabled = !(model.isIdle && app.profile.isEmpty)
		}
		if model.isIdle && model.profiles.count > 1 {
			let sub = NSMenu()
			for p in model.profiles {
				let i = sub.addItem(withTitle: p, action: #selector(connectProfile(_:)), keyEquivalent: "")
				i.target = self
				i.representedObject = p
			}
			m.addItem(withTitle: "Connect To", action: nil, keyEquivalent: "").submenu = sub
		}
		m.addItem(.separator())
		m.addItem(withTitle: "Open uvpn", action: #selector(showMain), keyEquivalent: "").target = self
		m.addItem(withTitle: "Show Log", action: #selector(showLogItem), keyEquivalent: "").target = self
		m.addItem(withTitle: "Show Map", action: #selector(showMapItem), keyEquivalent: "").target = self
		if app.mock != nil {
			m.addItem(.separator())
			let svc = m.addItem(withTitle: "Mock Service Running", action: #selector(toggleMock), keyEquivalent: "")
			svc.target = self
			svc.state = app.mockRunning ? .on : .off
		}
		m.addItem(.separator())
		m.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
		m.addItem(withTitle: "Quit uvpn", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
	}

	@objc private func connectProfile(_ sender: NSMenuItem) {
		if let p = sender.representedObject as? String { app.connect(p) }
	}

	@objc private func openSettings() {
		NSApp.activate()
		NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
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

/// Settings (Cmd-,)
struct SettingsView: View {
	let delegate: AppDelegate
	@State private var atLogin = SMAppService.mainApp.status == .enabled
	@AppStorage(AppDelegate.menuBarKey) private var menuBar = true
	@State private var error = ""

	var body: some View {
		Form {
			Toggle("Open uvpn at login", isOn: $atLogin)
				.onChange(of: atLogin) { _, on in
					do {
						if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
						error = ""
					} catch {
						self.error = error.localizedDescription
						atLogin = SMAppService.mainApp.status == .enabled
					}
				}
			Toggle("Show uvpn in the menu bar", isOn: $menuBar)
				.onChange(of: menuBar) { _, on in delegate.setMenuBarItem(on) }
			if !error.isEmpty {
				Text(error).font(.caption).foregroundStyle(.red)
			}
		}
		.formStyle(.grouped)
		.frame(width: 380)
		.fixedSize()
	}
}
