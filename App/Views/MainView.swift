// SPDX-License-Identifier: MPL-2.0
// The window's contents, top to bottom: the orb, the profile, its state,
// the one thing to do; while connected the traffic and the peers, while
// disconnected the profiles; the map and the log at the bottom.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import AppKit
import SwiftUI
import UVPNCore

struct MainView: View {
	let app: AppController
	let fit: WindowFit
	let actions: MainActions
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var topHeight: CGFloat = 0
	@State private var listHeight: CGFloat = 0
	@State private var safeTop: CGFloat = 0
	@State private var announced = ""

	var m: Model { app.model }

	var body: some View {
		VStack(spacing: 0) {
			VStack(spacing: 0) {
				header
				if m.isConnected {
					TrafficTiles(model: m)
						.transition(.opacity)
						.padding(.top, 20)
					GraphView(model: m, animate: animating)
						.frame(height: 112)
						.padding(.top, 10)
						.transition(.opacity)
				}
				if !m.peers.isEmpty {
					PeersHeader(model: m)
						.padding(.top, m.isConnected ? 18 : 20)
				} else if m.isIdle && m.serviceUp && !m.profiles.isEmpty {
					SectionLabel(text: "PROFILES")
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(.leading, 2)
						.padding(.top, 20)
				}
			}
			.padding(.horizontal, Theme.margin)
			.animation(.smooth(duration: 0.3), value: m.isConnected)
			.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topHeight = $0 }

			ScrollView(.vertical) {
				Group {
					if !m.peers.isEmpty {
						PeerList(model: m)
					} else if m.isIdle && m.serviceUp && !m.profiles.isEmpty {
						ProfileList(app: app)
					}
				}
				.padding(.horizontal, Theme.margin)
				.padding(.top, 6)
				.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
			}
			.scrollIndicators(.automatic)
			.frame(maxHeight: .infinity)

			footer
		}
		.frame(width: Theme.width)
		// the title bar's: it reads 0 for a moment while the window resizes
		.onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { safeTop = max(safeTop, $0) }
		.background(LinearGradient(colors: [Color(hex: 0x0c1017, opacity: 0.80), Color(hex: 0x07090d, opacity: 0.90)], startPoint: .top, endPoint: .bottom))
		.overlay { if let c = app.challenge { SignInView(app: app, challenge: c) } }
		.alert("uvpn", isPresented: Binding(get: { app.alert != nil }, set: { if !$0 { app.alert = nil } })) {
			Button("OK") { app.alert = nil }
		} message: {
			Text(app.alert ?? "")
		}
		// each on its own: one may grow as much as another shrinks
		.onChange(of: topHeight) { report() }
		.onChange(of: listHeight) { report() }
		.onChange(of: safeTop) { report() }
		.onChange(of: m.peers.count) { report() }
		.onAppear { report() }
		.onChange(of: stateLine) { _, new in announce(new) }
		.preferredColorScheme(.dark)
	}

	private func report() {
		fit.peers = m.peers.count
		// the title bar, the top, the list, the gap under it and the footer
		fit.want = safeTop + topHeight + listHeight + 6 + 12 + 38
		#if DEBUG
		NSLog("uvpn report: safe %.0f top %.0f list %.0f peers %d", safeTop, topHeight, listHeight, m.peers.count)
		#endif
	}

	private func announce(_ s: String) {
		guard s != announced else { return }
		announced = s
		AccessibilityNotification.Announcement(s).post()
	}

	// MARK: the header

	var title: String {
		if !m.serviceUp { return "uvpn" }
		if m.profiles.isEmpty && m.isIdle { return "No profiles" }
		return app.profile
	}

	var stateLine: String {
		if !m.serviceUp { return m.error.isEmpty ? "The uvpn service is not running" : m.error }
		if m.isIdle { return m.profiles.isEmpty ? "Add a profile to connect" : "Not connected" }
		if m.isConnected { return m.uptime < 0 ? "Connected" : "Connected  ·  " + Format.duration(m.uptime) }
		if !m.authSeq.isEmpty { return "Sign-in needed" }
		return m.state == "disconnecting" ? "Disconnecting…" : "Connecting…"
	}

	var animating: Bool { app.windowVisible && !reduceMotion && !m.isIdle }

	var header: some View {
		VStack(spacing: 0) {
			OrbView(state: OrbState(m), animate: animating)
				.frame(width: 140, height: 92)
				.padding(.top, Theme.margin - 2)
				.accessibilityHidden(true)
			Text(title)
				.font(Theme.title)
				.foregroundStyle(Theme.text)
				.lineLimit(1)
				.truncationMode(.middle)
				.frame(height: 30)
				.padding(.top, 4)
				.accessibilityAddTraits(.isHeader)
			BusyText(text: stateLine, busy: m.isBusy && m.authSeq.isEmpty, animate: animating)
				.font(Theme.body)
				.foregroundStyle(!m.authSeq.isEmpty ? Theme.warn : Theme.textDim)
				.multilineTextAlignment(.center)
				.frame(minHeight: 20)
				.padding(.top, 2)
				.accessibilityLabel(stateLine)
			if !m.authURL.isEmpty {
				Button("Open the sign-in page again") { app.openSignIn(m.authURL, who: m.authName) }
					.buttonStyle(.link)
					.font(Theme.body)
					.foregroundStyle(Theme.warn)
					.padding(.top, 4)
			}
			PrimaryButton(app: app, animate: animating)
				.padding(.top, 14)
		}
	}

	var footer: some View {
		ZStack {
			HStack {
				QuietButton(title: "Show map", action: actions.showMap)
					.padding(.leading, Theme.margin - 10)
				Spacer()
				Text(version)
					.font(Theme.label)
					.foregroundStyle(Theme.textDim.opacity(0.45))
					.padding(.trailing, Theme.margin)
					.accessibilityLabel("Version " + version)
			}
			QuietButton(title: "Show log", action: actions.showLog)
		}
		.frame(height: 38)
		.padding(.top, 12)
	}

	var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
}

/// "Connecting…" with dots that come and go, its place kept as they do
struct BusyText: View {
	var text: String
	var busy: Bool
	var animate: Bool

	var body: some View {
		if busy && text.hasSuffix("…") {
			let base = String(text.dropLast())
			TimelineView(.periodic(from: .now, by: 0.4)) { ctx in
				let n = animate ? Int(ctx.date.timeIntervalSinceReferenceDate / 0.4) % 3 + 1 : 3
				ZStack(alignment: .leading) {
					Text(base + "...").hidden()
					Text(base + String(repeating: ".", count: n))
				}
			}
		} else {
			Text(text)
		}
	}
}

/// Connect, Cancel, Disconnect: the one thing to do
struct PrimaryButton: View {
	let app: AppController
	var animate: Bool
	@State private var hover = false

	var body: some View {
		let m = app.model
		let (label, enabled, accent): (String, Bool, Bool) = {
			if !m.serviceUp { return ("Connect", false, false) }
			if m.isIdle && m.profiles.isEmpty { return ("Add a profile…", true, true) }
			if m.isIdle { return ("Connect", true, true) }
			if m.state == "disconnecting" { return ("Disconnecting…", false, false) }
			if m.isConnected { return ("Disconnect", true, false) }
			return ("Cancel", true, false)
		}()
		Button { app.primary() } label: {
			ZStack {
				Capsule().fill(accent ? Theme.accent.opacity(hover && enabled ? 1 : 0.88)
						: .white.opacity(hover && enabled ? 0.11 : 0.06))
				if !accent { Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1) }
				BusyText(text: label, busy: !enabled && m.serviceUp, animate: animate)
					.font(Theme.heading)
					.foregroundStyle(accent ? Theme.onAccent : Theme.text.opacity(enabled ? 1 : 0.45))
			}
			.frame(width: 210, height: 38)
			.contentShape(Capsule())
			.shadow(color: accent ? Theme.accent.opacity(hover ? 0.35 : 0.18) : .clear, radius: 14)
		}
		.buttonStyle(.plain)
		.disabled(!enabled)
		.onHover { hover = $0 }
		.keyboardShortcut(.defaultAction)
		.accessibilityLabel(label)
		.animation(.easeOut(duration: 0.15), value: hover)
	}
}

/// Download and upload: the rate now, and this session's total
struct TrafficTiles: View {
	var model: Model

	var body: some View {
		HStack(spacing: 12) {
			tile("DOWNLOAD", Theme.download, model.rate.rx, model.rx)
			tile("UPLOAD", Theme.upload, model.rate.tx, model.tx)
		}
	}

	func tile(_ label: String, _ c: Color, _ rate: Double, _ total: UInt64) -> some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(label).font(Theme.label).tracking(0.6).foregroundStyle(c.opacity(0.9))
			HStack(alignment: .firstTextBaseline) {
				Text(model.rated ? Format.rate(rate) : "–")
					.font(Theme.heading)
					.monospacedDigit()
					.foregroundStyle(Theme.text)
					.contentTransition(.numericText(value: rate))
					.animation(.smooth(duration: 0.4), value: rate)
				Spacer()
				Text(Format.bytes(total))
					.font(Theme.body)
					.monospacedDigit()
					.foregroundStyle(Theme.textDim)
			}
		}
		.padding(.horizontal, 14)
		.frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
		.card()
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("\(label == "DOWNLOAD" ? "Download" : "Upload") \(Format.rate(rate)), \(Format.bytes(total)) this session")
	}
}

/// "PEERS 3 / 4 UP", and whether DNS outside the tunnel is blocked
struct PeersHeader: View {
	var model: Model

	var body: some View {
		HStack {
			SectionLabel(text: "PEERS  \(model.peersUp) / \(model.peers.count) UP")
			Spacer()
			if model.dnsBlock && model.isConnected {
				HStack(spacing: 6) {
					Diamond().fill(Theme.accent).frame(width: 8, height: 8)
					Text("DNS outside tunnel blocked").font(Theme.label).tracking(0.3).foregroundStyle(Theme.accent.opacity(0.9))
				}
			}
		}
		.padding(.horizontal, 2)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Peers: \(model.peersUp) of \(model.peers.count) up"
			+ (model.dnsBlock && model.isConnected ? ", DNS outside the tunnel blocked" : ""))
	}
}
