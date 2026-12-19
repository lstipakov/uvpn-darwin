// SPDX-License-Identifier: MPL-2.0
//
// UvpnUI: the tunnel's log
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import SwiftUI

/// The tunnel's log: a sheet on iOS, its own window on macOS (the app's
/// Window scene of id [windowID]), which can be resized or full screen.
public struct LogView: View {
    public static let windowID = "log"

    var controller: TunnelController
    @Environment(\.dismiss) private var dismiss

    public init(controller: TunnelController) { self.controller = controller }

    public var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(controller.log.enumerated()), id: \.offset) { i, line in
                            Text(line).font(Theme.mono).foregroundStyle(Theme.text).id(i)
                        }
                    }
                    .padding(16)
                    .textSelection(.enabled)
                }
                .onChange(of: controller.log.count) { _, n in
                    if n > 0 { scroll.scrollTo(n - 1, anchor: .bottom) }
                }
            }
            .overlay {
                if controller.log.isEmpty {
                    Text("Nothing logged while the tunnel is down").font(Theme.body).foregroundStyle(Theme.dim)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Log")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    ShareLink(item: controller.log.joined(separator: "\n"))
                    Button("Clear") { controller.clearLog() }
                }
            }
        }
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 360)
        #endif
        .task {
            #if DEBUG
            if Demo.phase != nil { return }
            #endif
            while !Task.isCancelled {
                await controller.refreshLog()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
