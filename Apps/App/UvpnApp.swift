// SPDX-License-Identifier: MPL-2.0
//
// The app, iOS's and macOS's: one window, the main screen, of the flavour
// built in
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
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
    /// managed mode's
    let host: ProviderHost?

    init() {
        flavour = Self.loadFlavour()
        Theme.colours = flavour.colours
        guard flavour.managed else {
            host = nil
            return
        }
        let host = ProviderHost(provider: Self.makeProvider(), tunnel: controller) { [controller] line in
            controller.note(line)
        }
        controller.host = host
        self.host = host
    }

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

    /// The provider flavour.json names (apple.provider), an NSObject
    /// subclass with that Objective-C name.
    private static func makeProvider() -> any Provider {
        let url = Bundle.main.url(forResource: "flavour", withExtension: "json")!
        let json = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any]
        guard let name = (json?["apple"] as? [String: Any])?["provider"] as? String,
              let type = NSClassFromString(name) as? NSObject.Type,
              let provider = type.init() as? any Provider else {
            fatalError("flavour.json: apple.provider names no provider in the app")
        }
        return provider
    }
}
