// SPDX-License-Identifier: MPL-2.0
// uvpn's window: translucent and dark, a fixed width, the height of what
// it shows unless the user sets one; closing it hides it, uvpn runs on.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import AppKit
import SwiftUI

final class HidingWindow: NSWindow {
	override var canBecomeKey: Bool { true }
}

/// What the window wants: the height that shows everything
@Observable
final class WindowFit {
	var want: CGFloat = 0
	var peers = -1
}

struct MainActions {
	var showLog: () -> Void
	var showMap: () -> Void
}

final class MainWindowController: NSWindowController, NSWindowDelegate {
	let app: AppController
	let fit = WindowFit()
	private var userSized = false, fittedPeers = -1
	private var pending: DispatchWorkItem?
	private var resizing = false // our own resize, not the user's

	init(app: AppController, actions: MainActions) {
		self.app = app
		let w = HidingWindow(contentRect: NSRect(x: 0, y: 0, width: Theme.width, height: 640),
				     styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
				     backing: .buffered, defer: false)
		w.title = "uvpn"
		w.titleVisibility = .hidden
		w.titlebarAppearsTransparent = true
		w.isMovableByWindowBackground = true
		w.appearance = NSAppearance(named: .darkAqua)
		w.standardWindowButton(.zoomButton)?.isEnabled = false
		w.collectionBehavior = [.moveToActiveSpace, .fullScreenNone]
		w.contentMinSize = NSSize(width: Theme.width, height: Theme.minHeight)
		w.contentMaxSize = NSSize(width: Theme.width, height: .greatestFiniteMagnitude)
		w.isReleasedWhenClosed = false
		w.setFrameAutosaveName("uvpn.main")

		// the backdrop: the desktop behind, blurred and darkened
		let fx = NSVisualEffectView()
		fx.material = .hudWindow
		fx.blendingMode = .behindWindow
		fx.state = .active
		let host = NSHostingView(rootView: MainView(app: app, fit: fit, actions: actions))
		host.translatesAutoresizingMaskIntoConstraints = false
		fx.addSubview(host)
		NSLayoutConstraint.activate([
			host.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
			host.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
			host.topAnchor.constraint(equalTo: fx.topAnchor),
			host.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
		])
		host.sizingOptions = []
		w.contentView = fx
		super.init(window: w)
		w.delegate = self
		w.center()
		observeFit()
	}

	required init?(coder: NSCoder) { fatalError() }

	func show() {
		NSApp.activate()
		showWindow(nil)
		window?.makeKeyAndOrderFront(nil)
		apply()
	}

	func windowShouldClose(_ sender: NSWindow) -> Bool {
		sender.orderOut(nil)
		return false
	}

	func windowWillStartLiveResize(_ note: Notification) {
		if !resizing { userSized = true }
	}

	func windowDidChangeOcclusionState(_ note: Notification) {
		app.windowVisible = window?.occlusionState.contains(.visible) ?? false
	}

	private func observeFit() {
		withObservationTracking {
			_ = fit.want
			_ = fit.peers
		} onChange: { [weak self] in
			Task { @MainActor in
				// watch again first: resizing makes SwiftUI measure again,
				// and what it then says must not be missed
				self?.observeFit()
				self?.applySoon()
			}
		}
	}

	/// A moment later: what changes together (a peer up, the tiles, the
	/// list) makes one resize, not several
	private func applySoon() {
		pending?.cancel()
		let w = DispatchWorkItem { [weak self] in self?.apply(animate: true) }
		pending = w
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: w)
	}

	/// The height to what it shows: when that changes, unless the user chose
	/// a height (until the peers change); within the screen
	private func apply(animate: Bool = false) {
		guard let w = window, w.isVisible, !resizing, !w.inLiveResize else { return }
		if fit.peers != fittedPeers {
			fittedPeers = fit.peers
			userSized = false
		}
		guard !userSized, fit.want > 0 else { return }
		#if DEBUG
		NSLog("uvpn fit: want %.0f, peers %d", fit.want, fit.peers)
		#endif
		let screen = w.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
		let content = max(fit.want, Theme.minHeight)
		var frame = w.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Theme.width, height: content))
		frame.size.height = min(frame.height, screen.height)
		let old = w.frame
		guard abs(old.height - frame.height) > 1 else { return }
		// the top stays where it is, unless that runs off the bottom
		var y = old.maxY - frame.height
		if y < screen.minY { y = screen.minY }
		frame.origin = CGPoint(x: old.minX, y: y)
		resizing = true
		w.setFrame(frame, display: true, animate: animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
		resizing = false
	}
}
