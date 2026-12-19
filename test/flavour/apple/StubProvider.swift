// SPDX-License-Identifier: MPL-2.0
//
// The example flavour's provider: a demo of managed mode, for trying the
// screens, not a model of a real provider (uvpn's docs/PROVIDER.md says
// what one does).  The Android app's, in Swift.
//
// It talks to no controller.  Sign in succeeds a moment later, and
// connects: signed in is connected.  Connect after the user's Disconnect
// sends the profile again; nothing else does: a tunnel that went down
// stays down.  Its pretend controller hands out stub.ovpn, a profile the
// developer puts in the flavour's folder.  The session (signed in,
// enrolled) survives a restart of the app: in the store the host gives
// it (link.secrets), where a real provider keeps its keys and tokens.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import StubNative
import Synchronization
import UvpnManaged
import UvpnNet

@objc(StubProvider)
final class StubProvider: NSObject, Provider {
    private struct State {
        var link: ProviderLink?
        var nextID = 1
        /// the sign-in under way: a cancel moves it on
        var signIn = 0
    }

    private let state = Mutex(State())
    private var secrets: (any ProviderSecrets)? { state.withLock { $0.link?.secrets } }
    private static let user = "demo@example.com"
    private static let organisation = "Example"
    private static let signInDelay = 1.0

    private var signedIn: Bool {
        get { flag("signed-in") }
        set { flag("signed-in", newValue) }
    }

    private var enrolled: Bool {
        get { flag("enrolled") }
        set { flag("enrolled", newValue) }
    }

    /// A store that cannot be read is not an empty one: a real provider
    /// says so (an account error) rather than sign in or enrol over its
    /// keys.  The stub only logs it.
    private func flag(_ name: String) -> Bool {
        do {
            return try secrets?.get(name) != nil
        } catch {
            log("the session cannot be read: \(error)")
            return false
        }
    }

    private func flag(_ name: String, _ on: Bool) {
        _ = on ? secrets?.put(name, Data([1])) : secrets?.delete(name)
    }

    func start(link: ProviderLink) {
        state.withLock { $0.link = link }
        log("native code: \(String(cString: stub_openssl()))")
        account(signedIn ? "signed-in" : "signed-out")
    }

    func receive(_ msg: Message) {
        if msg["status"] == "error" {
            log("the host refused request \(msg["id"] ?? ""): \(msg["message"] ?? "")")
        } else if msg["ev"] == "user" {
            user(msg["action"])
        }
    }

    private func user(_ action: String?) {
        switch action {
        case "sign-in":
            account("signing-in", message: "Pretending to sign in…")
            let n = state.withLock { s in
                s.signIn += 1
                return s.signIn
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.signInDelay) { [self] in
                // not cancelled since
                guard state.withLock({ $0.signIn == n }) else { return }
                signedIn = true
                enrolled = true
                log("signed in")
                account("signed-in")
                tunnelUp()
            }
        case "cancel":
            state.withLock { $0.signIn += 1 }
            account("signed-out", error: "cancelled")
        case "connect":
            tunnelUp()
        case "sign-out":
            signedIn = false
            account("signed-out")
        case "remove-device":
            signedIn = false
            account("removing")
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.signInDelay) { [self] in
                enrolled = false
                log("device removed")
                account("signed-out")
            }
        default:
            // disconnect: the host stopped the tunnel; it stays down
            break
        }
    }

    private func tunnelUp() {
        // managed mode imports none: the developer's, built in
        guard let url = Bundle.main.url(forResource: "stub", withExtension: "ovpn"),
              let profile = try? Data(contentsOf: url) else {
            return log("no profile: put one as stub.ovpn in the flavour's folder (docs/MAC.md)")
        }
        send(.request("tunnel-up", id: id(), body: profile))
    }

    private func account(_ state: String, message: String? = nil, error: String? = nil) {
        send(.request("account-set", id: id(), [
            ("state", state),
            ("enrolled", enrolled ? "1" : "0"),
            ("user", state == "signed-in" ? Self.user : nil),
            ("organisation", Self.organisation),
            ("message", message),
            ("error", error),
        ]))
    }

    private func log(_ text: String) { send(.request("log", id: id(), [("text", text)])) }

    private func id() -> String {
        state.withLock { s in
            defer { s.nextID += 1 }
            return String(s.nextID)
        }
    }

    private func send(_ msg: Message) { state.withLock { $0.link }?.send(msg) }
}
