// SPDX-License-Identifier: MPL-2.0
//
// UvpnNet: protocol v1, between an app and its packet tunnel
//
// uvpn's docs/STATUS.md, "Protocol v1": key=value lines, then optionally
// an empty line and a raw body.  One request, one reply.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation

public struct Message: Equatable, Sendable {
    public struct Field: Equatable, Sendable {
        public var key: String
        public var value: String
    }

    public var fields: [Field]
    public var body: Data

    public static let maxSize = 512 << 10

    public init(_ fields: [(String, String)] = [], body: Data = Data()) {
        self.fields = fields.map { Field(key: $0.0, value: $0.1) }
        self.body = body
    }

    /// The first value of @key.
    public subscript(_ key: String) -> String? { fields.first { $0.key == key }?.value }

    /// Every value of @key, in order.
    public func all(_ key: String) -> [String] { fields.filter { $0.key == key }.map(\.value) }

    public mutating func add(_ key: String, _ value: String) {
        fields.append(Field(key: key, value: value))
    }

    /// The message as sent: a value is one line, so CR and LF are dropped.
    public var data: Data {
        var out = Data()
        for f in fields {
            // by scalar: "\r\n" is one Character
            let line = "\(f.key)=\(f.value)".unicodeScalars.filter { $0 != "\r" && $0 != "\n" }
            out.append(contentsOf: (String(String.UnicodeScalarView(line)) + "\n").utf8)
        }
        if !body.isEmpty {
            out.append(UInt8(ascii: "\n"))
            out.append(body)
        }
        return out
    }

    /// A message as received, of at most @max bytes.  A line without "="
    /// is ignored.
    public init(data: Data, max: Int = maxSize) throws(ProtocolError) {
        guard data.count <= max else { throw ProtocolError("message too big") }
        fields = []
        body = Data()
        var rest = data[...]
        while !rest.isEmpty {
            let end = rest.firstIndex(of: UInt8(ascii: "\n")) ?? rest.endIndex
            let line = rest[..<end]
            rest = end < rest.endIndex ? rest[rest.index(after: end)...] : rest[rest.endIndex...]
            if line.isEmpty {
                body = Data(rest)
                break
            }
            let text = String(decoding: line, as: UTF8.self)
            guard let eq = text.firstIndex(of: "=") else { continue }
            add(String(text[..<eq]), String(text[text.index(after: eq)...]))
        }
    }
}

public struct ProtocolError: Error, Equatable, CustomStringConvertible {
    public var description: String
    public init(_ text: String) { description = text }
}

/// What an app asks its packet tunnel.  connect, add and remove are not
/// among them: the app starts its tunnel and keeps the profiles itself.
public enum Request: Equatable, Sendable {
    case hello
    case status
    case disconnect
    /// The answer to a sign-in challenge: one line, at most 511 bytes.
    case crResponse(String)
    /// The log's lines from @since on; with @wait (ms), the reply waits
    /// for one, at most 10 s.
    case log(since: UInt64, wait: Int?)

    public var message: Message {
        switch self {
        case .hello: Message([("cmd", "hello")])
        case .status: Message([("cmd", "status")])
        case .disconnect: Message([("cmd", "disconnect")])
        case .crResponse(let t): Message([("cmd", "cr-response"), ("text", t)])
        case .log(let since, let wait):
            Message([("cmd", "log"), ("since", String(since))] + (wait.map { [("wait", String($0))] } ?? []))
        }
    }

    public init(_ m: Message) throws(ProtocolError) {
        switch m["cmd"] {
        case "hello": self = .hello
        case "status": self = .status
        case "disconnect": self = .disconnect
        case "cr-response": self = .crResponse(m["text"] ?? "")
        case "log":
            guard let since = number(m["since"]).flatMap(UInt64.init(exactly:)) else {
                throw ProtocolError("log: no since")
            }
            self = .log(since: since, wait: number(m["wait"]))
        case let c?: throw ProtocolError("unknown command: \(c)")
        case nil: throw ProtocolError("no command")
        }
    }
}

/// A number is decimal digits only; anything else is none.
func number(_ s: String?) -> Int? {
    guard let s, !s.isEmpty, s.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
    return Int(s)
}
