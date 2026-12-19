// SPDX-License-Identifier: MPL-2.0
//
// UvpnUI: the look, the Android app's
//
// Dark only.  The flavour's colours (GUI-CONTRACT.md section 5) replace
// uvpn's, set once before the first screen.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import SwiftUI

public enum Theme {
    /// The flavour's colours, #RRGGBB by key.
    nonisolated(unsafe) public static var colours: [String: String] = [:]

    static var background: Color { colour("background", 0x1C1C1C) }
    static var accent: Color { colour("accent", 0x00FF9C) }
    static var text: Color { colour("text", 0xFFFFFF) }
    static var orbOn: Color { colour("orb-on", hex("accent") ?? 0x00FF9C) }
    static var orbOff: Color { colour("orb-off", 0x8A8F98) }
    /// On the accent: dark or white, whichever contrasts more.
    static var onAccent: Color {
        let a = luminance(hex("accent") ?? 0x00FF9C), dark: UInt32 = 0x0B1A13
        return (a + 0.05) / (luminance(dark) + 0.05) >= 1.05 / (a + 0.05) ? Color(hex: dark) : .white
    }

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

    /// How changes move, as on Windows (its gui/motion.h): a number rolls
    /// to a new value, the session fades in, the window's height waits for
    /// what it shows to hold still, then goes there in one move.  None with
    /// Reduce Motion.
    static let roll: Double = 0.4
    static let fade: Double = 0.3
    static let settle: Duration = .milliseconds(200)
    static let resize: Duration = .milliseconds(200)

    /// Sizes: a Mac's small window holds the connected screen with one
    /// server unscrolled; a phone's screen has the room
    #if os(macOS)
    static let orb: CGFloat = 80
    static let pill: CGFloat = 44
    static let top: CGFloat = 16
    static let graph: CGFloat = 48
    static let session: CGFloat = 20
    static let logRoom: CGFloat = 12
    #else
    static let orb: CGFloat = 140
    static let pill: CGFloat = 52
    static let top: CGFloat = 40
    static let graph: CGFloat = 90
    static let session: CGFloat = 28
    static let logRoom: CGFloat = 24
    #endif
}

extension Theme {
    private static func hex(_ key: String) -> UInt32? {
        colours[key].flatMap { UInt32($0.dropFirst(), radix: 16) }
    }

    private static func colour(_ key: String, _ fallback: UInt32) -> Color { Color(hex: hex(key) ?? fallback) }

    /// WCAG's relative luminance.
    private static func luminance(_ c: UInt32) -> Double {
        func lin(_ v: UInt32) -> Double {
            let s = Double(v & 0xFF) / 255
            return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(c >> 16) + 0.7152 * lin(c >> 8) + 0.0722 * lin(c)
    }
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
            .frame(minWidth: 260, minHeight: Theme.pill)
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
