// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: the agent, as the app's screens see it (macOS)
//
// Its status (nil until it is reached), its log, and the user's presses
// sent to it.  An agent that ends (launchd starts it again) or cannot be
// reached is reached again a second later.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

#if os(macOS)
import Foundation
import Observation

@MainActor @Observable
public final class AgentClient: ManagedHost {
    public private(set) var fields: [String: String]?
    @ObservationIgnored private let agent: String
    @ObservationIgnored private let log: (String) -> Void
    @ObservationIgnored private var connection: NSXPCConnection?
    @ObservationIgnored private var retrying: Task<Void, Never>?

    /// @app: the app's bundle identifier; @log: the agent's log lines.
    public init(app: String, log: @escaping (String) -> Void) {
        agent = Agent.identifier(app: app)
        self.log = log
    }

    public func start() {
        guard connection == nil else { return }
        guard Agent.peer(agent) != .nobody else {
            return log("agent: this build is not signed: the agent is not reached")
        }
        let c = NSXPCConnection(machServiceName: Agent.service, options: [])
        _ = Agent.secure(c, peer: agent)
        c.remoteObjectInterface = NSXPCInterface(with: AgentService.self)
        c.exportedInterface = NSXPCInterface(with: AgentEvents.self)
        c.exportedObject = Events(self)
        // this connection's end only: a late one's would end the next
        nonisolated(unsafe) let mine = c
        let lost: @Sendable () -> Void = { [weak self] in
            let me = self
            DispatchQueue.main.async { MainActor.assumeIsolated { me?.lost(mine) } }
        }
        c.interruptionHandler = lost
        c.invalidationHandler = lost
        c.resume()
        connection = c
        let proxy = c.remoteObjectProxyWithErrorHandler { @Sendable _ in lost() } as? AgentService
        proxy?.hello { @Sendable [weak self] fields, lines in
            let me = self
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let me else { return }
                    lines.forEach(me.log)
                    me.fields = fields
                }
            }
        }
    }

    public func press(_ action: String) {
        guard let proxy = connection?.remoteObjectProxy as? AgentService else {
            return log("agent: not reached: the user's \(action) not sent")
        }
        proxy.press(action)
    }

    fileprivate func changed(_ f: [String: String]) { fields = f }

    fileprivate func logged(_ lines: [String]) { lines.forEach(log) }

    /// @c ended: reach the agent again, in a second.
    private func lost(_ c: NSXPCConnection) {
        guard connection === c else { return }
        c.invalidationHandler = nil
        c.interruptionHandler = nil
        c.invalidate()
        connection = nil
        fields = nil
        retrying?.cancel()
        retrying = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }
}

/// The agent's calls, to the main actor by the main queue (as every call
/// from XPC's queues): in order.
private final class Events: NSObject, AgentEvents, @unchecked Sendable {
    private weak var client: AgentClient?

    init(_ client: AgentClient) { self.client = client }

    func changed(_ fields: [String: String]) {
        DispatchQueue.main.async { [client] in MainActor.assumeIsolated { client?.changed(fields) } }
    }

    func logged(_ lines: [String]) {
        DispatchQueue.main.async { [client] in MainActor.assumeIsolated { client?.logged(lines) } }
    }
}
#endif
