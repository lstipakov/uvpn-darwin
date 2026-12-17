// SPDX-License-Identifier: MPL-2.0
//
// UvpnNet: text from outside, cleaned before it is shown
//
// uvpn's docs/STATUS.md, "Cleaning"; its test/vectors/clean.json are the
// cases.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

public enum Clean {
    /// @bytes as UTF-8, ill-formed sequences replaced, without controls
    /// or invisible characters, cut at @max code points with "…".
    /// @lines keeps line feeds.
    public static func text(_ bytes: some Collection<UInt8>, max: Int, lines: Bool = false) -> String {
        var kept = String.UnicodeScalarView()
        var over = false
        for u in String(decoding: bytes, as: UTF8.self).unicodeScalars {
            let c = u == "\t" ? " " : u
            if dropped(c, lines: lines) { continue }
            if kept.count == max {
                over = true
                break
            }
            kept.append(c)
        }
        if over { kept.append("…") }
        return String(kept)
    }

    public static func text(_ s: String, max: Int, lines: Bool = false) -> String {
        text(Array(s.utf8), max: max, lines: lines)
    }

    private static func dropped(_ u: Unicode.Scalar, lines: Bool) -> Bool {
        switch u.value {
        case 0x0A: !lines
        case 0x00...0x1F, 0x7F...0x9F: true
        case 0x061C, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2069, 0xFEFF: true
        default: false
        }
    }
}
