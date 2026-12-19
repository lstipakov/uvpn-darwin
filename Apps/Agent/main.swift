// SPDX-License-Identifier: MPL-2.0
//
// The macOS agent: managed mode's host, apart from the app
//
// A launchd agent of the user's (the app registers it, SMAppService): it
// runs the flavour's provider (compiled in, apple.provider), drives the
// managed tunnel (SCTunnel), and serves the app (AgentServer).  It runs
// from the app's Contents/MacOS: the app's bundle is its main bundle (its
// flavour.json), its Info.plist its own (in the program).
//
// Its ends, and launchd's answer (KeepAlive: started again unless it
// exited 0; and on the app's next call, its Mach service's):
//   - the app was replaced (an update): exit 1, the new agent started;
//   - the app was removed (gone for a minute), or runs no agent: exit 0;
//     an app that runs none never calls it.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation
import os
import UvpnManaged

@MainActor
final class Main {
    private let logger: Logger
    private let app: String
    private var server: AgentServer?
    private var host: ProviderHost?
    private var tunnel: SCTunnel?

    init(app: String) {
        self.app = app
        logger = Logger(subsystem: Agent.identifier(app: app), category: "agent")
    }

    /// The build names a provider it does not have: the agent stays, its
    /// log (the app's too) saying why, rather than end and be started
    /// again by every call of the app's.
    func run(missing why: String) {
        // the build that fixes it replaces this one
        watchSelf()
        let server = AgentServer(host: nil, app: app)
        self.server = server
        server.start()
        log("agent: \(why)")
    }

    func run(provider: any Provider) {
        log("agent: \(Agent.identifier(app: app)) for \(app), service \(Agent.service)")
        watchSelf()
        let tunnel = SCTunnel(connection: SCConnection(app: app) { [weak self] in self?.log($0) },
                              log: { [weak self] in self?.log($0) })
        // a program: no keychain group (KeychainSecrets)
        let services = ProviderServices(
            secrets: KeychainSecrets(service: Agent.identifier(app: app), dataProtection: false),
            browser: SignInPage())
        let host = ProviderHost(provider: provider, tunnel: tunnel, services: services) { [weak self] in
            self?.log($0)
        }
        tunnel.tunnelChanged = { [weak host] in host?.tunnelChanged($0, failure: $1) }
        let server = AgentServer(host: host, app: app)
        (self.tunnel, self.host, self.server) = (tunnel, host, server)
        server.start()
        host.start()
    }

    /// An update replaces the app: this agent then ends, for the new one;
    /// a removal, for good.
    private func watchSelf() {
        guard let path = Bundle.main.executableURL?.path else {
            return log("agent: its own program not found: updates are not watched")
        }
        func identity() -> (ino_t, timespec)? {
            var st = stat()
            return stat(path, &st) == 0 ? (st.st_ino, st.st_mtimespec) : nil
        }
        guard let mine = identity() else {
            return log("agent: \(path) cannot be read: updates are not watched")
        }
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(10))
                var now = identity()
                // an update may remove the app before it puts the new one
                for _ in 0..<12 where now == nil {
                    try? await Task.sleep(for: .seconds(5))
                    now = identity()
                }
                guard let now else {
                    // nothing would stop the tunnel it started
                    self?.log("agent: the app was removed: its tunnel stopped, ending")
                    self?.tunnel?.stopTunnel()
                    try? await Task.sleep(for: .seconds(1))
                    exit(0)
                }
                if now.0 != mine.0 || now.1.tv_sec != mine.1.tv_sec || now.1.tv_nsec != mine.1.tv_nsec {
                    self?.log("agent: the app was replaced: ending, for the new agent")
                    exit(1)
                }
            }
        }
    }

    func log(_ line: String) {
        logger.log("\(line, privacy: .public)")
        server?.log(line)
    }
}

// kept for the process's life
let agent: Main = MainActor.assumeIsolated {
    guard let app = Agent.appOfAgent else {
        Logger().error("uvpn-agent: not signed as an app's agent: ending")
        exit(0)
    }
    guard Agent.enabled else {
        Logger().log("uvpn-agent: \(app, privacy: .public) runs no agent: ending")
        exit(0)
    }
    let main = Main(app: app)
    if let provider = flavourProvider() {
        main.run(provider: provider)
    } else {
        main.run(missing: "flavour.json: apple.provider names no provider in the agent")
    }
    return main
}
dispatchMain()
