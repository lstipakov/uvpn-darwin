// SPDX-License-Identifier: MPL-2.0
// The log's window: the text, read-only, dark as uvpn's window.  It keeps
// the reader's place and selection; it follows new lines only when the
// reader is at the end.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import AppKit

final class LogWindowController: NSWindowController, NSWindowDelegate {
	private let store: LogStore
	private let text: NSTextView
	private let scroll: NSScrollView
	private static let attrs: [NSAttributedString.Key: Any] = [
		.font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
		.foregroundColor: NSColor(hex: 0xd6d9df),
	]

	init(store: LogStore) {
		self.store = store
		let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 520),
				 styleMask: [.titled, .closable, .miniaturizable, .resizable],
				 backing: .buffered, defer: false)
		w.title = "uvpn log"
		w.appearance = NSAppearance(named: .darkAqua)
		w.isReleasedWhenClosed = false
		w.setFrameAutosaveName("uvpn.log")
		scroll = NSTextView.scrollableTextView()
		text = scroll.documentView as! NSTextView
		text.isEditable = false
		text.isSelectable = true
		text.isRichText = false
		text.drawsBackground = true
		text.backgroundColor = NSColor(hex: 0x1c1c1c)
		text.textContainerInset = NSSize(width: 10, height: 10)
		text.typingAttributes = LogWindowController.attrs
		text.setAccessibilityLabel("uvpn log")
		scroll.drawsBackground = true
		scroll.backgroundColor = NSColor(hex: 0x1c1c1c)
		w.contentView = scroll
		super.init(window: w)
		w.delegate = self
		w.center()
		text.textStorage?.setAttributedString(NSAttributedString(string: store.text, attributes: LogWindowController.attrs))
		store.onAppend = { [weak self] s in self?.append(s) }
		store.onClear = { [weak self] in self?.text.textStorage?.setAttributedString(NSAttributedString()) }
	}

	required init?(coder: NSCoder) { fatalError() }

	func show() {
		NSApp.activate()
		showWindow(nil)
		window?.makeKeyAndOrderFront(nil)
		text.scrollToEndOfDocument(nil)
	}

	private func append(_ s: String) {
		guard let storage = text.textStorage else { return }
		// at the end: follow; elsewhere: stay where the reader is
		let clip = scroll.contentView
		let atEnd = clip.bounds.maxY >= (scroll.documentView?.frame.height ?? 0) - 4
		let selection = text.selectedRanges
		storage.append(NSAttributedString(string: s, attributes: LogWindowController.attrs))
		text.selectedRanges = selection
		if atEnd { text.scrollToEndOfDocument(nil) }
	}
}
