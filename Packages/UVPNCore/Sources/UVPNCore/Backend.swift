// SPDX-License-Identifier: MPL-2.0
// Who answers the GUI's requests: one request, one reply, as protocol-v1
// messages.  The mock service answers in-process today; the Network
// Extension will, through NETunnelProviderSession.sendProviderMessage.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation

public protocol Backend: Sendable {
	/// One request, one reply.  May throw: no one answers.
	func send(_ request: Msg) async throws -> Msg
}

public struct TimeoutError: Error, LocalizedError {
	public var errorDescription: String? { "The uvpn service did not answer in time" }
}

/// Requests to a backend, one at a time, each with a deadline: a stuck
/// service must never hold the window.  Failures come back as ok=0 replies.
public actor ServiceClient {
	public static let deadline: Duration = .seconds(30)
	public static let statusDeadline: Duration = .seconds(5)

	let backend: Backend
	private var busy = false
	private var waiters: [CheckedContinuation<Void, Never>] = []

	public init(_ backend: Backend) { self.backend = backend }

	public func call(_ request: Msg, deadline: Duration = ServiceClient.deadline) async -> Msg {
		await acquire()
		defer { releaseNext() }
		let backend = backend
		do {
			return try await withThrowingTaskGroup(of: Msg.self) { group in
				group.addTask { try await backend.send(request) }
				group.addTask {
					try await Task.sleep(for: deadline)
					throw TimeoutError()
				}
				let first = try await group.next()!
				group.cancelAll()
				return first
			}
		} catch {
			return Msg.error(error.localizedDescription)
		}
	}

	private func acquire() async {
		if !busy {
			busy = true
			return
		}
		await withCheckedContinuation { waiters.append($0) }
	}

	private func releaseNext() {
		if waiters.isEmpty {
			busy = false
		} else {
			waiters.removeFirst().resume()
		}
	}
}
