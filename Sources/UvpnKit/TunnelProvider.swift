// SPDX-License-Identifier: MPL-2.0
//
// UvpnKit: the packet tunnel, as the iOS and macOS extensions run it
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import NetworkExtension
import Synchronization
import UvpnNet

/// A value the compiler cannot prove Sendable, handed to one task.
private struct Handoff<T>: @unchecked Sendable {
    let value: T
}

/// The extensions' principal class subclasses this and adds nothing.  The
/// app starts it with the option "profile", a name in ProfileStore.shared,
/// and "managed", true, for the provider's in ProfileStore.managed.
open class TunnelProvider: NEPacketTunnelProvider, @unchecked Sendable {
    public static let profileOption = "profile"
    public static let managedOption = "managed"

    private var engine: Engine?
    private var host: StatusHost?
    /// stopTunnel asked the engine to stop.
    private let stopping = Mutex(false)

    open override func startTunnel(options: [String: NSObject]?,
                                   completionHandler: @escaping (Error?) -> Void) {
        // on demand, or from Settings: the profile the app last started
        let saved = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        let name = options?[Self.profileOption] as? String ?? saved?[Self.profileOption] as? String
        let managed = (options?[Self.managedOption] as? NSNumber)?.boolValue
            ?? saved?[Self.managedOption] as? Bool ?? false
        let store = managed ? ProfileStore.managed : ProfileStore.shared
        guard let name, store.names().contains(name) else {
            return completionHandler(NEVPNError(.configurationInvalid))
        }
        // the store drops the unsafe directives: a file holding one was
        // not put there by the app
        let path = store.url(name).path
        guard let text = FileManager.default.contents(atPath: path), text.count <= ProfileText.maxSize,
              ProfileText.dropUnsafe(text).dropped.isEmpty else {
            return completionHandler(NEVPNError(.configurationInvalid))
        }
        let check = Engine.checkConfig(at: path)
        guard check.valid else { return completionHandler(Self.invalid(check.messages)) }
        stopping.withLock { $0 = false }

        let host = StatusHost(profile: name, profiles: { store.names() },
                              respond: { [weak self] in self?.engine?.respond($0) },
                              disconnect: { [weak self] in self?.cancelTunnelWithError(nil) })
        let events = Engine.Events(
            apply: { [weak self] set in
                host.applied(set)
                return self?.apply(set) ?? false
            },
            peers: host.peers,
            authPending: host.authPending,
            log: host.log,
            exited: { [weak self] status in
                host.exited()
                // ended by itself, not by stopTunnel: the tunnel goes too
                guard let self, !stopping.withLock({ $0 }) else { return }
                cancelTunnelWithError(status == 0 ? nil : NEVPNError(.connectionFailed))
            })
        let engine = Engine(flow: TunnelPacketFlow(packetFlow), events: events)
        (self.engine, self.host) = (engine, host)
        do {
            try engine.start(config: path)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    open override func stopTunnel(with reason: NEProviderStopReason,
                                  completionHandler: @escaping () -> Void) {
        stopping.withLock { $0 = true }
        let done = Handoff(value: completionHandler)
        let engine = engine
        Task {
            _ = await engine?.stop()
            done.value()
        }
    }

    open override func handleAppMessage(_ data: Data, completionHandler: ((Data?) -> Void)?) {
        let done = Handoff(value: completionHandler)
        let host = host
        Task { done.value?(await host?.handle(data)) }
    }

    /// The engine's reason to refuse a profile, for the app: its last
    /// error, without the ignored-option warnings, which echo profile text.
    private static func invalid(_ messages: [String]) -> Error {
        let clean = messages.map { $0.replacing(/^(\S+\.conf:\d+: |config: |uvpn: )+/, with: "") }
        let reason = clean.last { !$0.hasPrefix("ignoring ") } ?? "the profile is not valid"
        return NSError(domain: "io.uvpn", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
    }

    /// Make @set the tunnel's settings, for uvpn's thread, which waits.
    private func apply(_ set: NetSet) -> Bool {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var ok = false
        setTunnelNetworkSettings(TunnelSettings(set)?.networkSettings) { error in
            ok = error == nil
            done.signal()
        }
        done.wait()
        return ok
    }
}
