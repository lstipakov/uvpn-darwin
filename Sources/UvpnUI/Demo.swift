// SPDX-License-Identifier: MPL-2.0
//
// UvpnUI: sample sessions, for screenshots where no tunnel runs
//
// Debug builds only.  Launched with "-demo PHASE", the app shows PHASE
// (connecting, signin, signin-web, connected, mesh, disconnecting, log)
// instead of asking the tunnel.  A managed flavour's screens are m-PHASE
// (signed-out, signing-in, ready, connecting, connected, failed,
// removing), instead of asking its provider.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

#if DEBUG
import Foundation
import UvpnNet

enum Demo {
    static var phase: String? { UserDefaults.standard.string(forKey: "demo") }

    private static func peer(_ name: String, kind: String, state: String, remote: String = "",
                             vpn4: String = "", vpn6: String = "", redirect: Bool = false,
                             routes: [String] = [], dns: [String] = [], retry: Int? = nil) -> PeerStatus {
        var p = PeerStatus()
        (p.name, p.kind, p.state, p.remote, p.vpn4, p.vpn6) = (name, kind, state, remote, vpn4, vpn6)
        (p.redirect, p.routes, p.dns, p.retry) = (redirect, routes, dns, retry)
        if state == "up" { (p.proto, p.uptime) = (remote.isEmpty ? "" : "udp", 754) }
        return p
    }

    /// The provider's status in m-PHASE, nil in any other phase.
    static var managed: [String: String]? {
        guard let phase, phase.hasPrefix("m-") else { return nil }
        var s = ["managed": "1", "account": "signed-in", "account-enrolled": "1",
                 "account-user": "demo@example.com", "account-org": "Example",
                 "state": "disconnected", "tunnel-owner": "none"]
        switch phase.dropFirst(2) {
        case "signed-out":
            s["account"] = "signed-out"
            s["account-enrolled"] = "0"
            s["account-user"] = nil
        case "signing-in":
            s["account"] = "signing-in"
            s["account-text"] = "Approve the sign-in on your phone."
        case "connecting":
            (s["state"], s["tunnel-owner"]) = ("connecting", "self")
        case "connected":
            (s["state"], s["tunnel-owner"]) = ("connected", "self")
        case "failed":
            s["tunnel-reason"] = "error"
            s["tunnel-text"] = "The server refused the connection."
        case "removing":
            s["account"] = "removing"
        default:
            break
        }
        return s
    }

    static func session(_ phase: String) -> SessionStatus {
        let phase = phase.hasPrefix("m-") ? String(phase.dropFirst(2)) : phase
        var s = SessionStatus()
        s.active = "work"
        s.profiles = ["home", "work"]
        let server = peer("vpn.example.com", kind: "server", state: "up", remote: "198.51.100.7:1194",
                          vpn4: "10.8.0.6", vpn6: "fd00:8::6", redirect: true, dns: ["10.8.0.1"])
        switch phase {
        case "connecting":
            s.state = .connecting
            s.peers = [peer("vpn.example.com", kind: "server", state: "connecting", remote: "198.51.100.7:1194")]
        case "signin":
            s.state = .connecting
            s.peers = [peer("vpn.example.com", kind: "server", state: "connecting", remote: "198.51.100.7:1194")]
            s.auth = AuthPrompt(seq: 1, name: "work", peer: "vpn.example.com",
                                kind: .challenge("Enter the code from your authenticator app", echo: true))
        case "signin-web":
            s.state = .connecting
            s.peers = [peer("vpn.example.com", kind: "server", state: "connecting", remote: "198.51.100.7:1194")]
            s.auth = AuthPrompt(seq: 1, name: "work", peer: "vpn.example.com",
                                kind: .url("https://login.example.com/device?code=4F7Q"))
        case "disconnecting":
            s.state = .disconnecting
        case "mesh":
            s.state = .connected
            s.uptime = 754
            s.active = "office mesh"
            s.peers = [
                server,
                peer("lab", kind: "mesh", state: "up", remote: "203.0.113.20:51000", vpn4: "10.9.0.2",
                     routes: ["192.168.50.0/24"]),
                peer("nas", kind: "mesh", state: "up", remote: "203.0.113.31:51000", vpn4: "10.9.0.3"),
                peer("laptop", kind: "mesh", state: "connecting", remote: "203.0.113.44:51000"),
                peer("printer", kind: "mesh", state: "down", retry: 12),
            ]
        default:
            s.state = .connected
            s.uptime = 754
            s.peers = [server]
        }
        return s
    }

    /// A minute of traffic up to @s, its counters growing as a busy link's.
    static func traffic(_ s: SessionStatus) -> (SessionStatus, Traffic) {
        var t = Traffic()
        var s = s
        for i in 0...Traffic.historyLength {
            for (k, p) in s.peers.enumerated() where p.state == "up" {
                let w = Double(k + 1)
                let rx = 900_000 + 700_000 * sin(Double(i) / 6 + w) + Double(i % 7) * 60_000
                let tx = 160_000 + 120_000 * cos(Double(i) / 5 + w)
                s.peers[k].rx += UInt64(max(rx, 0) / w)
                s.peers[k].tx += UInt64(max(tx, 0) / w)
            }
            t.update(s, at: Double(i))
        }
        return (s, t)
    }

    static let log = [
        "uvpn: starting, profile work",
        "vpn.example.com: resolving vpn.example.com",
        "vpn.example.com: connecting to 198.51.100.7:1194 (udp)",
        "vpn.example.com: TLS 1.3, X25519MLKEM768, TLS_AES_256_GCM_SHA384",
        "vpn.example.com: peer verified: CN=vpn.example.com",
        "vpn.example.com: pushed 10.8.0.6/24 fd00:8::6/64, redirect-gateway, dns 10.8.0.1",
        "netset: committed: 2 addresses, 2 routes, dns 10.8.0.1",
        "vpn.example.com: up, data channel AES-256-GCM",
    ]
}
#endif
