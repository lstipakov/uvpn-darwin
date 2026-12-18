// SPDX-License-Identifier: MPL-2.0
//
// UvpnNet: an app's side of protocol v1
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation

/// Asks the packet tunnel, over @send: NETunnelProviderSession's
/// sendProviderMessage in an app, a StatusHost directly in a test.
public struct TunnelClient: Sendable {
    public var send: @Sendable (Data) async throws -> Data

    public init(send: @escaping @Sendable (Data) async throws -> Data) { self.send = send }

    /// A failed request: the host's text, cleaned.
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public var description: String
        public init(description: String) { self.description = description }
    }

    public struct LogLines: Equatable, Sendable {
        public var lines: [String]
        /// Where to ask from next.
        public var next: UInt64
        /// A new epoch is a new connection: ask again from 0.
        public var epoch: UInt64
    }

    /// The protocol version the host speaks.
    public func hello() async throws -> Int {
        number(try await ask(.hello)["version"]) ?? 0
    }

    public func status() async throws -> SessionStatus { SessionStatus(try await ask(.status)) }

    public func disconnect() async throws { _ = try await ask(.disconnect) }

    /// Answer a challenge: one line, at most 511 bytes.
    public func respond(_ text: String) async throws { _ = try await ask(.crResponse(text)) }

    /// The log's lines from @since on; with @wait, the reply waits for one.
    public func log(since: UInt64, wait: Duration? = nil) async throws -> LogLines {
        let ms = wait.map { Int($0.components.seconds * 1000 + $0.components.attoseconds / 1_000_000_000_000_000) }
        let m = try await ask(.log(since: since, wait: ms))
        let text = String(decoding: m.body, as: UTF8.self)
        return LogLines(lines: text.split(separator: "\n").map { Clean.text(String($0), max: 512) },
                        next: number(m["next"]).map(UInt64.init) ?? since,
                        epoch: number(m["epoch"]).map(UInt64.init) ?? 0)
    }

    private func ask(_ r: Request) async throws -> Message {
        let m = try Message(data: try await send(r.message.data))
        guard m["ok"] == "1" else {
            throw Failure(description: Clean.text(m["error"] ?? "no reply", max: 512, lines: true))
        }
        return m
    }
}
