// SPDX-License-Identifier: MPL-2.0
//
// UvpnUI: the app's side of its packet tunnel
//
// The tunnel runs only while it is connected: the app starts and stops it
// through NetworkExtension, asks it for the status over protocol v1 while
// it runs, and takes the state from NEVPNStatus otherwise.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
@preconcurrency import NetworkExtension
import Observation
import UvpnManaged
import UvpnNet

@MainActor @Observable
public final class TunnelController {
    public private(set) var status = SessionStatus()
    public private(set) var traffic = Traffic()
    public private(set) var profiles: [String] = []
    /// The profile Connect connects.
    public var selected: String? {
        didSet { UserDefaults.standard.set(selected, forKey: "selected") }
    }
    /// The last failure, for the user; nil once it no longer holds.
    public var error: String?
    /// A sign-in the user has not seen yet.
    public var prompt: AuthPrompt?
    public private(set) var log: [String] = []
    /// Managed mode's host, told of each change of the tunnel: the app's
    /// own.  nil with the macOS agent, which drives the managed tunnel
    /// itself (SCTunnel).
    public weak var host: ProviderHost?

    public let store: ProfileStore
    private let tunnelBundleID: String
    private var manager: NETunnelProviderManager?
    private var asked: Int?
    private var logSince: UInt64 = 0
    private var logEpoch: UInt64 = 0
    private var polling: Task<Void, Never>?
    private var lastVPN = NEVPNStatus.invalid
    /// a replace of the managed tunnel: started once the old one is down
    private var replacing = false
    /// the managed start on its way, if any
    private var managedStart = ManagedStart()
    /// a replace's profile, stored once the old tunnel is down: until
    /// then the stored one is the one running (runs())
    private var replacement: Data?
    /// the configuration's one load: start() and prepareManaged() wait on
    /// it alike
    private var loading: Task<Void, Never>?

    /// @tunnelBundleID: the packet tunnel extension's bundle identifier.
    public init(tunnelBundleID: String, store: ProfileStore = .shared) {
        self.tunnelBundleID = tunnelBundleID
        self.store = store
        profiles = store.names()
        selected = UserDefaults.standard.string(forKey: "selected").flatMap { profiles.contains($0) ? $0 : nil }
            ?? profiles.first
    }

    /// Load the tunnel's configuration and poll its status until stop().
    public func start() {
        guard polling == nil else { return }
        #if DEBUG
        if let phase = Demo.phase {
            (status, traffic) = Demo.traffic(Demo.session(phase))
            prompt = status.auth
            log = Demo.log
            return
        }
        #endif
        polling = Task { [weak self] in
            await self?.load()
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    public func stop() {
        polling?.cancel()
        polling = nil
    }

    /// Once the configuration is loaded: the tunnel's phase is then its
    /// own, not down for want of it.
    public func loaded() async { await load() }

    // MARK: the tunnel

    public func connect() async {
        guard let name = selected else { return }
        do {
            try await start(name, managed: false)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        await poll()
    }

    /// Start the tunnel with profile @name, of the managed store if
    /// @managed; managed start @generation, unless it ended meanwhile.
    private func start(_ name: String, managed: Bool, generation: Int? = nil) async throws {
        let m = try await configure(name, managed: managed)
        if let generation {
            switch managedStart.saved(generation, at: ProcessInfo.processInfo.systemUptime,
                                      profileKept: ProfileStore.managed.names().contains(name),
                                      enabled: m.isEnabled) {
            case .go: break
            case .giveUp: return
            case .disable:
                m.isEnabled = false
                try? await m.saveToPreferences()
                return
            }
        }
        try m.connection.startVPNTunnel(options: ["profile": name as NSString,
                                                  "managed": NSNumber(value: managed)])
    }

    #if os(macOS)
    /// For the agent (SCTunnel), which starts the tunnel but cannot make
    /// its configuration: the managed one, saved unless it is, enabled
    /// (another VPN app's may have disabled it).
    public func prepareManaged() async {
        await load()
        if let m = manager, activeManaged, m.isEnabled { return }
        do {
            _ = try await configure(ProfileStore.managedName, managed: true)
        } catch {
            self.error = error.localizedDescription
        }
    }
    #endif

    /// The configuration of profile @name, enabled, saved and loaded again.
    private func configure(_ name: String, managed: Bool) async throws -> NETunnelProviderManager {
        let m = manager ?? NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = tunnelBundleID
        proto.serverAddress = managed ? (host?.serverLabel ?? "managed") : name
        proto.providerConfiguration = ["profile": name, "managed": managed]
        m.protocolConfiguration = proto
        m.localizedDescription = "uvpn"
        m.isEnabled = true
        try await m.saveToPreferences()
        // a saved manager is usable only once loaded again
        try await m.loadFromPreferences()
        manager = m
        return m
    }

    public func disconnect() async {
        manager?.connection.stopVPNTunnel()
        await poll()
    }

    /// Answer the sign-in challenge of @prompt.
    public func respond(_ text: String) async {
        do {
            try await client?.respond(text)
        } catch {
            self.error = "\(error)"
        }
    }

    // MARK: profiles

    /// Add the profile in @file, picked by the user.
    public func importProfile(_ file: URL) {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        do {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= ProfileText.maxSize else { throw ProfileStore.Failure.tooLarge }
            let text = try Data(contentsOf: file)
            var name = ProfileStore.name(forImported: file)
            var n = 2
            while profiles.contains(name) {
                name = "\(ProfileStore.name(forImported: file).prefix(60)) \(n)"
                n += 1
            }
            let dropped = try store.add(name, text: text)
            reloadProfiles()
            selected = name
            error = dropped.isEmpty ? nil
                : "removed from \(name): \(Set(dropped).sorted().joined(separator: ", "))"
        } catch {
            self.error = error.localizedDescription
        }
    }

    public func rename(_ name: String, to new: String) {
        do {
            try store.rename(name, to: new)
            if selected == name { selected = new }
            reloadProfiles()
        } catch {
            self.error = "\(error)"
        }
    }

    public func remove(_ name: String) {
        do {
            try store.remove(name)
            reloadProfiles()
            if selected == name { selected = profiles.first }
        } catch {
            self.error = "\(error)"
        }
    }

    public func remotes(_ name: String) -> [String] { store.remotes(name) }

    private func reloadProfiles() { profiles = store.names() }

    // MARK: the log

    /// The log's lines since the last call, while the tunnel runs.
    public func refreshLog() async {
        guard let client else { return }
        do {
            let l = try await client.log(since: logSince)
            if l.epoch != logEpoch {
                // a new connection: its log starts over
                (logEpoch, logSince) = (l.epoch, 0)
                return await refreshLog()
            }
            append(l.lines)
            logSince = l.next
        } catch {}
    }

    /// A line of the app's own (the provider's host).
    public func note(_ line: String) { append([line]) }

    private func append(_ lines: [String]) {
        log += lines
        log.removeFirst(max(0, log.count - 2000))
    }

    public func clearLog() { log = [] }

    // MARK: polling

    private func load() async {
        if loading == nil {
            loading = Task {
                do {
                    let all = try await NETunnelProviderManager.loadAllFromPreferences()
                    let found = all.first { ($0.protocolConfiguration as? NETunnelProviderProtocol)?
                        .providerBundleIdentifier == tunnelBundleID } ?? all.first
                    // one saved meanwhile (configure) is not lost to an
                    // older answer
                    if let found { manager = found }
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
        await loading?.value
    }

    private var client: TunnelClient? {
        guard let session = manager?.connection as? NETunnelProviderSession else { return nil }
        nonisolated(unsafe) let s = session
        return TunnelClient { data in
            try await withCheckedThrowingContinuation { c in
                do {
                    try s.sendProviderMessage(data) { reply in
                        if let reply { c.resume(returning: reply) } else {
                            c.resume(throwing: TunnelClient.Failure(description: "the tunnel did not answer"))
                        }
                    }
                } catch {
                    c.resume(throwing: error)
                }
            }
        }
    }

    func poll() async {
        profiles = store.names()
        let vpn = manager?.connection.status ?? .invalid
        defer { lastVPN = vpn }
        var failure: String?
        if vpn == .disconnected, [.connecting, .reasserting, .connected].contains(lastVPN) {
            failure = await lastError()
        }
        if replacing && (vpn == .disconnected || vpn == .invalid) {
            replacing = false
            failure = nil
            let g = managedStart.generation
            do {
                if let p = replacement {
                    replacement = nil
                    try ProfileStore.managed.add(ProfileStore.managedName, text: p, replacing: true)
                }
                try await start(ProfileStore.managedName, managed: true, generation: g)
            } catch {
                if managedStart.failed(g) { failure = error.localizedDescription }
            }
        }
        // a start refused between two polls: never seen connecting
        if managedStart.observe(systemState, at: ProcessInfo.processInfo.systemUptime) == .failed, failure == nil {
            failure = await lastError() ?? "the tunnel did not start"
        }
        host?.tunnelChanged(phase, failure: failure)
        var s = SessionStatus()
        s.profiles = profiles
        switch vpn {
        case .connecting, .reasserting, .connected:
            // the tunnel knows better: its peers, its sign-in requests
            if let reply = try? await client?.status() {
                s = reply
                s.profiles = profiles
            } else {
                s.state = .connecting
                s.active = activeProfile
            }
        case .disconnecting:
            s.state = .disconnecting
            s.active = activeProfile
        default:
            s.state = .disconnected
        }
        status = s
        traffic.update(s, at: ProcessInfo.processInfo.systemUptime)
        if let a = s.auth, a.seq != asked {
            asked = a.seq
            prompt = a
        } else if s.auth == nil {
            prompt = nil
        }
    }

    /// Why the tunnel went down, if it failed: the provider's own error
    /// (a profile the engine refuses) rather than NetworkExtension's.
    private func lastError() async -> String? {
        do {
            try await manager?.connection.fetchLastDisconnectError()
            return nil
        } catch {
            let ns = error as NSError
            self.error = (ns.userInfo[NSUnderlyingErrorKey] as? Error ?? error).localizedDescription
            return self.error
        }
    }

    private var activeManaged: Bool {
        (manager?.protocolConfiguration as? NETunnelProviderProtocol)?
            .providerConfiguration?["managed"] as? Bool ?? false
    }

    private var activeProfile: String {
        (manager?.protocolConfiguration as? NETunnelProviderProtocol)?
            .providerConfiguration?["profile"] as? String ?? ""
    }
}

// The managed tunnel, as the provider's host drives it
extension TunnelController: ManagedTunnel {
    public var phase: TunnelPhase {
        // a start or a replace goes on: a stop must reach it, and the old
        // tunnel's down is no Disconnect
        if replacing || managedStart.wanted { return TunnelPhase(.connecting, managed: true) }
        let state = systemState
        return TunnelPhase(state, managed: state != .down && activeManaged)
    }

    /// The tunnel as NetworkExtension has it.
    private var systemState: TunnelPhase.State {
        switch manager?.connection.status ?? .invalid {
        case .connecting, .reasserting: .connecting
        case .connected: .up
        case .disconnecting: .disconnecting
        default: .down
        }
    }

    public func startManaged(_ profile: Data) {
        let (g, plan) = managedStart.begin(system: systemState)
        Task {
            // stopped before it ran
            guard managedStart.current(g) else { return }
            do {
                // until uvpn can reload a running tunnel, a replace is a
                // stop, then a start
                if plan == .replace {
                    replacement = profile
                    replacing = true
                    manager?.connection.stopVPNTunnel()
                } else {
                    try ProfileStore.managed.add(ProfileStore.managedName, text: profile, replacing: true)
                    try await start(ProfileStore.managedName, managed: true, generation: g)
                }
                await poll()
            } catch {
                // stopped meanwhile: no failure
                guard managedStart.failed(g) else { return }
                host?.tunnelChanged(phase, failure: error.localizedDescription)
            }
        }
    }

    public func stopTunnel() {
        replacing = false
        replacement = nil
        managedStart.cancel()
        manager?.connection.stopVPNTunnel()
    }

    public func runs(_ profile: Data) -> Bool {
        // connecting or up, ours, nothing of ours under way (a tunnel on
        // its way down is no longer running)
        !replacing && !managedStart.wanted && activeManaged
            && [.connecting, .up].contains(systemState)
            && (try? Data(contentsOf: ProfileStore.managed.url(ProfileStore.managedName))) == profile
    }

    public func forgetManaged() {
        try? ProfileStore.managed.remove(ProfileStore.managedName)
        // the saved configuration would run it from Settings, without the app
        guard let m = manager,
              ManagedStart.mustDisable(managed: activeManaged, enabled: m.isEnabled, profileKept: false) else { return }
        m.isEnabled = false
        Task { try? await m.saveToPreferences() }
    }
}
