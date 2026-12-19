// SPDX-License-Identifier: MPL-2.0
//
// UvpnUI: the main screen in managed mode, as the Android app's
//
// The screen is ManagedScreen's, of the host's status: the orb, the
// organisation, the line, one button, the account's links, and the
// session while there is one.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import SwiftUI
import UvpnManaged
import UvpnNet

struct ManagedView: View {
    var host: any ManagedHost
    var controller: TunnelController
    var flavour: Flavour
    @State private var confirmingRemove = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var status: [String: String]? {
        #if DEBUG
        if let s = Demo.managed { return s }
        #endif
        return host.fields
    }

    private var screen: ManagedScreen { ManagedScreen.of(status, texts: flavour.texts) }

    var body: some View {
        let s = screen
        VStack(spacing: 0) {
            OrbView(phase: s.screen == "connected" ? .connected
                    : ["connecting", "disconnecting"].contains(s.screen) ? .connecting : .idle,
                    logo: logo)
                .padding(.bottom, 16)
            Text(title).font(Theme.title).foregroundStyle(Theme.text)
                .multilineTextAlignment(.center).lineLimit(2)
            line(s).padding(.top, 6)
            if let u = under(s) {
                Text(u).font(Theme.small).foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center).padding(.top, 6)
            }
            primary(s).padding(.top, 24)
            HStack(spacing: 24) {
                if s.buttons.contains("sign_out") {
                    Button(flavour.text("sign_out")) { host.press("sign-out") }
                        .buttonStyle(LinkButtonStyle(color: Theme.dim))
                }
                if s.buttons.contains("remove_device") {
                    Button(flavour.text("remove_device")) { confirmingRemove = true }
                        .buttonStyle(LinkButtonStyle(color: Theme.danger))
                }
            }
            // no room kept for links not shown
            .padding(.top, s.buttons.contains("sign_out") || s.buttons.contains("remove_device") ? 16 : 0)
            // the session fades in and out, and only it
            let session = s.screen == "connected" || s.screen == "connecting"
            VStack(spacing: 0) {
                if session {
                    ConnectionView(status: controller.status, traffic: controller.traffic)
                        .padding(.top, Theme.session)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.fade), value: session)
        }
        .alert(flavour.text("remove_confirm"), isPresented: $confirmingRemove) {
            Button(flavour.text("remove_confirm_ok"), role: .destructive) { host.press("remove-device") }
            Button(flavour.text("cancel"), role: .cancel) {}
        }
    }

    /// The flavour's logo, from the app's bundle: PNG only, for now.
    private var logo: Image? {
        guard let name = flavour.logo, name.hasSuffix(".png"),
              let url = Bundle.main.url(forResource: name, withExtension: nil) else { return nil }
        #if canImport(UIKit)
        return UIImage(contentsOfFile: url.path).map(Image.init(uiImage:))
        #else
        return NSImage(contentsOf: url).map(Image.init(nsImage:))
        #endif
    }

    private var title: String {
        let org = Clean.text(status?["account-org"] ?? "", max: 64)
        return org.isEmpty ? flavour.product : org
    }

    @ViewBuilder private func line(_ s: ManagedScreen) -> some View {
        if let key = s.line {
            if ["connecting", "disconnecting", "signing-in", "starting", "removing"].contains(s.screen) {
                Busy(text: flavour.text(key).trimmingCharacters(in: CharacterSet(charactersIn: "….")))
            } else {
                Text(flavour.text(key)).font(Theme.body)
                    .foregroundStyle(s.warning ? Theme.warn : Theme.dim).multilineTextAlignment(.center)
            }
        } else if s.screen == "connected" {
            let since = controller.status.uptime.map(Format.uptime)
            Text(since.map { "Connected  ·  \($0)" } ?? "Connected").font(Theme.body).foregroundStyle(Theme.dim)
        }
    }

    /// The provider's text, else who is signed in.
    private func under(_ s: ManagedScreen) -> String? {
        if let u = s.under { return u }
        guard s.screen == "ready" || s.screen == "connected" else { return nil }
        let user = Clean.text(status?["account-user"] ?? "", max: 64)
        return user.isEmpty ? nil : user
    }

    /// The first button that is not the account's; its key is the press.
    @ViewBuilder private func primary(_ s: ManagedScreen) -> some View {
        if let key = s.buttons.first(where: { $0 != "sign_out" && $0 != "remove_device" }) {
            Button(flavour.text(key)) { host.press(key.replacingOccurrences(of: "_", with: "-")) }
                .buttonStyle(PillButtonStyle(accent: key == "sign_in" || key == "connect"))
        } else {
            // the button's room kept: the screen does not jump
            Button(" ") {}.buttonStyle(PillButtonStyle(accent: false)).hidden()
        }
    }
}
