// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: the host of the flavour's provider
//
// The rules are phost's.  Here is what they leave to the platform: the
// provider's queue, the managed tunnel, a profile's check (as an imported
// one's, carrying its credentials) and the GUI's status.  The host lives
// in the app: the account outlives a tunnel, which runs only while
// connected.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Observation
import UvpnNet

/// The tunnel as the host sees it.
public struct TunnelPhase: Equatable, Sendable {
    public enum State: Sendable { case down, connecting, up, disconnecting }

    public var state: State
    /// it runs the provider's profile
    public var managed: Bool

    public init(_ state: State, managed: Bool = false) {
        (self.state, self.managed) = (state, managed)
    }

    public static let down = TunnelPhase(.down)
}

/// What the host needs of the tunnel.  The host is told of each change
/// (ProviderHost.tunnelChanged), a start's failure included.
@MainActor
public protocol ManagedTunnel: AnyObject {
    /// Connecting and managed from startManaged until the start runs,
    /// fails or is stopped: a stop must reach a start on its way.
    var phase: TunnelPhase { get }
    /// Start the managed tunnel with @profile, or replace the running one.
    func startManaged(_ profile: Data)
    /// The managed tunnel is up, or on its way, with @profile already: a
    /// host started again finds the provider's tunnel so (it outlived the
    /// app, or the agent).
    func runs(_ profile: Data) -> Bool
    /// Stop it, and any start on its way.
    func stopTunnel()
    /// Drop the provider's stored profile, and anything that could run it
    /// without the app: the account signed out.
    func forgetManaged()
}

@MainActor @Observable
public final class ProviderHost {
    /// The GUI's fields (GUI-CONTRACT.md section 1): phost's, with the
    /// session's state and the tunnel's owner.
    public private(set) var status: [String: String] = [:]

    private let phost = Phost()
    private let provider: any Provider
    private let services: ProviderServices
    @ObservationIgnored private weak var tunnel: (any ManagedTunnel)?
    private let log: (String) -> Void
    private let queue = DispatchQueue(label: "io.uvpn.provider")
    private var phase = TunnelPhase.down
    /// one is being started for the provider
    private var starting = false
    /// the host stopped it: down is no failure
    private var stopping = false
    private var lastEvent = Data()
    /// the provider's lines logged in this minute, and those dropped
    private var logWindow = (start: UInt64(0), lines: 0, dropped: 0)
    private var ticking: Task<Void, Never>?

    /// @services: what the provider is given where it runs.
    public init(provider: any Provider, tunnel: any ManagedTunnel, services: ProviderServices,
                log: @escaping (String) -> Void) {
        self.provider = provider
        self.services = services
        self.tunnel = tunnel
        self.log = log
        phase = tunnel.phase
    }

    /// Start the provider, once.
    public func start() {
        guard ticking == nil else { return }
        // the main queue, not a Task: in the order sent
        let link = ProviderLink(deliver: { [weak self] msg in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.request(msg) } }
        }, services: services)
        let provider = provider
        queue.async { provider.start(link: link) }
        log("provider: started")
        // told where the tunnel stands at once: as it is now
        if let tunnel { phase = tunnel.phase }
        lastEvent = Phost.eventTunnel(phostTunnel)
        send(lastEvent)
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                for m in phost.tick(now: now) { send(m) }
                publish()
            }
        }
        publish()
    }

    public func stop() {
        ticking?.cancel()
        ticking = nil
    }

    // MARK: the provider's requests

    func request(_ msg: Message) {
        let data = msg.data
        guard data.count <= Message.providerMax else {
            return providerLog("provider: a message of \(data.count) bytes dropped")
        }
        providerLog("provider: \(Phost.summary(data))")
        // phost reads `data`, not `msg`: a body is checked whatever the
        // op looks like here ("tunnel-up\r" is written as tunnel-up)
        let profileError = msg.body.isEmpty ? nil : Self.check(msg.body)
        let r = phost.request(data, tunnel: phostTunnel, profileError: profileError, now: now)
        if !r.log.isEmpty { providerLog("provider says: \(r.log)") }
        send(r.text)
        act(r)
        publish(accountSet: msg["op"] == "account-set")
    }

    /// Why the provider's @profile cannot run, or nil: as an imported
    /// one's check, and it must carry its credentials.  The engine checks
    /// it again in the tunnel, a failure coming back as the tunnel's.
    static func check(_ profile: Data) -> String? {
        if profile.count > ProfileText.maxSize { return "the profile is larger than 1 MiB" }
        if let bad = ProfileText.dropUnsafe(profile).dropped.first { return "the profile holds \(bad)" }
        if ProfileText.promptsForCredentials(profile) { return "the profile must carry its credentials" }
        return nil
    }

    private func act(_ r: Phost.Reply) {
        switch r.action {
        case .start(let profile):
            stopping = false
            if let tunnel, tunnel.runs(profile) {
                // nothing to replace: a restart would drop the tunnel
                log("provider: the tunnel runs this profile already")
                if tunnel.phase.state == .up { phost.tunnelUp() }
                return
            }
            starting = true
            tunnel?.startManaged(profile)
        case .stop:
            stopTunnel()
        case .none:
            break
        }
    }

    private func stopTunnel() {
        starting = false
        guard let tunnel, tunnel.phase.state != .down else { return }
        stopping = true
        tunnel.stopTunnel()
    }

    // MARK: the user's presses

    /// The user pressed @action: sign-in, cancel, connect, disconnect,
    /// sign-out or remove-device.
    public func press(_ action: String) { press(action, tunnel: phostTunnel) }

    /// For disconnect, @t is the tunnel stopped for the user.
    private func press(_ action: String, tunnel t: Phost.Tunnel) {
        let r = phost.press(action, tunnel: t, now: now)
        if let reply = try? Message(data: r.text), reply["status"] == "error" {
            log("provider: the user's \(action) refused: \(reply["message"] ?? "")")
        } else {
            log("provider: the user pressed \(action)")
        }
        act(r)
        send(r.event)
        publish()
    }

    // MARK: the tunnel

    /// The tunnel is now @p.  @failure: why it went down, or why a start
    /// failed; nil if it went down as asked (by the host, or the user
    /// elsewhere: Settings, Control Center).
    public func tunnelChanged(_ p: TunnelPhase, failure: String? = nil) {
        guard p != phase || failure != nil else {
            // a stop of one not seen up yet: down is no change, and done
            if p.state == .down && stopping {
                stopping = false
                publish()
            }
            return
        }
        let was = phase
        phase = p
        if p.state == .down {
            let mine = was.managed && was.state != .down
            if starting && failure != nil {
                // the start never became a tunnel
                starting = false
                send(phost.tunnelFailed(phostTunnel, why: failure!))
            } else if mine && !stopping {
                if let failure {
                    send(phost.tunnelFailed(phostTunnel, why: failure))
                } else {
                    // the user's Disconnect from elsewhere holds the
                    // provider back as the app's does
                    press("disconnect", tunnel: Phost.Tunnel(.down, .provider))
                }
            }
            stopping = false
        } else if starting && p.managed {
            // the start became the provider's tunnel
            starting = false
        }
        if p.state == .up && p.managed { phost.tunnelUp() }
        let ev = Phost.eventTunnel(phostTunnel)
        if ev != lastEvent {
            lastEvent = ev
            send(ev)
        }
        publish()
    }

    /// The account's organisation as the system shows it, in the server's
    /// place: no control, format (bidi) or unassigned characters, short.
    public var serverLabel: String { Self.label(status["account-org"]) }

    static func label(_ text: String?) -> String {
        let bad: Set<Unicode.GeneralCategory> = [.control, .format, .lineSeparator, .paragraphSeparator,
                                                 .surrogate, .privateUse, .unassigned]
        let kept = (text ?? "").unicodeScalars.filter { !bad.contains($0.properties.generalCategory) }
        let s = String(String.UnicodeScalarView(kept).prefix(64)).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "managed" : s
    }

    /// The tunnel as phost sees it: one on its way down is down, owned.
    private var phostTunnel: Phost.Tunnel {
        let state: Phost.State = switch phase.state {
        case .down, .disconnecting: .down
        case .connecting: .connecting
        case .up: .up
        }
        let owner: Phost.Owner = phase.state == .down ? .nobody : phase.managed ? .provider : .other
        return Phost.Tunnel(state, owner, starting: starting)
    }

    // MARK: plumbing

    /// The GUI's fields, kept as the session's.  @accountSet: the provider
    /// just set its account.
    private func publish(accountSet: Bool = false) {
        var s: [String: String] = [:]
        for f in phost.status(now: now).fields { s[f.key] = f.value }
        s["state"] = switch phase.state {
        case .up: stopping ? "disconnecting" : "connected"
        case .connecting: stopping ? "disconnecting" : "connecting"
        case .disconnecting: "disconnecting"
        case .down: starting ? "connecting" : "disconnected"
        }
        // this user's, by hand or managed: one user on these devices
        s["tunnel-owner"] = phase.state != .down || starting ? "self" : "none"
        // no profile of the account kept, whatever the tunnel does; not
        // on leaving "starting", signed out until the provider says
        let was = status["account"]
        if ["signed-out", "removing"].contains(s["account"]),
           accountSet || s["account"] != was && ["signed-in", "signing-in", "removing"].contains(was) {
            tunnel?.forgetManaged()
        }
        if s != status { status = s }
    }

    /// The provider's lines a minute: the log is shared with the tunnel's.
    static let logPerMinute = 60

    /// A line the provider caused, within its budget.
    private func providerLog(_ line: String) {
        let t = now
        if t - logWindow.start >= 60_000 {
            if logWindow.dropped > 0 { log("provider: \(logWindow.dropped) lines not logged") }
            logWindow = (t, 0, 0)
        }
        guard logWindow.lines < Self.logPerMinute else { return logWindow.dropped += 1 }
        logWindow.lines += 1
        log(line)
    }

    private var now: UInt64 { max(1, UInt64(ProcessInfo.processInfo.systemUptime * 1000)) }

    private func send(_ data: Data) {
        guard !data.isEmpty, let msg = try? Message(data: data, max: Message.providerMax) else { return }
        if msg["ev"] != nil { log("provider: to it: \(Phost.summary(data))") }
        let provider = provider
        queue.async { provider.receive(msg) }
    }
}
