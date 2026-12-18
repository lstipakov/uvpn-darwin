// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: uvpn's phost, the rules a provider's host holds it to
//
// uvpn's docs/PROVIDER.md.  The rules are phost's, the same in every
// client; this only carries its buffers to Swift.  No disk reads: a
// provider's disk-encryption is answered ENOTSUP.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import CPhost
import Foundation
import UvpnNet

/// One provider's state.  Not thread-safe: its owner is its lock.
public final class Phost {
    public enum State: Sendable { case down, connecting, up }
    public enum Owner: Sendable {
        case nobody
        /// the provider's own managed tunnel
        case provider
        /// any other, one connected by hand included
        case other
    }

    /// The tunnel as the platform sees it.  One on its way down is down.
    public struct Tunnel: Equatable, Sendable {
        public var state: State
        public var owner: Owner
        /// the platform is starting one for the provider
        public var starting: Bool

        public init(_ state: State, _ owner: Owner, starting: Bool = false) {
            (self.state, self.owner, self.starting) = (state, owner, starting)
        }

        var c: ph_tunnel {
            let s: ph_state = switch state {
            case .down: PH_DOWN
            case .connecting: PH_CONNECTING
            case .up: PH_UP
            }
            let o: ph_owner = switch owner {
            case .nobody: PH_NOBODY
            case .provider: PH_SELF
            case .other: PH_OTHER
            }
            return ph_tunnel(state: s, owner: o, starting: starting ? 1 : 0)
        }
    }

    public enum Action: Equatable, Sendable {
        case none
        /// start the managed tunnel with the profile, or replace it
        case start(Data)
        /// stop it, and any start not made yet
        case stop
    }

    public struct Reply: Equatable, Sendable {
        /// to the requester: the provider, or for a press the GUI
        public var text: Data
        /// for a press: to the provider, if not empty
        public var event: Data
        public var action: Action
        /// the provider's line for the log, if any
        public var log: String
    }

    private var host = ph_host()

    public init() { ph_init(&host) }

    /// The provider (re)started.  The user's hold stays.
    public func restarted() { ph_restarted(&host) }

    /// The provider's request @msg.  @profileError: why a tunnel-up's
    /// profile cannot run, nil if it can.  @now: a monotonic clock, in ms.
    public func request(_ msg: Data, tunnel: Tunnel, profileError: String?, now: UInt64) -> Reply {
        var t = tunnel.c
        var r = ph_reply()
        // NUL-ended, and kept while the reply's profile points into it
        let bytes = [CChar](unsafeUninitializedCapacity: msg.count + 1) { b, n in
            _ = msg.withUnsafeBytes { memcpy(b.baseAddress!, $0.baseAddress!, msg.count) }
            b[msg.count] = 0
            n = msg.count + 1
        }
        return bytes.withUnsafeBufferPointer { m in
            if let profileError {
                profileError.withCString { ph_request(&host, m.baseAddress, msg.count, &t, $0, now, &r) }
            } else {
                ph_request(&host, m.baseAddress, msg.count, &t, nil, now, &r)
            }
            return Self.reply(&r)
        }
    }

    /// The user pressed @action: sign-in, cancel, connect, disconnect,
    /// sign-out or remove-device.  For disconnect @tunnel is the one the
    /// platform stopped for the user.
    public func press(_ action: String, tunnel: Tunnel, now: UInt64) -> Reply {
        var t = tunnel.c
        var r = ph_reply()
        action.withCString { ph_press(&host, $0, &t, now, &r) }
        return Self.reply(&r)
    }

    /// The managed tunnel failed (a start, or it ended by itself): why, for
    /// the GUI.  The event for the provider.
    public func tunnelFailed(_ tunnel: Tunnel, why: String) -> Data {
        var t = tunnel.c
        return Self.out(Int(PH_MSG_MAX)) { o in why.withCString { ph_tunnel_failed(&host, &t, $0, o) } }
    }

    /// A tunnel is up: the last reason goes.
    public func tunnelUp() { ph_tunnel_up(&host) }

    /// Now and then: for the provider, a timed-out sign-in's cancel, and a
    /// read's ETIMEDOUT; each to send if not empty.
    public func tick(now: UInt64) -> [Data] {
        var reply = Data()
        let ev = Self.out(Int(PH_MSG_MAX)) { e in
            reply = Self.out(Int(PH_MSG_MAX)) { r in ph_tick(&host, now, e, r) }
        }
        return [ev, reply].filter { !$0.isEmpty }
    }

    /// The tunnel event for the provider.
    public static func eventTunnel(_ tunnel: Tunnel) -> Data {
        var t = tunnel.c
        return out(Int(PH_MSG_MAX)) { ph_event_tunnel(&t, $0) }
    }

    /// The GUI's fields for the provider's user (GUI-CONTRACT.md section 1),
    /// but the session's state and tunnel-owner, which are the platform's.
    public func status(now: UInt64) -> Message {
        let text = Self.out(Int(PH_STATUS_MAX)) { ph_status(&host, now, $0) }
        return (try? Message(data: text)) ?? Message()
    }

    /// @msg as one line for a log: its keys, and of a body (a profile,
    /// which holds keys) only its size.
    public static func summary(_ msg: Data) -> String {
        var out = [CChar](repeating: 0, count: Int(PH_MSG_MAX))
        msg.withUnsafeBytes { m in
            m.withMemoryRebound(to: CChar.self) { ph_summary($0.baseAddress, msg.count, &out, out.count) }
        }
        return String(decoding: out.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    // MARK: phost's buffers

    /// What @fill appends to an empty ph_out of @cap bytes; nothing if it
    /// did not fit, as phost says to send nothing then.
    private static func out(_ cap: Int, _ fill: (UnsafeMutablePointer<ph_out>) -> Void) -> Data {
        var buf = [CChar](repeating: 0, count: cap)
        return buf.withUnsafeMutableBufferPointer { b in
            var o = ph_out()
            ph_out_init(&o, b.baseAddress, cap)
            fill(&o)
            return o.failed != 0 ? Data() : Data(bytes: b.baseAddress!, count: o.len)
        }
    }

    private static func data(_ m: inout ph_msg) -> Data {
        let (len, failed) = (m.len, m.failed)
        return withUnsafeBytes(of: &m.p) { failed != 0 ? Data() : Data($0.prefix(len)) }
    }

    private static func reply(_ r: inout ph_reply) -> Reply {
        let action: Action = switch r.action {
        case PH_START: .start(r.profile.map { Data(bytes: $0, count: r.profile_len) } ?? Data())
        case PH_STOP: .stop
        default: .none
        }
        let log = withUnsafeBytes(of: &r.log) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return Reply(text: data(&r.text), event: data(&r.event), action: action, log: log)
    }
}
