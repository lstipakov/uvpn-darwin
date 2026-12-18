// SPDX-License-Identifier: MPL-2.0
//
// The app, iOS's and macOS's: one window, the main screen
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import SwiftUI
import UvpnUI

@main
struct UvpnApp: App {
    // the packet tunnel is this app's, NAME.tunnel
    @State private var controller = TunnelController(tunnelBundleID: Bundle.main.bundleIdentifier! + ".tunnel")

    var body: some Scene {
        WindowGroup {
            MainView(controller: controller)
        }
        #if os(macOS)
        .defaultSize(width: 440, height: 780)
        #endif
    }
}
