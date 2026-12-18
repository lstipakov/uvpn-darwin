// SPDX-License-Identifier: MPL-2.0
//
// UvpnUI: the profiles, while idle
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import SwiftUI

struct ProfilesCard: View {
    @Bindable var controller: TunnelController
    @Binding var importing: Bool
    @State private var renaming: String?
    @State private var newName = ""
    @State private var deleting: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label11(text: "Profiles").padding(.leading, 4)
            Card {
                ForEach(Array(controller.profiles.enumerated()), id: \.element) { i, name in
                    if i > 0 { Divider().overlay(Theme.cardBorder).padding(.leading, 12) }
                    row(name)
                }
                if !controller.profiles.isEmpty { Divider().overlay(Theme.cardBorder) }
                Button("Add a profile…") { importing = true }
                    .buttonStyle(LinkButtonStyle())
                    .padding(.horizontal, 16).padding(.vertical, 14)
            }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Profile name", text: $newName)
            Button("Save") {
                if let old = renaming, !newName.isEmpty, newName != old { controller.rename(old, to: newName) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Delete \"\(deleting ?? "")\"?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let d = deleting { controller.remove(d) }
                deleting = nil
            }
        }
    }

    private func row(_ name: String) -> some View {
        let selected = controller.selected == name
        let remotes = controller.remotes(name)
        return HStack(spacing: 12) {
            Diamond().fill(selected ? Theme.accent : .clear)
                .overlay(Diamond().stroke(selected ? Theme.accent : Theme.idle, lineWidth: 1.5))
                .frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(Theme.body.weight(.semibold)).foregroundStyle(Theme.text)
                Text(remotes.isEmpty ? "no server"
                     : remotes.count == 1 ? remotes[0] : "\(remotes[0]) +\(remotes.count - 1) more")
                    .font(Theme.small).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer()
            Menu {
                Button("Connect") {
                    controller.selected = name
                    Task { await controller.connect() }
                }
                Button("Rename") {
                    newName = name
                    renaming = name
                }
                Button("Delete", role: .destructive) { deleting = name }
            } label: {
                Image(systemName: "ellipsis").rotationEffect(.degrees(90))
                    .foregroundStyle(Theme.dim).frame(width: 32, height: 32)
            }
            .menuStyle(.button).buttonStyle(.plain)
            .accessibilityLabel("Actions for \(name)")
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture { controller.selected = name }
    }
}

struct Diamond: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.midX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.midY))
            p.closeSubpath()
        }
    }
}
