// SPDX-License-Identifier: MPL-2.0
//
// The app, iOS's and macOS's: one window, the main screen, of the flavour
// built in
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
#if os(macOS)
import ServiceManagement
#endif
import SwiftUI
import UvpnManaged
import UvpnUI

@main
struct UvpnApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            MainView(controller: app.controller, host: app.host, flavour: app.flavour)
        }
        #if os(macOS)
        // its height the screen's (MainView): the connected screen with one
        // server, unscrolled
        .defaultSize(width: 380, height: 690)
        .windowResizability(.contentSize)
        #endif
        #if os(macOS)
        // the log in a window of its own: resized, or full screen
        Window("Log", id: LogView.windowID) {
            LogView(controller: app.controller)
        }
        .defaultSize(width: 720, height: 520)
        // opened from the app, not by itself at launch
        .restorationBehavior(.disabled)
        #endif
    }
}

@MainActor
final class AppModel {
    let flavour: Flavour
    // the packet tunnel is this app's, NAME.tunnel
    let controller = TunnelController(tunnelBundleID: Bundle.main.bundleIdentifier! + ".tunnel")
    /// managed mode's: the app's own, or the agent's (macOS)
    let host: (any ManagedHost)?

    init() {
        flavour = Self.loadFlavour()
        Theme.colours = flavour.colours
        guard flavour.managed else {
            host = nil
            return
        }
        #if os(macOS)
        if Agent.enabled, let app = Bundle.main.bundleIdentifier {
            host = AgentClient(app: app) { [controller] line in controller.note(line) }
            startAgent(app)
            return
        }
        #endif
        guard let provider = flavourProvider() else {
            fatalError("flavour.json: apple.provider names no provider in the app")
        }
        // the app's keychain group
        let services = ProviderServices(
            secrets: KeychainSecrets(service: Bundle.main.bundleIdentifier!, dataProtection: true),
            browser: SignInPage())
        let host = ProviderHost(provider: provider, tunnel: controller, services: services) { [controller] line in
            controller.note(line)
        }
        controller.host = host
        self.host = host
    }

    #if os(macOS)
    /// The provider is the agent's: register the agent (a login
    /// item the user sees, and may turn off), and give it the managed
    /// tunnel's configuration to start.  Turned off, the agent is not
    /// registered again; Login Items opens once for it.
    private func startAgent(_ app: String) {
        let agent = SMAppService.agent(plistName: Agent.plist(app: app))
        do {
            if agent.status == .notRegistered || agent.status == .notFound { try agent.register() }
        } catch {
            controller.note("agent: not registered: \(error.localizedDescription)")
        }
        switch agent.status {
        case .enabled:
            controller.note("agent: registered")
        case .requiresApproval:
            controller.note("agent: to be allowed in System Settings, Login Items")
            if !UserDefaults.standard.bool(forKey: "agentApprovalAsked") {
                UserDefaults.standard.set(true, forKey: "agentApprovalAsked")
                SMAppService.openSystemSettingsLoginItems()
            }
        default:
            controller.note("agent: not registered (\(agent.status.rawValue))")
        }
        Task { [controller] in await controller.prepareManaged() }
    }
    #endif

    /// The flavour.json the build put in: a flavour refused is the build's
    /// mistake.
    private static func loadFlavour() -> Flavour {
        guard let url = Bundle.main.url(forResource: "flavour", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { fatalError("no flavour.json in the app") }
        do {
            return try Flavour.load(data)
        } catch {
            fatalError("flavour.json: \(error)")
        }
    }

}
