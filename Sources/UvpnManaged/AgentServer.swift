// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: the agent's service to the app (macOS)
//
// It serves the host's status and the agent's log to its clients.  The
// code signing requirement holds a connection's calls, not the agent's
// own: a connection hears nothing until its first call (hello) came
// through, the requirement met.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

#if os(macOS)
import Foundation
import Observation

@MainActor
public final class AgentServer: NSObject {
    /// nil: the build's provider was not found (the log says so)
    private let host: ProviderHost?
    /// the app's bundle identifier: the one client (read on the listener's
    /// queue)
    private nonisolated let app: String
    private let listener: NSXPCListener
    /// the clients that said hello
    private var clients: [NSXPCConnection] = []
    private var lines: [String] = []
    private var sent: [String: String] = [:]

    /// @listener: the agent's Mach service's, unless a test's.
    public init(host: ProviderHost?, app: String, listener: NSXPCListener? = nil) {
        self.host = host
        self.app = app
        self.listener = listener ?? NSXPCListener(machServiceName: Agent.service)
        super.init()
        self.listener.delegate = self
    }

    public func start() {
        listener.resume()
        watch()
    }

    /// A line of the agent's log, kept and sent on.
    public func log(_ line: String) {
        lines.append(line)
        lines.removeFirst(max(0, lines.count - 500))
        for c in clients { (c.remoteObjectProxy as? AgentEvents)?.logged([line]) }
    }

    /// The host's status, sent on each change.  Observation tells of one
    /// change only: each change sets the watch again.
    private func watch() {
        guard let host else { return }
        let fields = withObservationTracking { host.status } onChange: { [weak self] in
            // told before the change is made: read after it
            let me = self
            DispatchQueue.main.async { MainActor.assumeIsolated { me?.watch() } }
        }
        guard fields != sent else { return }
        sent = fields
        for c in clients { (c.remoteObjectProxy as? AgentEvents)?.changed(fields) }
    }

    /// @c said hello: it hears from now on.
    fileprivate func hello(_ c: NSXPCConnection) -> ([String: String], [String]) {
        if !clients.contains(where: { $0 === c }) { clients.append(c) }
        return (sent, lines)
    }

    fileprivate func drop(_ c: NSXPCConnection) { clients.removeAll { $0 === c } }

    fileprivate func press(_ action: String) {
        guard let host else { return log("agent: no provider: the user's \(action) dropped") }
        host.press(action)
    }
}

extension AgentServer: NSXPCListenerDelegate {
    /// On the listener's queue.
    nonisolated public func listener(_ listener: NSXPCListener,
                                     shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        guard Agent.secure(c, peer: app) else { return false }
        c.exportedInterface = NSXPCInterface(with: AgentService.self)
        c.exportedObject = Session(server: self, connection: c)
        c.remoteObjectInterface = NSXPCInterface(with: AgentEvents.self)
        c.invalidationHandler = { [weak self, weak c] in
            guard let c else { return }
            nonisolated(unsafe) let conn = c
            let me = self
            DispatchQueue.main.async { MainActor.assumeIsolated { me?.drop(conn) } }
        }
        c.resume()
        return true
    }
}

/// One client's calls, each of which has met the requirement.  Like every
/// call from XPC's queues, they reach the main actor by the main queue: in
/// order.
private final class Session: NSObject, AgentService, @unchecked Sendable {
    private weak var server: AgentServer?
    private weak var connection: NSXPCConnection?

    init(server: AgentServer, connection: NSXPCConnection) {
        self.server = server
        self.connection = connection
    }

    func hello(_ reply: @escaping @Sendable ([String: String], [String]) -> Void) {
        nonisolated(unsafe) let c = connection
        DispatchQueue.main.async { [server] in
            MainActor.assumeIsolated {
                guard let server, let c else { return }
                let (fields, lines) = server.hello(c)
                reply(fields, lines)
            }
        }
    }

    func press(_ action: String) {
        DispatchQueue.main.async { [server] in MainActor.assumeIsolated { server?.press(action) } }
    }
}
#endif
