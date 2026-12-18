// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: the flavour, a build's branding and mode
//
// uvpn's docs/GUI-CONTRACT.md section 5; its flavour.json vectors are the
// cases.  Read from the app's bundle, where the build put it.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation

public struct Flavour: Equatable, Sendable {
    public var id: String
    public var product: String
    public var managed: Bool
    /// file names in the flavour's folder; nil: uvpn's own (vanilla only)
    public var logo: String?
    public var icon: String?
    /// the ones set, of accent, background, text, orb-on, orb-off: #RRGGBB
    public var colours: [String: String]
    /// every text key, error.CODE and reason.CODE flat, defaults filled in
    public var texts: [String: String]
    public var support: String?

    /// A flavour file refused: the key at fault, and why.
    public struct Refused: Error, Equatable, CustomStringConvertible {
        public var key: String
        public var why: String
        public var description: String { "\(key): \(why)" }
    }

    /// uvpn's own: vanilla, its look.
    public static let uvpn = Flavour(id: "uvpn", product: "uvpn", managed: false, logo: nil, icon: nil,
                                     colours: [:], texts: defaultTexts, support: nil)

    /// The English defaults, and every text key a flavour may set.
    public static let defaultTexts: [String: String] = [
        "sign_in": "Sign in",
        "sign_out": "Sign out",
        "remove_device": "Remove this device",
        "remove_confirm": "Remove this device? It will need to be set up again the next time you sign in.",
        "remove_confirm_ok": "Remove",
        "removing": "Removing this device…",
        "set_up": "Sign in to set up this device.",
        "signed_out": "Signed out.",
        "connect": "Connect",
        "disconnect": "Disconnect",
        "cancel": "Cancel",
        "signing_in": "Signing in…",
        "connecting": "Connecting…",
        "disconnecting": "Disconnecting…",
        "in_use": "In use by another user",
        "not_set_up": "This app is not set up on this computer. Ask your administrator.",
        "starting": "Starting…",
        "error.generic": "Something went wrong.",
        "error.network": "Cannot reach the server. Check your connection.",
        "error.denied": "The sign-in was refused.",
        "error.revoked": "This device was removed. Sign in again.",
        "error.device": "This device was not accepted.",
        "error.timeout": "There was no answer. Try again.",
        "error.server": "The server failed. Try again later.",
        "error.cancelled": "",
        "reason.user": "",
        "reason.signed-out": "Signed out.",
        "reason.error": "The connection stopped because of an error.",
        "reason.suspended": "Your organisation has paused your access.",
        "reason.posture": "This device does not meet your organisation's requirements.",
    ]

    static let colourKeys = ["accent", "background", "text", "orb-on", "orb-off"]

    /// The flavour in the file @data.
    public static func load(_ data: Data) throws(Refused) -> Flavour {
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            throw Refused(key: "flavour.json", why: "not JSON")
        }
        return try check(json)
    }

    /// The values a GUI takes from the parsed flavour file @f.
    public static func check(_ f: Any) throws(Refused) -> Flavour {
        guard let f = f as? [String: Any] else { throw Refused(key: "format", why: "not an object") }
        guard let format = number(f["format"]), format == 1 else { throw Refused(key: "format", why: "not 1") }
        guard let id = f["id"] as? String, matches(id, #"[a-z0-9-]{1,32}"#) else {
            throw Refused(key: "id", why: "not [a-z0-9-]{1,32}")
        }
        let product = try text(f["product"], "product", 1...32)
        let mode = f["mode"].map { $0 as? String ?? "" } ?? "vanilla"
        guard mode == "vanilla" || mode == "managed" else {
            throw Refused(key: "mode", why: "not vanilla or managed")
        }
        let managed = mode == "managed"

        let assets = try object(f["assets"], "assets")
        var got: [String: String] = [:]
        for k in ["logo", "icon"] {
            guard let v = assets[k] else {
                if managed { throw Refused(key: "assets.\(k)", why: "required in managed mode") }
                continue
            }
            guard let name = v as? String, matches(name, #"[A-Za-z0-9_-][A-Za-z0-9._-]*\.(svg|png)"#) else {
                throw Refused(key: "assets.\(k)", why: "not a .svg or .png file name in the flavour's folder")
            }
            got[k] = name
        }

        let colours = try object(f["colours"], "colours")
        var cols: [String: String] = [:]
        for k in colourKeys {
            guard let v = colours[k] else { continue }
            guard let c = v as? String, matches(c, #"#[0-9A-Fa-f]{6}"#) else {
                throw Refused(key: "colours.\(k)", why: "not #RRGGBB")
            }
            cols[k] = c
        }

        var flat: [(String, Any)] = []
        for (k, v) in try object(f["texts"], "texts") {
            if k == "error" || k == "reason" {
                for (c, t) in try object(v, "texts.\(k)") { flat.append(("\(k).\(c)", t)) }
            } else {
                flat.append((k, v))
            }
        }
        var texts = defaultTexts
        // the order a refusal names: the file's, as JSON objects have none
        for (k, v) in flat.sorted(by: { $0.0 < $1.0 }) {
            // a key of a later contract
            guard defaultTexts[k] != nil || matches(k, #"(error|reason)\.[a-z0-9-]{1,32}"#) else { continue }
            let t = try text(v, "texts.\(k)", 1...128)
            if t.contains("{") || t.contains("}") {
                throw Refused(key: "texts.\(k)", why: "a placeholder: texts have none")
            }
            texts[k] = t
        }

        var support: String?
        if let s = f["support"] {
            guard let s = s as? String, s.lowercased().hasPrefix("https://"),
                  let host = URL(string: s)?.host(), !host.isEmpty else {
                throw Refused(key: "support", why: "not https:// with a host name")
            }
            support = s
        }
        return Flavour(id: id, product: product, managed: managed, logo: got["logo"], icon: got["icon"],
                       colours: cols, texts: texts, support: support)
    }

    /// The text of @key, "" for none.
    public func text(_ key: String) -> String { texts[key] ?? "" }

    // MARK: the rules

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: "^" + pattern + "$", options: .regularExpression) != nil
    }

    /// A JSON number that is not a boolean.
    private static func number(_ v: Any?) -> Double? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.doubleValue
    }

    private static func object(_ v: Any?, _ key: String) throws(Refused) -> [String: Any] {
        guard let v else { return [:] }
        guard let o = v as? [String: Any] else { throw Refused(key: key, why: "not an object") }
        return o
    }

    /// One line of @range characters, once controls and the marks that
    /// reorder or hide text are dropped.
    private static func text(_ v: Any?, _ key: String, _ range: ClosedRange<Int>) throws(Refused) -> String {
        guard let s = v as? String else { throw Refused(key: key, why: "not a string") }
        if s.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) {
            throw Refused(key: key, why: "more than one line")
        }
        let kept = s.unicodeScalars.filter { !dropped($0) || $0 == "\t" }.count
        guard range.contains(kept) else { throw Refused(key: key, why: "\(kept) characters, not \(range)") }
        return s
    }

    private static func dropped(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x00...0x1F, 0x7F...0x9F, 0x061C, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2069, 0xFEFF: true
        default: false
        }
    }
}
