// SPDX-License-Identifier: MPL-2.0
//
// UvpnKit: the engine, run as a NetworkExtension packet tunnel runs it
//
// uvpn_main() runs on a thread of its own.  uvpn hands its network
// settings, peers, sign-in requests and log to the closures of
// Engine.Events instead of touching the system, and the tunnel's packets
// go through libdco's packet interface, to and from a PacketFlow.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import NetworkExtension
import Synchronization
import UvpnEngine
import UvpnNet

/// Where the tunnel's packets come from and go to: the provider's
/// packetFlow (TunnelPacketFlow), or a test's own.
public protocol PacketFlow: AnyObject, Sendable {
    /// Hand over the next packets from the system, once.
    func readPackets(_ handler: @escaping @Sendable ([Data]) -> Void)
    /// Give these packets to the system.
    func writePackets(_ packets: [Data])
}

/// NEPacketTunnelProvider.packetFlow as a PacketFlow.
public final class TunnelPacketFlow: PacketFlow, @unchecked Sendable {
    private let flow: NEPacketTunnelFlow

    public init(_ flow: NEPacketTunnelFlow) { self.flow = flow }

    public func readPackets(_ handler: @escaping @Sendable ([Data]) -> Void) {
        flow.readPackets { packets, _ in handler(packets) }
    }

    public func writePackets(_ packets: [Data]) {
        _ = flow.writePackets(packets, withProtocols: packets.map(Self.family))
    }

    /// The protocol family NetworkExtension wants with each packet.
    static func family(_ p: Data) -> NSNumber {
        NSNumber(value: p.first.map { $0 >> 4 == 6 } == true ? AF_INET6 : AF_INET)
    }
}

/// The engine: one per process, as uvpn and libdco keep their state
/// process-wide.  Start it with a config file; it runs until stop() or a
/// fatal error, and may be started again once it returned.
public final class Engine: @unchecked Sendable {
    /// What uvpn reports, called on its threads.
    public struct Events: Sendable {
        /// Make the complete network settings @set, the empty set when the
        /// tunnel goes down; uvpn waits for the answer: false when they
        /// could not be made, and uvpn ends the session they came from.
        public var apply: @Sendable (NetSet) -> Bool
        /// Every peer, every few seconds and on each change.
        public var peers: @Sendable ([Peer]) -> Void
        /// A server asks the user to sign in.
        public var authPending: @Sendable (AuthRequest) -> Void
        /// A log line, its timestamp first, without the newline.
        public var log: @Sendable (String) -> Void
        /// uvpn_main() returned this exit status: 0 after a stop.
        public var exited: @Sendable (Int32) -> Void

        public init(apply: @escaping @Sendable (NetSet) -> Bool,
                    peers: @escaping @Sendable ([Peer]) -> Void = { _ in },
                    authPending: @escaping @Sendable (AuthRequest) -> Void = { _ in },
                    log: @escaping @Sendable (String) -> Void = { _ in },
                    exited: @escaping @Sendable (Int32) -> Void = { _ in }) {
            self.apply = apply
            self.peers = peers
            self.authPending = authPending
            self.log = log
            self.exited = exited
        }
    }

    public enum Error: Swift.Error, Equatable {
        /// An engine is running in this process already.
        case busy
    }

    private let flow: PacketFlow
    private let events: Events
    private let done = DispatchGroup()
    private var status: Int32 = 0

    // the packets of one event pass, gathered on the engine's thread
    private var rxBatch: [Data] = []

    // the way in, on txQueue only
    private let txQueue = DispatchQueue(label: "uvpn.engine.tx")
    private var active = false          // a tunnel to send into
    private var outstanding = false     // a readPackets() not answered yet
    private var pending: ArraySlice<Data>?

    public init(flow: PacketFlow, events: Events) {
        self.flow = flow
        self.events = events
    }

    /// Run uvpn with the config file at @path, on a thread of its own.
    public func start(config path: String) throws(Error) {
        let claimed = current.withLock { c -> Bool in
            guard c == nil else { return false }
            c = self
            return true
        }
        guard claimed else { throw .busy }
        setenv("LIBDCO_BACKEND", "userspace", 1)
        ldco_userspace_set_packet_io(packetIO, nil)
        uvpn_set_log_sink(logSink, nil)
        uvpn_set_platform_ops(platformOps)
        done.enter()
        let t = Thread { [self] in
            let args = ["uvpn", "--config", path]
            var argv = args.map { strdup($0) }
            status = uvpn_main(Int32(args.count), &argv)
            argv.forEach { free($0) }
            txQueue.sync {
                active = false
                pending = nil
            }
            current.withLock { $0 = nil }
            events.exited(status)
            done.leave()
        }
        // uvpn's stack needs more than a secondary thread's 512 KiB
        t.stackSize = 8 << 20
        t.name = "uvpn"
        t.start()
    }

    /// Stop the engine, telling every peer, and return its exit status.
    @discardableResult
    public func stop() async -> Int32 {
        await withCheckedContinuation { c in
            DispatchQueue.global().async { [self] in
                // uvpn clears the request as it starts: ask until it is done
                repeat {
                    uvpn_request_stop()
                } while done.wait(timeout: .now() + .milliseconds(100)) == .timedOut
                c.resume(returning: status)
            }
        }
    }

    /// Read the config file again and apply what changed.  Rewrite it first.
    public func reload() { uvpn_request_reload() }

    /// Answer a sign-in challenge (AuthRequest.Kind.challenge).
    public func respond(_ text: String) { uvpn_submit_cr_response(text) }

    /// Check the config file at @path as a start would, without starting.
    public static func checkConfig(at path: String) -> (valid: Bool, messages: [String]) {
        var out = [CChar](repeating: 0, count: 8192)
        let rc = uvpn_check_config(path, &out, out.count)
        let text = out.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        return (rc == 0, text.split(separator: "\n").map(String.init))
    }

    // MARK: uvpn's side, on the engine's thread

    fileprivate func commit(_ text: String) -> Int32 {
        let set: NetSet
        do {
            set = try NetSet(text: text)
        } catch {
            events.log("UvpnKit: \(error)")
            return -1
        }
        guard events.apply(set) else { return -1 }
        // a tunnel to send into: start taking the system's packets
        if !set.isEmpty {
            txQueue.async { [self] in
                active = true
                readLoop()
            }
        }
        return 0
    }

    fileprivate func peers(_ p: UnsafeBufferPointer<uvpn_peer>) { events.peers(p.map(Peer.init)) }

    fileprivate func authPending(_ peer: String, _ extra: String, _ timeout: UInt32) {
        events.authPending(AuthRequest(peer: peer, extra: extra, timeout: timeout))
    }

    fileprivate func log(_ line: String) {
        events.log(line.hasSuffix("\n") ? String(line.dropLast()) : line)
    }

    // MARK: the packets

    fileprivate func received(_ p: Data) { rxBatch.append(p) }

    fileprivate func receivedAll() {
        guard !rxBatch.isEmpty else { return }
        flow.writePackets(rxBatch)
        rxBatch.removeAll(keepingCapacity: true)
    }

    fileprivate func roomAgain() {
        txQueue.async { [self] in
            guard let p = pending else { return }
            pending = nil
            send(p)
        }
    }

    // on txQueue: one read at a time, across restarts too
    private func readLoop() {
        guard active, !outstanding, pending == nil else { return }
        outstanding = true
        flow.readPackets { [self] packets in
            txQueue.async { [self] in
                outstanding = false
                // read for an engine that has exited since: dropped
                if active { send(packets[...]) }
            }
        }
    }

    // on txQueue: hand @packets to the engine, then read the next ones
    private func send(_ packets: ArraySlice<Data>) {
        for i in packets.indices {
            let rc = packets[i].withUnsafeBytes {
                ldco_userspace_tx($0.bindMemory(to: UInt8.self).baseAddress, $0.count)
            }
            switch -rc {
            case EAGAIN:
                // full: the rest waits for tx_ready
                pending = packets[i...]
                return
            case ENODEV:
                // no engine any more: wait for the next one's commit
                active = false
                return
            default:
                // taken, or a packet the engine refuses (too big): next
                continue
            }
        }
        readLoop()
    }
}

// The engine running: uvpn's callbacks carry no context of their own.
private let current = Mutex<Engine?>(nil)

private func running() -> Engine? { current.withLock { $0 } }

// uvpn keeps these by reference, so they live as long as the process.
private nonisolated(unsafe) let platformOps: UnsafeMutablePointer<uvpn_platform_ops> = {
    let p = UnsafeMutablePointer<uvpn_platform_ops>.allocate(capacity: 1)
    p.initialize(to: uvpn_platform_ops(
        commit: { s in
            guard let e = running() else { return -1 }
            var buf = [CChar](repeating: 0, count: Int(UVPN_NETSET_TEXT_MAX))
            guard uvpn_netset_format(s, &buf, buf.count) >= 0 else { return -1 }
            return e.commit(buf.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        },
        peer_status: { peers, count in
            guard let e = running(), let peers else { return }
            e.peers(UnsafeBufferPointer(start: peers, count: Int(count)))
        },
        socket_created: { _ in
            // a provider's own sockets stay outside its tunnel already
        },
        auth_pending: { peer, extra, timeout in
            running()?.authPending(peer.map { String(cString: $0) } ?? "",
                                   extra.map { String(cString: $0) } ?? "", timeout)
        }))
    return p
}()

private nonisolated(unsafe) let packetIO: UnsafeMutablePointer<ldco_packet_io> = {
    let p = UnsafeMutablePointer<ldco_packet_io>.allocate(capacity: 1)
    p.initialize(to: ldco_packet_io(
        rx: { pkt, len, _ in
            guard let pkt else { return }
            running()?.received(Data(bytes: pkt, count: len))
        },
        rx_done: { _ in running()?.receivedAll() },
        tx_ready: { _ in running()?.roomAgain() }))
    return p
}()

private let logSink: uvpn_log_fn = { line, _ in
    guard let line else { return }
    running()?.log(String(cString: line))
}
