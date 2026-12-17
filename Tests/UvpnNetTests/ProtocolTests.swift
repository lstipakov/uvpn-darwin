// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Testing
@testable import UvpnNet

@Suite struct PeerVectors {
    @Test func peer() throws {
        let cases = try vectors("peer.json")
        #expect(cases.count > 10)
        for c in cases {
            let p = PeerStatus(line: c["line"] as! String)
            let e = c["expect"] as! [String: Any]
            let name = c["name"] as! String
            #expect(p.name == e["name"] as? String ?? "", "\(name)")
            #expect(p.kind == e["kind"] as? String ?? "", "\(name)")
            #expect(p.state == e["state"] as? String ?? "", "\(name)")
            #expect(p.remote == e["remote"] as? String ?? "", "\(name)")
            #expect(p.proto == e["proto"] as? String ?? "", "\(name)")
            #expect(p.addr == e["addr"] as? String ?? "", "\(name)")
            #expect(p.vpn4 == e["vpn4"] as? String ?? "", "\(name)")
            #expect(p.vpn6 == e["vpn6"] as? String ?? "", "\(name)")
            #expect(p.rx == (e["rx"] as? Int).map(UInt64.init) ?? 0, "\(name)")
            #expect(p.tx == (e["tx"] as? Int).map(UInt64.init) ?? 0, "\(name)")
            #expect(p.statsAge == e["stats_age"] as? Int, "\(name)")
            #expect(p.uptime == e["uptime"] as? Int, "\(name)")
            #expect(p.redirect == e["redirect"] as? Bool ?? false, "\(name)")
            #expect(p.dns == e["dns"] as? [String] ?? [], "\(name)")
            #expect(p.domains == e["domains"] as? [String] ?? [], "\(name)")
            #expect(p.routes == e["routes"] as? [String] ?? [], "\(name)")
            #expect(p.retry == e["retry"] as? Int, "\(name)")
            // every key of expect is checked above
            let known: Set = ["name", "kind", "state", "remote", "proto", "addr", "vpn4", "vpn6", "rx", "tx",
                              "stats_age", "uptime", "redirect", "dns", "domains", "routes", "retry"]
            #expect(Set(e.keys).isSubset(of: known), "\(name): \(e.keys)")
        }
    }
}

@Suite struct Messages {
    @Test func roundTrip() throws {
        var m = Message([("ok", "1"), ("peer", "a state=up"), ("peer", "b state=down")],
                        body: Data("line 1\nline 2\n".utf8))
        m.add("note", "two\r\nlines")
        let back = try Message(data: m.data)
        #expect(back["ok"] == "1")
        #expect(back.all("peer") == ["a state=up", "b state=down"])
        #expect(back["note"] == "twolines")
        #expect(String(decoding: back.body, as: UTF8.self) == "line 1\nline 2\n")
    }

    @Test func lineWithoutEqualsIgnored() throws {
        let m = try Message(data: Data("ok=1\njunk\nerror=a=b\n".utf8))
        #expect(m.fields.map(\.key) == ["ok", "error"])
        #expect(m["error"] == "a=b")
    }

    @Test func tooBig() {
        #expect(throws: ProtocolError.self) {
            try Message(data: Data(count: Message.maxSize + 1))
        }
    }

    @Test func requests() throws {
        for r: Request in [.hello, .status, .disconnect, .crResponse("123 456"),
                           .log(since: 7, wait: nil), .log(since: 0, wait: 5000)] {
            #expect(try Request(Message(data: r.message.data)) == r)
        }
        #expect(throws: ProtocolError("unknown command: connect")) {
            try Request(Message([("cmd", "connect"), ("name", "x")]))
        }
        #expect(throws: ProtocolError("log: no since")) {
            try Request(Message([("cmd", "log"), ("since", "-1")]))
        }
    }
}

@Suite struct StatusFields {
    @Test func hostToApp() throws {
        var s = SessionStatus()
        s.state = .connected
        s.active = "work"
        s.profiles = ["home", "work"]
        s.uptime = 42
        s.dnsBlock = true
        var p = PeerStatus()
        p.name = "lab"
        p.kind = "server"
        p.state = "up"
        p.remote = "lab.example:1194"
        p.proto = "udp"
        p.rx = 10
        p.dns = ["10.8.0.53"]
        p.domains = ["lab.example"]
        p.redirect = true
        s.peers = [p]
        s.auth = AuthPrompt(seq: 3, name: "lab", peer: "lab", kind: .challenge("PIN?", echo: true))
        #expect(SessionStatus(try Message(data: s.message.data)) == s)
    }

    @Test func authURL() {
        let m = Message([("ok", "1"), ("auth", "1"), ("auth-name", "x"), ("auth-url", "HTTPS://sso.example/")])
        #expect(SessionStatus(m).auth?.openableURL == URL(string: "HTTPS://sso.example/"))
        let plain = Message([("auth", "2"), ("auth-url", "http://sso.example/")])
        #expect(SessionStatus(plain).auth != nil)
        #expect(SessionStatus(plain).auth?.openableURL == nil)
    }

    @Test func authNeedsURLOrChallenge() {
        #expect(SessionStatus(Message([("auth", "1"), ("auth-name", "x")])).auth == nil)
        #expect(SessionStatus(Message([("auth", "x"), ("auth-url", "https://a/")])).auth == nil)
    }

    @Test func unknownStateIsDisconnected() {
        #expect(SessionStatus(Message([("state", "sideways")])).state == .disconnected)
    }
}
