// SPDX-License-Identifier: MPL-2.0
//
// Test support: credentials, configs, a PacketFlow and ICMP
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Synchronization
import UvpnKit
import UvpnNet

/// The fixtures (test-only credentials) copied into a fresh directory,
/// keys readable by their owner only, with configs written next to them.
struct TestDir {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("uvpnkit-\(UUID().uuidString)")
        let fixtures = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!
        try FileManager.default.copyItem(at: fixtures, to: url)
        for k in ["nodeA.key", "nodeB.key", "tc.key"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                  ofItemAtPath: path(k))
        }
    }

    func path(_ name: String) -> String { url.appendingPathComponent(name).path }

    func fingerprint(_ node: String) throws -> String {
        try String(contentsOfFile: path("node\(node).fp"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A mesh node's config: @node at @addr on udp @port, its <peer> the
    /// other node, dialed at 127.0.0.1:@dial when given.
    func writeConfig(node: String, addr: String, port: Int, peer: String,
                     dial: Int? = nil, key: String? = nil) throws -> String {
        let text = """
            port \(port)
            ifconfig \(addr)
            tls-crypt \(path("tc.key"))
            cert \(path("node\(node).crt"))
            key \(key ?? path("node\(node).key"))
            keepalive 2 10
            reneg-sec 0
            <peer>
            name node-\(peer)
            peer-fingerprint \(try fingerprint(peer))
            \(dial.map { "remote 127.0.0.1 \($0)" } ?? "")
            </peer>

            """
        let p = path("\(node).conf")
        try text.write(toFile: p, atomically: true, encoding: .utf8)
        return p
    }

    func remove() { try? FileManager.default.removeItem(at: url) }
}

/// A PacketFlow a test drives: it injects packets as the system would
/// and sees what the engine writes.  It answers ICMP echo requests to
/// @address itself, as a host's stack would.
final class TestFlow: PacketFlow, @unchecked Sendable {
    private struct State {
        var handler: (@Sendable ([Data]) -> Void)?
        var queued: [Data] = []
        var written: [Data] = []
    }

    let address: [UInt8]
    private let state = Mutex(State())

    init(address: [UInt8]) { self.address = address }

    func readPackets(_ handler: @escaping @Sendable ([Data]) -> Void) {
        let ready: [Data]? = state.withLock { s in
            if s.queued.isEmpty {
                s.handler = handler
                return nil
            }
            defer { s.queued.removeAll() }
            return s.queued
        }
        if let ready { handler(ready) }
    }

    func writePackets(_ packets: [Data]) {
        state.withLock { $0.written += packets }
        let replies = packets.compactMap { ICMP.reply(to: $0, for: address) }
        if !replies.isEmpty { inject(replies) }
    }

    /// Hand @packets to the engine, as the system's next read.
    func inject(_ packets: [Data]) {
        let h: (@Sendable ([Data]) -> Void)? = state.withLock { s in
            guard let h = s.handler else {
                s.queued += packets
                return nil
            }
            s.handler = nil
            return h
        }
        h?(packets)
    }

    var written: [Data] { state.withLock { $0.written } }
}

/// IPv4 ICMP echo, built and read by hand.
enum ICMP {
    static func checksum(_ b: some Collection<UInt8>) -> UInt16 {
        var sum: UInt32 = 0
        var it = b.makeIterator()
        while let hi = it.next() {
            sum += UInt32(hi) << 8 | UInt32(it.next() ?? 0)
        }
        while sum >> 16 != 0 { sum = (sum & 0xffff) + (sum >> 16) }
        return ~UInt16(sum)
    }

    /// An echo request (type 8) or reply (type 0) from @src to @dst.
    static func echo(type: UInt8 = 8, src: [UInt8], dst: [UInt8], id: UInt16 = 0x5555,
                     seq: UInt16, payload: [UInt8] = Array("uvpnkit".utf8)) -> Data {
        var icmp: [UInt8] = [type, 0, 0, 0, UInt8(id >> 8), UInt8(id & 0xff),
                             UInt8(seq >> 8), UInt8(seq & 0xff)] + payload
        let c = checksum(icmp)
        icmp[2] = UInt8(c >> 8)
        icmp[3] = UInt8(c & 0xff)
        let total = 20 + icmp.count
        var ip: [UInt8] = [0x45, 0, UInt8(total >> 8), UInt8(total & 0xff), 0, 0, 0x40, 0,
                           64, 1, 0, 0] + src + dst
        let h = checksum(ip)
        ip[10] = UInt8(h >> 8)
        ip[11] = UInt8(h & 0xff)
        return Data(ip + icmp)
    }

    /// The fields of an IPv4 ICMP echo packet, nil for anything else.
    static func parse(_ p: Data) -> (type: UInt8, src: [UInt8], dst: [UInt8], id: UInt16, seq: UInt16, payload: [UInt8])? {
        let b = [UInt8](p)
        guard b.count >= 28, b[0] >> 4 == 4, b[9] == 1 else { return nil }
        let ihl = Int(b[0] & 0x0f) * 4
        guard b.count >= ihl + 8, b[ihl] == 8 || b[ihl] == 0 else { return nil }
        return (b[ihl], Array(b[12..<16]), Array(b[16..<20]),
                UInt16(b[ihl + 4]) << 8 | UInt16(b[ihl + 5]),
                UInt16(b[ihl + 6]) << 8 | UInt16(b[ihl + 7]), Array(b[(ihl + 8)...]))
    }

    /// The reply to @p when it is an echo request to @address.
    static func reply(to p: Data, for address: [UInt8]) -> Data? {
        guard let e = parse(p), e.type == 8, e.dst == address else { return nil }
        return echo(type: 0, src: address, dst: e.src, id: e.id, seq: e.seq, payload: e.payload)
    }
}

/// Wait for @cond, polling, at most @seconds.
func eventually(_ seconds: Double, _ cond: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if cond() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return cond()
}

/// What the engine reported, collected.
final class Recorder: @unchecked Sendable {
    private let sets = Mutex<[NetSet]>([])
    private let lines = Mutex<[String]>([])

    var events: Engine.Events {
        Engine.Events(apply: { [self] s in
            sets.withLock { $0.append(s) }
            return true
        }, log: { [self] l in lines.withLock { $0.append(l) } })
    }

    var applied: [NetSet] { sets.withLock { $0 } }
    var log: [String] { lines.withLock { $0 } }
}
