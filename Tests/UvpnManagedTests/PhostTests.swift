// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Testing
import UvpnNet
@testable import UvpnManaged

private func request(_ op: String, _ id: String, _ fields: [(String, String)] = [], body: String = "") -> Data {
    Message([("op", op), ("id", id)] + fields, body: Data(body.utf8)).data
}

private func message(_ d: Data) -> Message { (try? Message(data: d)) ?? Message() }

// phost's own tests are uvpn's; these check that its buffers cross whole
@Suite struct PhostBinding {
    let down = Phost.Tunnel(.down, .nobody)

    @Test func accountAndStatus() {
        let p = Phost()
        #expect(p.status(now: 1)["account"] == "starting")
        let r = p.request(request("account-set", "1", [("state", "signed-in"), ("user", "ann"),
                                                         ("enrolled", "1")]),
                          tunnel: down, profileError: nil, now: 2)
        #expect(message(r.text)["status"] == "ok")
        #expect(message(r.text)["id"] == "1")
        let s = p.status(now: 3)
        #expect(s["managed"] == "1")
        #expect(s["account"] == "signed-in")
        #expect(s["account-user"] == "ann")
        #expect(s["account-enrolled"] == "1")
    }

    @Test func tunnelUpCarriesTheProfile() {
        let p = Phost()
        let profile = "client\nremote a.example 1194\n"
        let r = p.request(request("tunnel-up", "7", body: profile), tunnel: down, profileError: nil, now: 1)
        #expect(r.action == .start(Data(profile.utf8)))
        // refused by the platform's check: not started, and why for the GUI
        let bad = p.request(request("tunnel-up", "8", body: profile), tunnel: down,
                            profileError: "it holds tun-fd", now: 2)
        #expect(bad.action == .none)
        #expect(message(bad.text)["errno"] == "EINVAL")
    }

    @Test func disconnectHoldsTheProviderBack() {
        let p = Phost()
        _ = p.request(request("account-set", "1", [("state", "signed-in")]), tunnel: down, profileError: nil, now: 1)
        let mine = Phost.Tunnel(.up, .provider)
        let r = p.press("disconnect", tunnel: mine, now: 2)
        #expect(r.action == .stop)
        #expect(message(r.event)["ev"] == "user")
        #expect(message(r.event)["action"] == "disconnect")
        let up = p.request(request("tunnel-up", "2", body: "x\n"), tunnel: down, profileError: nil, now: 3)
        #expect(up.action == .none)
        #expect(message(up.text)["errno"] == "EPERM")
        // the user's Connect clears it
        #expect(p.press("connect", tunnel: down, now: 4).action == .none)
        let again = p.request(request("tunnel-up", "3", body: "x\n"), tunnel: down, profileError: nil, now: 5)
        #expect(again.action == .start(Data("x\n".utf8)))
    }

    @Test func eventsAndTimeouts() {
        let p = Phost()
        let ev = message(Phost.eventTunnel(.init(.connecting, .provider)))
        #expect(ev["ev"] == "tunnel")
        #expect(ev["state"] == "connecting")
        #expect(ev["owner"] == "self")
        _ = p.request(request("account-set", "1", [("state", "signed-out")]), tunnel: down, profileError: nil, now: 1)
        #expect(p.press("sign-in", tunnel: down, now: 10).action == .none)
        #expect(p.tick(now: 11).isEmpty)
        // no word for 2 minutes: signed out with a timeout, and the provider told to stop
        let out = p.tick(now: 10 + 2 * 60 * 1000 + 1).map(message)
        #expect(out.contains { $0["ev"] == "user" && $0["action"] == "cancel" })
        #expect(p.status(now: 200_000)["account-error"] == "timeout")
    }

    @Test func failureReason() {
        let p = Phost()
        // until the provider is heard from, the account is all there is
        _ = p.request(request("account-set", "1", [("state", "signed-in")]), tunnel: down, profileError: nil, now: 1)
        let ev = message(p.tunnelFailed(.init(.down, .nobody), why: "the engine refused the profile"))
        #expect(ev["ev"] == "tunnel")
        #expect(ev["error"] == "the engine refused the profile")
        #expect(p.status(now: 1)["tunnel-reason"] == "error")
        p.tunnelUp()
        #expect(p.status(now: 2)["tunnel-reason"] == nil)
    }
}
