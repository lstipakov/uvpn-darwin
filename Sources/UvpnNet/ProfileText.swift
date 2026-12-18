// SPDX-License-Identifier: MPL-2.0
//
// UvpnNet: what a profile may not hold in the apps
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation

public enum ProfileText {
    /// The largest profile kept.
    public static let maxSize = 1 << 20

    /// `tun-fd N` would make the engine adopt any descriptor of the
    /// tunnel's process, `config PATH` include another file.
    static let unsafe: Set<String> = ["tun-fd", "config"]

    /// @text with its CRs and each unsafe directive the engine would apply
    /// blanked (its line kept, empty, so line numbers stay), and those
    /// dropped.  An inline block's content is data and stays.
    public static func dropUnsafe(_ text: Data) -> (text: Data, dropped: [String]) {
        var b = [UInt8](text)
        // the engine drops every CR before it parses: "tun\r-fd" is tun-fd
        b.removeAll { $0 == 0x0D }
        var dropped: [String] = []
        // blanking a line cannot change how the text before it parses;
        // parse again until nothing is left to drop, all the same
        while true {
            let bad = parse(b).directives.filter { unsafe.contains($0.name) }
            if bad.isEmpty { return (Data(b), dropped) }
            for d in bad.reversed() { b.removeSubrange(d.line) }
            dropped += bad.map(\.name)
        }
    }

    /// @text prompts for a username and password when it connects: a bare
    /// auth-user-pass, and no inline block of them.
    public static func promptsForCredentials(_ text: Data) -> Bool {
        let p = parse([UInt8](text).filter { $0 != 0x0D })
        return p.directives.contains { $0.name == "auth-user-pass" && $0.words == 1 }
            && !p.blocks.contains("auth-user-pass")
    }

    private struct Directive {
        var line: Range<Int>
        var name: String
        var words: Int
    }

    private static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || (0x09...0x0D).contains(c) }

    /// The top-level directives and the inline blocks' tags, as uvpn's
    /// config reader sees them: comments skipped, "<tag>" blocks skipped up
    /// to "</tag>" at a line's start, and nothing after where the reader
    /// would fail.
    private static func parse(_ b: [UInt8]) -> (directives: [Directive], blocks: [String]) {
        var out: [Directive] = []
        var blocks: [String] = []
        let n = b.count
        var p = 0
        while p < n {
            let start = p
            let end = b[p...].firstIndex(of: 0x0A) ?? n
            p = end < n ? end + 1 : n
            var s = start, e = end
            while s < e && isSpace(b[s]) { s += 1 }
            while e > s && isSpace(b[e - 1]) { e -= 1 }
            if s == e || b[s] == UInt8(ascii: "#") || b[s] == UInt8(ascii: ";") { continue }
            if e - s >= 2 && b[s] == UInt8(ascii: "<") && b[s + 1] != UInt8(ascii: "/") && b[e - 1] == UInt8(ascii: ">") {
                let tag = b[(s + 1)..<(e - 1)]
                if tag.count >= 32 { break }
                let closing = Array("</".utf8) + tag + [UInt8(ascii: ">")]
                var q = p
                var close: Int?
                while let f = find(closing, in: b, from: q) {
                    if f == p || b[f - 1] == 0x0A {
                        close = f
                        break
                    }
                    q = f + 1
                }
                guard let close else { break }
                blocks.append(String(decoding: tag, as: UTF8.self))
                p = close + closing.count
                if p < n && b[p] == 0x0A { p += 1 }
                continue
            }
            let words = b[s..<e].split(whereSeparator: { $0 == 0x20 || $0 == 0x09 })
            out.append(Directive(line: start..<end, name: String(decoding: words[0], as: UTF8.self),
                                 words: words.count))
        }
        return (out, blocks)
    }

    private static func find(_ needle: [UInt8], in b: [UInt8], from: Int) -> Int? {
        guard needle.count <= b.count else { return nil }
        var i = from
        while i + needle.count <= b.count {
            if b[i] == needle[0] && b[i..<(i + needle.count)].elementsEqual(needle) { return i }
            i += 1
        }
        return nil
    }
}
