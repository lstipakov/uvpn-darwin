// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: the macOS agent: its names, its protocol, whom it trusts
//
// On macOS a flavour's provider may run in an agent (apple.agent): a
// launchd agent of the user's that the app registers hosts it and drives
// the managed tunnel (SCTunnel), and serves the app (AgentServer); the app
// shows the agent's status and passes on the user's presses (AgentClient).
// They meet over XPC: the agent's Mach service, named after the app group
// (a sandboxed app may reach only such names), in the user's launchd
// domain.  Each side checks the other's code signature: our team's, the
// other's identifier.  docs/MAC.md has the picture.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

#if os(macOS)
import Foundation
import Security
import UvpnNet

/// The agent, as the app calls it.
@objc public protocol AgentService {
    /// The client's first call: the fields now (empty while the provider
    /// starts), and the log so far.  Until it, nothing is sent to it.
    func hello(_ reply: @escaping @Sendable ([String: String], [String]) -> Void)
    func press(_ action: String)
}

/// The app, as the agent calls it.
@objc public protocol AgentEvents {
    func changed(_ fields: [String: String])
    func logged(_ lines: [String])
}

public enum Agent {
    /// The agent's Mach service: the app group's name, ".agent".
    public static var service: String { ProfileStore.appGroup + ".agent" }

    /// In the agent: the app it serves, from its own signature (its
    /// identifier, less ".agent"), never from the bundle around it, which
    /// anyone may copy the agent into.  nil if unsigned, or not an
    /// agent's.
    public static var appOfAgent: String? {
        guard let me = signature.identifier, me.hasSuffix(".agent") else { return nil }
        let app = String(me.dropLast(".agent".count))
        return isIdentifier(app) ? app : nil
    }

    /// A bundle identifier's characters only: nothing a code requirement
    /// or a keychain query would read as more than a name.
    static func isIdentifier(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.allSatisfy { c in
            (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a) || c == 0x2e || c == 0x2d
        }
    }

    /// The agent's code signing identifier, and launchd label: the app's,
    /// ".agent".
    public static func identifier(app: String) -> String { app + ".agent" }

    /// The launchd property list the app registers (Contents/Library/
    /// LaunchAgents).
    public static func plist(app: String) -> String { identifier(app: app) + ".plist" }

    /// The flavour's provider runs in the agent, not the app
    /// (apple.agent in flavour.json).
    public static var enabled: Bool {
        guard let url = Bundle.main.url(forResource: "flavour", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return (json["apple"] as? [String: Any])?["agent"] as? Bool == true
    }

    // MARK: whom it trusts

    /// What a peer must be.
    enum Peer: Equatable {
        /// signed as this code requirement says
        case signed(String)
        /// anyone: a debug build without a team (unsigned, ad hoc)
        case anyone
        /// no one: a release build without a team
        case nobody
    }

    /// The peer whose code signing identifier is @identifier, for a
    /// program of @team (nil: unsigned, or ad hoc).  "anchor apple
    /// generic" is Apple's development and Developer ID certificates; a
    /// Mac App Store build is signed by Apple's, and will need its own.
    static func peer(_ identifier: String, team: String? = team) -> Peer {
        guard isIdentifier(identifier), team.map(isIdentifier) != false else { return .nobody }
        guard let team else {
            #if DEBUG
            return .anyone
            #else
            return .nobody
            #endif
        }
        return .signed("anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
                       + " and identifier \"\(identifier)\"")
    }

    /// Hold @c to the peer @identifier, before it is resumed: false if no
    /// peer may be.
    static func secure(_ c: NSXPCConnection, peer identifier: String) -> Bool {
        switch peer(identifier) {
        case .signed(let r):
            c.setCodeSigningRequirement(r)
            return true
        case .anyone: return true
        case .nobody: return false
        }
    }

    /// This program's team, from its own signature; nil if unsigned or ad
    /// hoc.
    static var team: String? { signature.team }

    /// This program's own signature: its identifier and team.
    private static let signature: (identifier: String?, team: String?) = {
        var code: SecCode?
        var stat: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &stat) == errSecSuccess, let stat,
              SecCodeCopySigningInformation(stat, SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &info) == errSecSuccess,
              let info = info as? [String: Any] else { return (nil, nil) }
        return (info[kSecCodeInfoIdentifier as String] as? String,
                info[kSecCodeInfoTeamIdentifier as String] as? String)
    }()
}
#endif
