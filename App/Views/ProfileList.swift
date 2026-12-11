// SPDX-License-Identifier: MPL-2.0
// The profiles, while disconnected: a row each, with the logo lit for the
// one Connect connects; a click picks, a double-click connects, × removes;
// then a row to add one.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import SwiftUI
import UVPNCore

struct ProfileList: View {
	let app: AppController
	static let row: CGFloat = 36

	var body: some View {
		let cur = app.profile
		VStack(spacing: 0) {
			ForEach(Array(app.model.profiles.enumerated()), id: \.element) { i, name in
				if i > 0 { divider }
				ProfileRow(name: name, selected: name == cur,
					   pick: { app.chosen = name },
					   connect: { app.connect(name) },
					   remove: { app.remove(name) })
			}
			divider
			AddRow { app.addProfile() }
		}
		.clipShape(RoundedRectangle(cornerRadius: 8))
		.card()
	}

	var divider: some View {
		Rectangle().fill(.white.opacity(0.06)).frame(height: 1).padding(.horizontal, 12)
	}
}

struct ProfileRow: View {
	var name: String
	var selected: Bool
	var pick: () -> Void
	var connect: () -> Void
	var remove: () -> Void
	@State private var hover = false
	@State private var hoverX = false
	@FocusState private var focused: Bool

	var body: some View {
		HStack(spacing: 0) {
			ZStack {
				Diamond().stroke(selected ? Theme.accent : Theme.textDim.opacity(0.5), lineWidth: 1.5)
					.frame(width: 15, height: 15)
				if selected {
					Diamond().fill(Theme.download).frame(width: 6.4, height: 6.4)
				}
			}
			.frame(width: 38)
			Text(name)
				.font(Theme.body)
				.foregroundStyle(selected ? Theme.text : Theme.textDim)
				.lineLimit(1)
				.truncationMode(.middle)
			Spacer()
			if hover || focused {
				Button(action: remove) {
					Image(systemName: "xmark")
						.font(.system(size: 10, weight: .semibold))
						.foregroundStyle(Theme.textDim)
						.frame(width: 28, height: 28)
						.background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(hoverX ? 0.08 : 0)))
				}
				.buttonStyle(.plain)
				.onHover { hoverX = $0 }
				.help("Remove \(name)")
				.accessibilityLabel("Remove \(name)")
				.padding(.trailing, 10)
			}
		}
		.frame(height: ProfileList.row)
		.background(.white.opacity(hover || selected ? 0.04 : 0))
		.overlay { if focused { RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 2) } }
		.contentShape(Rectangle())
		.onTapGesture(count: 2, perform: connect)
		.onTapGesture(perform: pick)
		.onHover { hover = $0 }
		.focusable()
		.focused($focused)
		.onKeyPress(.space) { pick(); return .handled }
		.onKeyPress(.return) { connect(); return .handled }
		.onKeyPress(.delete) { remove(); return .handled }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(name + (selected ? ", selected" : ""))
		.accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
		.accessibilityAction { pick() }
		.accessibilityAction(named: "Connect", connect)
		.accessibilityAction(named: "Remove", remove)
	}
}

struct AddRow: View {
	var action: () -> Void
	@State private var hover = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 0) {
				Image(systemName: "plus")
					.font(.system(size: 11, weight: .semibold))
					.foregroundStyle(Theme.accent)
					.frame(width: 38)
				Text("Add a profile…").font(Theme.body).foregroundStyle(Theme.accent)
				Spacer()
			}
			.frame(height: ProfileList.row)
			.background(.white.opacity(hover ? 0.04 : 0))
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.onHover { hover = $0 }
		.accessibilityLabel("Add a profile")
	}
}

/// A server's question, over the window, until answered or withdrawn
struct SignInView: View {
	let app: AppController
	let challenge: AppController.Challenge
	@State private var answer = ""
	@FocusState private var focused: Bool

	var body: some View {
		ZStack {
			Rectangle().fill(.black.opacity(0.55)).ignoresSafeArea()
			VStack(alignment: .leading, spacing: 12) {
				HStack(spacing: 8) {
					Diamond().stroke(Theme.warn, lineWidth: 1.5).frame(width: 14, height: 14)
					Text("Sign in to \(challenge.who)").font(Theme.heading).foregroundStyle(Theme.text)
				}
				Text(challenge.text)
					.font(Theme.body)
					.foregroundStyle(Theme.textDim)
					.fixedSize(horizontal: false, vertical: true)
					.textSelection(.enabled)
				Group {
					if challenge.echo {
						TextField("", text: $answer)
					} else {
						SecureField("", text: $answer)
					}
				}
				.textFieldStyle(.plain)
				.font(.system(size: 15, design: .monospaced))
				.padding(.horizontal, 10)
				.frame(height: 34)
				.background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.07)))
				.overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.warn.opacity(focused ? 0.8 : 0.25)))
				.focused($focused)
				.onSubmit(send)
				.onChange(of: answer) { _, s in
					if s.utf8.count > Limit.crResponseBytes { answer = String(decoding: s.utf8.prefix(Limit.crResponseBytes), as: UTF8.self) }
				}
				.accessibilityLabel(challenge.text)
				HStack {
					Spacer()
					Button("Cancel") { app.cancelChallenge() }
						.keyboardShortcut(.cancelAction)
					Button("Sign In", action: send)
						.keyboardShortcut(.defaultAction)
						.disabled(answer.isEmpty)
				}
			}
			.padding(20)
			.frame(width: Theme.width - 2 * Theme.margin)
			.background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0x15181f).opacity(0.97)))
			.overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.1)))
			.shadow(color: .black.opacity(0.5), radius: 30)
		}
		.onAppear { focused = true }
		.accessibilityAddTraits(.isModal)
	}

	func send() {
		guard !answer.isEmpty else { return }
		app.answer(&answer)
	}
}
