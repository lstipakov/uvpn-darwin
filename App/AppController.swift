// SPDX-License-Identifier: MPL-2.0
// The app's state: the model, polled from the service about once a second
// off the main thread; what the user does with it; sign-in; the log.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import AppKit
import Observation
import UVPNCore

@Observable
final class AppController {
	private(set) var model = Model()
	/// The profile Connect connects: the one chosen, the one last
	/// connected, or the first
	var chosen = ""
	/// A question from a server, while it waits for the answer
	private(set) var challenge: Challenge?
	/// Something that went wrong, said once
	var alert: String?
	/// The window can be seen: animations run only then
	var windowVisible = false

	struct Challenge: Equatable {
		var seq: String, who: String, text: String, echo: Bool
	}

	@ObservationIgnored let mock: MockService?
	@ObservationIgnored private let client: ServiceClient
	@ObservationIgnored private let logClient: ServiceClient
	@ObservationIgnored private var authSeen = ""
	@ObservationIgnored private var polling: Task<Void, Never>?
	@ObservationIgnored private var logging: Task<Void, Never>?
	@ObservationIgnored let log = LogStore()
	/// Called after every status: the map follows the model
	@ObservationIgnored var onChange: [() -> Void] = []

	init() {
		// only the mock today; the Network Extension's backend comes later
		let mock = MockService()
		self.mock = mock
		client = ServiceClient(mock)
		logClient = ServiceClient(mock)
	}

	func start() {
		polling = Task { [weak self] in
			while !Task.isCancelled {
				await self?.poll()
				try? await Task.sleep(for: .seconds(1))
			}
		}
		logging = Task { [weak self] in
			await self?.followLog()
		}
	}

	static func nowMs() -> UInt64 { DispatchTime.now().uptimeNanoseconds / 1_000_000 }

	func poll() async {
		let st = await client.call(Msg.request("status"), deadline: ServiceClient.statusDeadline)
		model.update(st, nowMs: AppController.nowMs())
		checkAuth()
		for f in onChange { f() }
	}

	// MARK: what the user does

	var profile: String {
		let m = model
		if !m.active.isEmpty && m.state != "disconnected" { return m.active }
		if !chosen.isEmpty && m.profiles.contains(chosen) { return chosen }
		if !m.active.isEmpty && m.profiles.contains(m.active) { return m.active }
		return m.profiles.first ?? ""
	}

	func primary() {
		let m = model
		guard m.serviceUp else { return }
		if m.isIdle {
			if m.profiles.isEmpty { addProfile() } else { connect(profile) }
		} else if m.state != "disconnecting" {
			disconnect()
		}
	}

	func connect(_ name: String) {
		chosen = name
		request(Msg.request("connect", ["name": name]))
	}

	func disconnect() { request(Msg.request("disconnect")) }

	func remove(_ name: String) {
		let a = NSAlert()
		a.messageText = "Remove the profile \(name)?"
		a.informativeText = "Its settings and keys are deleted from this Mac."
		a.addButton(withTitle: "Remove")
		a.addButton(withTitle: "Cancel")
		a.buttons[0].hasDestructiveAction = true
		guard a.runModal() == .alertFirstButtonReturn else { return }
		request(Msg.request("remove", ["name": name]))
	}

	func addProfile() {
		let panel = NSOpenPanel()
		panel.title = "Add a profile"
		panel.message = "Choose an OpenVPN-compatible profile (.ovpn or .conf)"
		panel.allowedContentTypes = [.init(filenameExtension: "ovpn"), .init(filenameExtension: "conf")].compactMap { $0 }
		panel.allowsMultipleSelection = false
		NSApp.activate()
		guard panel.runModal() == .OK, let url = panel.url else { return }
		guard let data = try? Data(contentsOf: url), data.count < Msg.maxSize - 1024 else {
			alert = "\(url.lastPathComponent) could not be read, or is too big for a profile."
			return
		}
		var m = Msg.request("add", ["name": url.deletingPathExtension().lastPathComponent])
		m.body = Array(data)
		request(m)
	}

	private func request(_ m: Msg) {
		Task {
			let r = await client.call(m)
			if !r.ok { alert = clean(r.raw("error") ?? [], max: Limit.error, lines: true) }
			await poll()
		}
	}

	// MARK: signing in

	/// A server asking the user to sign in: once per request (seq)
	private func checkAuth() {
		let m = model
		if let c = challenge, c.seq != m.authSeq { challenge = nil }
		guard !m.authSeq.isEmpty, m.authSeq != authSeen else { return }
		authSeen = m.authSeq
		let who = m.authPeer.isEmpty || m.authPeer == "profile" ? m.authName : "\(m.authName) (\(m.authPeer))"
		if !m.authURL.isEmpty {
			openSignIn(m.authURL, who: who)
		} else if !m.authChallenge.isEmpty {
			challenge = Challenge(seq: m.authSeq, who: who, text: m.authChallenge, echo: m.authEcho)
			NSApp.sendAction(#selector(AppDelegate.showMain), to: nil, from: nil)
		}
	}

	/// A page to sign in on: it comes from the server, so only https
	func openSignIn(_ url: String, who: String) {
		guard url.lowercased().hasPrefix("https://"), let u = URL(string: url) else {
			alert = "\(who) asked to open a page that is not https, which uvpn does not open:\n\(url)"
			return
		}
		NSWorkspace.shared.open(u)
	}

	/// The answer to a challenge.  The text is copied into bytes that are
	/// zeroed once sent (Swift's own String copies cannot be).
	func answer(_ text: inout String) {
		guard let c = challenge else { return }
		var bytes = Array(text.utf8.prefix(Limit.crResponseBytes))
		text = ""
		challenge = nil
		var m = Msg()
		m.fields.append(("cmd", Array("cr-response".utf8)))
		m.fields.append(("text", bytes))
		for i in bytes.indices { bytes[i] = 0 }
		_ = c
		Task {
			var msg = m
			let r = await client.call(msg)
			for i in msg.fields.indices { msg.fields[i].value.withUnsafeMutableBufferPointer { $0.update(repeating: 0) } }
			if !r.ok { alert = clean(r.raw("error") ?? [], max: Limit.error, lines: true) }
			await poll()
		}
	}

	func cancelChallenge() {
		challenge = nil
		disconnect()
	}

	// MARK: the log

	/// Asks for new lines, which the service holds until there is one
	private func followLog() async {
		var next = 0, epoch = ""
		while !Task.isCancelled {
			let r = await logClient.call(Msg.request("log", ["since": "\(next)", "wait": "5000"]))
			guard r.ok else {
				try? await Task.sleep(for: .seconds(2))
				continue
			}
			let e = r.get("epoch")
			if e != epoch && !epoch.isEmpty {
				// a new connection: the log starts over
				log.clear()
				epoch = e
				next = 0
				continue
			}
			epoch = e
			if let n = Int(r.get("next")) { next = n }
			if !r.body.isEmpty { log.append(clean(r.body, max: 1 << 20, lines: true)) }
		}
	}

	// MARK: the mock

	var mockRunning = true
	func setMockRunning(_ on: Bool) {
		mockRunning = on
		Task {
			await mock?.setRunning(on)
			await poll()
		}
	}
}

/// The log's text, for its window; at most about a megabyte
final class LogStore {
	private(set) var text = ""
	var onAppend: ((String) -> Void)?
	var onClear: (() -> Void)?
	static let maxChars = 1 << 20

	func append(_ s: String) {
		text += s
		if text.count > LogStore.maxChars {
			text = String(text.suffix(LogStore.maxChars / 2))
			onClear?()
			onAppend?(text)
			return
		}
		onAppend?(s)
	}

	func clear() {
		text = ""
		onClear?()
	}
}
