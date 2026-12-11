// SPDX-License-Identifier: MPL-2.0
// The peers, a row each, sorted by state then name (never by traffic: rows
// would jump).  Up to three all show their details; more, one at a time,
// opened with a click.  The order changes at most every 1.5 s, so peers
// coming up one after another move in groups, never more than 1.5 s late.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import AppKit
import SwiftUI
import UVPNCore

struct PeerList: View {
	var model: Model
	static let row: CGFloat = 30
	static let few = 3
	@State private var open = "" // the one open, among many
	@State private var closed: Set<String> = [] // the ones closed, among few
	@State private var order: [String] = [] // as shown: the sorted order, a moment late
	@State private var reordered = Date.distantPast

	func expanded(_ p: Peer) -> Bool {
		model.peers.count <= PeerList.few ? !closed.contains(p.name) : p.name == open
	}

	func toggle(_ p: Peer) {
		withAnimation(.easeOut(duration: 0.18)) {
			if model.peers.count <= PeerList.few {
				if closed.contains(p.name) { closed.remove(p.name) } else { closed.insert(p.name) }
			} else {
				open = open == p.name ? "" : p.name
			}
		}
	}

	var body: some View {
		let sorted = Format.sorted(model.peers).map(\.name)
		let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
		let peers = model.peers.sorted { a, b in
			let ra = rank[a.name] ?? Int.max, rb = rank[b.name] ?? Int.max
			if ra != rb { return ra < rb }
			return sorted.firstIndex(of: a.name)! < sorted.firstIndex(of: b.name)!
		}
		VStack(spacing: 0) {
			ForEach(Array(peers.enumerated()), id: \.element.name) { i, p in
				if i > 0 {
					Rectangle().fill(.white.opacity(0.06)).frame(height: 1).padding(.horizontal, 12)
				}
				PeerRow(peer: p, active: model.active, open: expanded(p)) { toggle(p) }
			}
		}
		.clipShape(RoundedRectangle(cornerRadius: 8))
		.card()
		.task(id: sorted) {
			// peers come or go: at once; only the order changed: once it settles
			if Set(order) != Set(sorted) {
				order = sorted
				return
			}
			guard order != sorted else { return }
			let wait = reordered.addingTimeInterval(1.5).timeIntervalSinceNow
			if wait > 0 {
				try? await Task.sleep(for: .seconds(wait))
				guard !Task.isCancelled else { return }
			}
			reordered = Date()
			withAnimation(.smooth(duration: 0.35)) { order = sorted }
		}
	}
}

/// A rate that rolls to its new value; a dash until it is known
struct RateText: View {
	var arrow: String
	var value: Double
	var known: Bool

	var body: some View {
		Text(known ? arrow + " " + Format.rate(value) : arrow + " –")
			.contentTransition(.numericText(value: value))
			.animation(.smooth(duration: 0.4), value: value)
			.animation(.smooth(duration: 0.25), value: known)
	}
}

struct PeerRow: View {
	var peer: Peer
	var active: String
	var open: Bool
	var toggle: () -> Void
	@State private var hover = false
	@FocusState private var focused: Bool

	var dot: Color { peer.isUp ? Theme.accent : peer.state == "connecting" ? Theme.warn : Theme.idle }

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			HStack(spacing: 0) {
				Circle().fill(dot).frame(width: 7, height: 7)
					.shadow(color: peer.isUp ? dot.opacity(0.7) : .clear, radius: 3)
					.padding(.leading, 12.5)
					.padding(.trailing, 8.5)
				Text(Format.name(peer, active: active))
					.font(Theme.body)
					.foregroundStyle(peer.isUp ? Theme.text : Theme.textDim)
					.lineLimit(1)
					.truncationMode(.middle)
					.frame(width: 104, alignment: .leading)
				Text(Format.tag(peer))
					.font(Theme.label)
					.tracking(0.5)
					.foregroundStyle(peer.redirect ? Theme.accent : Theme.textDim.opacity(0.6))
					.lineLimit(1)
					.padding(.leading, 4)
				Spacer(minLength: 4)
				if peer.isUp && !peer.rated {
					// up, its rate not known yet: no arrows without numbers
					Text("measuring…")
						.foregroundStyle(Theme.textDim.opacity(0.7))
						.frame(width: 148, alignment: .trailing)
						.padding(.trailing, 14)
						.transition(.opacity)
				} else if peer.isUp {
					RateText(arrow: "↓", value: peer.rate.rx, known: true)
						.foregroundStyle(Theme.download)
						.frame(width: 74, alignment: .trailing)
						.transition(.opacity)
					RateText(arrow: "↑", value: peer.rate.tx, known: true)
						.foregroundStyle(Theme.upload)
						.frame(width: 74, alignment: .trailing)
						.padding(.trailing, 14)
						.transition(.opacity)
				} else {
					Text(Format.state(peer))
						.foregroundStyle(peer.state == "connecting" ? Theme.warn : Theme.textDim.opacity(0.9))
						.padding(.trailing, 16)
				}
			}
			.font(Theme.body)
			.monospacedDigit()
			.frame(height: PeerList.row)
			if open {
				Details(peer: peer)
					.padding(.leading, 28)
					.padding(.trailing, 12)
					.padding(.top, -4)
					.padding(.bottom, 7)
					.transition(.opacity)
			}
		}
		.animation(.smooth(duration: 0.3), value: peer.state)
		.animation(.smooth(duration: 0.3), value: peer.rated)
		.background(.white.opacity(open ? 0.035 : hover ? 0.025 : 0))
		.overlay(alignment: .leading) {
			if peer.redirect {
				Rectangle().fill(dot).frame(width: 2.5, height: PeerList.row - 16).padding(.top, 8)
					.frame(maxHeight: .infinity, alignment: .top)
			}
		}
		.overlay {
			if focused { RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 2) }
		}
		.contentShape(Rectangle())
		.onTapGesture(perform: toggle)
		.onHover { hover = $0 }
		.focusable()
		.focused($focused)
		.onKeyPress(.space) { toggle(); return .handled }
		.onKeyPress(.return) { toggle(); return .handled }
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Format.said(peer, active: active, open: open))
		.accessibilityAddTraits(.isButton)
		.accessibilityAction { toggle() }
	}
}

/// Where, its addresses, its DNS (on at most two lines; all of it in the
/// tooltip when cut)
struct Details: View {
	var peer: Peer
	static let width = Theme.width - 2 * Theme.margin - 40

	var body: some View {
		let dns = Format.dns(peer) { Details.fits($0) }
		let cut = dns.contains(" more") || dns.contains(" +")
		VStack(alignment: .leading, spacing: 1) {
			Text(Format.details(peer, dns: ""))
			if !dns.isEmpty {
				Text(dns)
					.lineLimit(2)
					.help(cut ? Format.dnsFull(peer) : "")
			}
		}
		.font(Theme.mono)
		.foregroundStyle(Theme.textDim)
		.textSelection(.enabled)
		.fixedSize(horizontal: false, vertical: true)
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	/// Whether @line takes at most two lines
	static func fits(_ line: String) -> Bool {
		let s = NSAttributedString(string: line, attributes: [.font: Theme.monoNS])
		let r = s.boundingRect(with: NSSize(width: width, height: 1e4), options: [.usesLineFragmentOrigin])
		let lineHeight = Theme.monoNS.ascender - Theme.monoNS.descender + Theme.monoNS.leading
		return r.height <= lineHeight * 2 + 1
	}
}
