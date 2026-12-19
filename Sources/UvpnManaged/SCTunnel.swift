// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: the managed tunnel as the macOS agent drives it
//
// The agent is no app of NetworkExtension's: the app made the VPN
// configuration (TunnelController.prepareManaged), and the agent starts
// and stops it through SystemConfiguration, as scutil --nc does
// (SCConnection).  The profile goes where the tunnel reads it, the app
// group's managed store; the configuration's own options name it
// (profile=managed, managed=1).
//
// SCTunnel is the state between a start and the tunnel up: a start
// "moved" once the tunnel showed it (connecting); down after that is the
// start's failure, down before it the old tunnel's.  A start that shows
// nothing within 30 s failed, and is stopped.  A replace is a stop, then a
// start (until uvpn reloads a running tunnel).  A down is told apart by
// the connection's LastCause (stopAsked): a stop command's, or the
// tunnel's own end.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

#if os(macOS)
import Foundation
import SystemConfiguration
import UvpnNet

/// A tunnel's state, as SystemConfiguration has it.
public enum ConnectionStatus: Sendable {
    case down, connecting, up, disconnecting
}

/// What SCTunnel needs of the VPN configuration's connection:
/// SCConnection, or a test's.
@MainActor
public protocol TunnelConnection: AnyObject {
    var status: ConnectionStatus { get }
    /// Told of each status.
    var changed: ((ConnectionStatus) -> Void)? { get set }
    /// The last stop was asked for (a stop command: the agent's, Control
    /// Center's, System Settings'), or not (the tunnel ended itself); nil
    /// if unknown.
    var stopAsked: Bool? { get }
    /// Find the configuration (again): true if there is one.
    func resolve() -> Bool
    /// Ask it to start, or to stop: false if refused at once.
    func start() -> Bool
    func stop() -> Bool
}

@MainActor
public final class SCTunnel: ManagedTunnel {
    /// Told of each change: the phase, and a start's failure.
    public var tunnelChanged: (TunnelPhase, String?) -> Void = { _, _ in }

    /// What the agent is waiting for.
    enum Pending: Equatable {
        case idle
        /// a start of ours, handed on: not up, not failed yet; moved once
        /// it showed itself
        case starting(moved: Bool)
        /// the running tunnel stopped, the new profile to start on its down
        /// (the profile, stored only then: until it starts, the stored one
        /// is the one running)
        case replacing(Data)
        /// a start of ours stopped before it showed itself: what it shows,
        /// until a down or the limit, is ours; the host was told down
        /// already
        case cancelling
        /// a replace whose stop did not show in time, asked again: its
        /// down, within one more limit, is the failure
        case abandoning(String)
    }

    private let connection: any TunnelConnection
    private let log: (String) -> Void
    private let store: (Data) throws -> Void
    private let forget: () -> Void
    private let stored: () -> Data?
    /// a start's, or a replace's stop's, limit to show itself
    private let limit: Duration
    private var status: ConnectionStatus
    private(set) var pending = Pending.idle
    private var deadline: Task<Void, Never>?

    /// @store, @forget: the managed profile's (ProfileStore.managed's).
    public init(connection: any TunnelConnection, log: @escaping (String) -> Void,
                store: @escaping (Data) throws -> Void = { profile in
                    try ProfileStore.managed.add(ProfileStore.managedName, text: profile, replacing: true)
                },
                forget: @escaping () -> Void = { try? ProfileStore.managed.remove(ProfileStore.managedName) },
                stored: @escaping () -> Data? = {
                    try? Data(contentsOf: ProfileStore.managed.url(ProfileStore.managedName))
                },
                limit: Duration = .seconds(30)) {
        self.connection = connection
        self.log = log
        self.store = store
        self.forget = forget
        self.stored = stored
        self.limit = limit
        status = connection.status
        connection.changed = { [weak self] in self?.changed($0) }
    }

    public var phase: TunnelPhase {
        if case .replacing = pending { return TunnelPhase(.connecting, managed: true) }
        let state: TunnelPhase.State = switch status {
        case .connecting: .connecting
        case .up: .up
        case .disconnecting: .disconnecting
        // a start under way shows only later
        case .down: if case .starting = pending { .connecting } else { .down }
        }
        // the app's configuration in managed mode runs the provider's profile
        return TunnelPhase(state, managed: state != .down)
    }

    public func startManaged(_ profile: Data) {
        guard connection.resolve() else { return fail("there is no VPN configuration: open the app once") }
        status = connection.status
        if status == .down {
            begin(profile)
        } else if connection.stop() {
            pending = .replacing(profile)
            arm()
            report()
        } else {
            fail("the running tunnel cannot be stopped")
        }
    }

    public func stopTunnel() {
        let was = pending
        settle()
        if status == .down {
            // a start handed on may still come up: stopped too
            if case .starting = was { cancel() }
            // no change will come (or none the host is to hear)
            report()
        } else if !connection.stop() {
            log("tunnel: the stop refused")
        }
    }

    public func forgetManaged() { forget() }

    public func runs(_ profile: Data) -> Bool {
        // connecting or up, nothing of ours under way (a tunnel on its way
        // down is no longer running)
        pending == .idle && [.connecting, .up].contains(status) && stored() == profile
    }

    // MARK: the state

    private func begin(_ profile: Data) {
        do {
            try store(profile)
        } catch {
            settle()
            return fail("the profile cannot be stored: \(error.localizedDescription)")
        }
        guard connection.start() else {
            settle()
            return fail("the tunnel cannot be started")
        }
        pending = .starting(moved: false)
        arm()
        report()
    }

    /// Nothing to wait for.
    private func settle() {
        pending = .idle
        deadline?.cancel()
        deadline = nil
    }

    /// The limit for the start, or the replace's stop, to show itself.
    private func arm() {
        deadline?.cancel()
        deadline = Task { [weak self, limit] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled else { return }
            self?.expired()
        }
    }

    private func expired() {
        deadline = nil
        switch pending {
        case .replacing:
            // the host hears of it when the old one is down at last
            log("tunnel: the running tunnel did not stop in time: asked again")
            pending = .abandoning("the running tunnel did not stop")
            _ = connection.stop()
            arm()
            report()
        case .starting(moved: false):
            pending = .idle
            // it may still come up: not after the host was told it failed
            cancel()
            fail("the tunnel did not start")
        case .cancelling, .abandoning:
            // nothing showed: what comes now is not ours
            pending = .idle
        default:
            break
        }
    }

    /// Stop a start of ours that has shown nothing yet.
    private func cancel() {
        guard connection.stop() else { return }
        pending = .cancelling
        arm()
    }

    private func changed(_ s: ConnectionStatus) {
        let was = status
        status = s
        if s != was { log("tunnel: \(s)") }
        // The .down cases, in this order: no change (the configuration
        // found again, a repeat: its LastCause an older session's); a
        // replace's (its stop, ours: the new one starts); our start's
        // end; a stop (the host's, or the user's elsewhere); else a
        // tunnel that ended itself.
        switch (pending, s) {
        case (.cancelling, .up):
            // the cancelled start came up after all: down again
            _ = connection.stop()
        case (.cancelling, .down) where was != .down:
            settle()
        case (.cancelling, _):
            break
        case (.starting, .connecting), (.starting, .disconnecting):
            pending = .starting(moved: true)
            report()
        case (_, .connecting), (_, .disconnecting):
            report()
        case (.starting, .up):
            settle()
            report()
        case (_, .up):
            report()
        case (_, .down) where was == .down:
            report()
        case (.replacing(let profile), .down):
            pending = .idle
            begin(profile)
        case (.abandoning(let why), .down):
            settle()
            fail(why)
        case (.starting, .down):
            // the start's own end, whatever ended it: a stop command's
            // LastCause may be an older session's
            settle()
            fail("the tunnel could not connect")
        case (_, .down) where connection.stopAsked == true:
            // stopped: by the host, or the user's Disconnect elsewhere
            report()
        case (_, .down):
            // ended by itself (the tunnel failed, or macOS stopped it), or
            // unknown (LastCause gone): a failure, never a hold the user did
            // not ask for
            fail("the tunnel stopped by itself")
        }
    }

    private func fail(_ why: String) {
        log("tunnel: \(why)")
        report(why)
    }

    private func report(_ failure: String? = nil) { tunnelChanged(phase, failure) }
}

/// The app's VPN configuration through SystemConfiguration.
@MainActor
public final class SCConnection: TunnelConnection {
    public private(set) var status = ConnectionStatus.down
    public var changed: ((ConnectionStatus) -> Void)?

    /// the app's bundle identifier: its VPN configuration's
    private let app: String
    private let log: (String) -> Void
    private var service: String?
    private var connection: SCNetworkConnection?
    private var looking: Task<Void, Never>?

    /// @app: the bundle identifier of the app whose VPN configuration
    /// this is.
    public init(app: String, log: @escaping (String) -> Void) {
        self.app = app
        self.log = log
        _ = resolve()
    }

    /// The configuration, found again (the app may make it again); without
    /// one, looked for every few seconds.
    public func resolve() -> Bool {
        let found = Self.service(of: app)
        if found != service {
            if let connection { SCNetworkConnectionSetDispatchQueue(connection, nil) }
            service = found
            connection = found.flatMap(watch)
            log(found.map { "tunnel: the VPN configuration \($0)" } ?? "tunnel: no VPN configuration yet")
            update(connection.map { SCNetworkConnectionGetStatus($0) } ?? .disconnected)
        }
        if found == nil, looking == nil {
            looking = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard let self else { return }
                    if resolve() {
                        looking = nil
                        return
                    }
                }
            }
        }
        return found != nil
    }

    /// From the connection's extended status: its VPN's LastCause, 1 for
    /// a stop command (nesessionmanager's "Stop command received"); others
    /// are the tunnel's own end ("Plugin initiated", 3).  Not documented:
    /// without it, unknown.
    public var stopAsked: Bool? {
        guard let connection,
              let status = SCNetworkConnectionCopyExtendedStatus(connection) as? [String: Any],
              let cause = (status["VPN"] as? [String: Any])?["LastCause"] as? Int else { return nil }
        return cause == 1
    }

    public func start() -> Bool {
        guard let connection else { return false }
        // linger: not stopped when the agent lets go of it
        if SCNetworkConnectionStart(connection, nil, true) { return true }
        log("tunnel: SCNetworkConnectionStart: \(String(cString: SCErrorString(SCError())))")
        return false
    }

    public func stop() -> Bool {
        guard let connection else { return false }
        if SCNetworkConnectionStop(connection, true) { return true }
        log("tunnel: SCNetworkConnectionStop: \(String(cString: SCErrorString(SCError())))")
        return false
    }

    /// The service of @app's VPN configuration (NetworkExtension's, its
    /// interface's type the app's bundle identifier), or nil.
    private static func service(of app: String) -> String? {
        guard let prefs = SCPreferencesCreate(nil, "uvpn-agent" as CFString, nil),
              let all = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] else { return nil }
        for s in all {
            guard let i = SCNetworkServiceGetInterface(s),
                  SCNetworkInterfaceGetInterfaceType(i) as String? == "VPN",
                  let inner = SCNetworkInterfaceGetInterface(i),
                  SCNetworkInterfaceGetInterfaceType(inner) as String? == app else { continue }
            return SCNetworkServiceGetServiceID(s) as String?
        }
        return nil
    }

    private func watch(_ id: String) -> SCNetworkConnection? {
        // unretained: the callbacks stop (the queue unset) before self
        // lets go of the connection, and self lives as long as the agent
        let me = Unmanaged.passUnretained(self).toOpaque()
        var context = SCNetworkConnectionContext(version: 0, info: me, retain: nil, release: nil,
                                                 copyDescription: nil)
        guard let c = SCNetworkConnectionCreateWithServiceID(nil, id as CFString, { _, status, info in
            guard let info else { return }
            // on the main queue (below)
            MainActor.assumeIsolated {
                Unmanaged<SCConnection>.fromOpaque(info).takeUnretainedValue().update(status)
            }
        }, &context) else { return nil }
        SCNetworkConnectionSetDispatchQueue(c, .main)
        return c
    }

    private func update(_ s: SCNetworkConnectionStatus) {
        status = switch s {
        case .connecting: .connecting
        case .connected: .up
        case .disconnecting: .disconnecting
        default: .down
        }
        changed?(status)
    }
}
#endif
