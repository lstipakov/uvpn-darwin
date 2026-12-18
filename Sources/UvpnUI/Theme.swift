// SPDX-License-Identifier: MPL-2.0
//
// UvpnUI: the look, the Android app's
//
// Dark only.  The flavour's colours (GUI-CONTRACT.md section 5) are
// uvpn's defaults for now.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import SwiftUI

enum Theme {
    // the flavour's
    static let background = Color(hex: 0x1C1C1C)
    static let accent = Color(hex: 0x00FF9C)
    static let text = Color.white
    static let orbOn = accent
    static let orbOff = Color(hex: 0x8A8F98)
    /// On the accent: dark, as it contrasts more with uvpn's green.
    static let onAccent = Color(hex: 0x0B1A13)

    static let download = Color(hex: 0x28D8FF)
    static let upload = Color(hex: 0xF0A35E)
    static let warn = Color(hex: 0xF0C060)
    static let idle = Color(hex: 0x8A8F98)
    static let dim = Color(hex: 0xA8ADB5)
    static let label = Color(hex: 0xA8ADB5).opacity(0.85)
    static let danger = Color(hex: 0xFF8A80)
    static let card = Color.white.opacity(0x0E / 255)
    static let cardBorder = Color.white.opacity(0x12 / 255)
    static let neutral = Color.white.opacity(0x0F / 255)
    static let neutralBorder = Color.white.opacity(0x29 / 255)

    static let title = Font.system(size: 26, weight: .bold)
    static let heading = Font.system(size: 17, weight: .bold)
    static let body = Font.system(size: 14)
    static let small = Font.system(size: 12)
    static let labelFont = Font.system(size: 11, weight: .bold)
    static let mono = Font.system(size: 12, design: .monospaced)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// A card: 8 pt corners, a 1 pt border.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.cardBorder, lineWidth: 1))
    }
}

/// A card's label: small capitals.
struct Label11: View {
    var text: String

    var body: some View {
        Text(text.uppercased()).font(Theme.labelFont).foregroundStyle(Theme.label).kerning(0.6)
    }
}

/// The primary button: a pill, the accent or neutral.
struct PillButtonStyle: ButtonStyle {
    var accent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(accent ? Theme.onAccent : Theme.text)
            .frame(minWidth: 260, minHeight: 52)
            .padding(.horizontal, 24)
            .background(accent ? Theme.accent : Theme.neutral, in: Capsule())
            .overlay(Capsule().stroke(accent ? .clear : Theme.neutralBorder, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// A text link: the accent, small.
struct LinkButtonStyle: ButtonStyle {
    var color = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Theme.body.weight(.semibold)).foregroundStyle(color)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

enum Format {
    // "0 bytes", not "Zero KB"
    nonisolated(unsafe) private static let counter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .binary
        f.allowsNonnumericFormatting = false
        return f
    }()

    static func bytes(_ n: UInt64) -> String {
        n == 0 ? "0 B" : counter.string(fromByteCount: Int64(clamping: n))
    }

    static func rate(_ bps: Double) -> String {
        bytes(UInt64(max(bps, 0))) + "/s"
    }

    static func uptime(_ s: Int) -> String {
        let h = s / 3600, m = s / 60 % 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}
