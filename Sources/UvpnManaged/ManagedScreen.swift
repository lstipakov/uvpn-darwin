// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: the screen in managed mode, a function of the status
//
// uvpn's docs/GUI-CONTRACT.md section 3; its managed.json vectors are the
// cases.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import UvpnNet

public struct ManagedScreen: Equatable, Sendable {
    /// unreachable, not-set-up, other-user, disconnecting, connected,
    /// connecting, starting, removing, signing-in, ready or signed-out
    public var screen: String
    /// the line's text key (set_up, error.CODE, reason.CODE...); nil for none
    public var line: String?
    /// the provider's text under the line, cleaned; nil for none
    public var under: String?
    /// the buttons' text keys, in order
    public var buttons: [String] = []

    /// A provider's text as shown: multi-line, at most so many code points.
    public static let textMax = 512

    /// The line is a warning: an error's or a reason's.
    public var warning: Bool { line.map { $0.hasPrefix("error.") || $0.hasPrefix("reason.") } ?? false }

    /// The screen of @status (nil: the host cannot be reached), with the
    /// flavour's @texts.
    public static func of(_ status: [String: String]?, texts: [String: String]) -> ManagedScreen {
        guard let s = status else { return ManagedScreen(screen: "unreachable") }
        let managed = s["managed"]
        if managed != "1" && managed != "other" { return ManagedScreen(screen: "not-set-up", line: "not_set_up") }
        if managed == "other" || s["tunnel-owner"] == "other" {
            return ManagedScreen(screen: "other-user", line: "in_use")
        }
        switch s["state"] {
        case "disconnecting": return ManagedScreen(screen: "disconnecting", line: "disconnecting")
        case "connected": return ManagedScreen(screen: "connected", buttons: ["disconnect"])
        case "connecting": return ManagedScreen(screen: "connecting", line: "connecting", buttons: ["disconnect"])
        default: break
        }
        switch s["account"] {
        case "starting":
            return ManagedScreen(screen: "starting", line: "starting")
        case "removing":
            return ManagedScreen(screen: "removing", line: "removing")
        case "signing-in":
            return ManagedScreen(screen: "signing-in", line: "signing_in", under: under(s["account-text"]),
                                 buttons: ["cancel"])
        case "signed-in":
            let line = coded("reason", s["tunnel-reason"], texts)
            return ManagedScreen(screen: "ready", line: line, under: line == nil ? nil : under(s["tunnel-text"]),
                                 buttons: ["connect", "sign_out", "remove_device"])
        default:
            let enrolled = s["account-enrolled"] == "1"
            let error = coded("error", s["account-error"], texts)
            return ManagedScreen(screen: "signed-out", line: error ?? (enrolled ? "signed_out" : "set_up"),
                                 under: error == nil ? nil : under(s["account-text"]),
                                 buttons: enrolled ? ["sign_in", "remove_device"] : ["sign_in"])
        }
    }

    /// reason(code), error(code): the flavour's key for @code, else
    /// error.generic; none for no code, or a key whose text is empty.
    private static func coded(_ kind: String, _ code: String?, _ texts: [String: String]) -> String? {
        guard let code, !code.isEmpty else { return nil }
        let key = texts["\(kind).\(code)"] != nil ? "\(kind).\(code)" : "error.generic"
        return texts[key]?.isEmpty == false ? key : nil
    }

    private static func under(_ text: String?) -> String? {
        guard let text else { return nil }
        let t = Clean.text(text, max: textMax, lines: true)
        return t.isEmpty ? nil : t
    }
}
