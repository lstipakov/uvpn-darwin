// SPDX-License-Identifier: MPL-2.0
// A protocol-v1 message (uvpn docs/STATUS.md): UTF-8 "key=value" lines, then
// optionally an empty line and a raw body.  Values are single-line: CR and
// LF are dropped when encoding.
//
// Values are kept as bytes: what a server sent is decoded by clean(), which
// replaces bad UTF-8 its own way (the same on every platform's GUI), not by
// Swift's String.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

public struct Msg: Sendable {
	public static let version = 1
	public static let maxSize = 512 * 1024

	public var fields: [(key: String, value: [UInt8])] = []
	public var body: [UInt8] = []

	public init() {}

	public mutating func set(_ key: String, _ value: String) {
		fields.append((key, Array(value.utf8)))
	}

	/// The first value of @key as bytes, or nil if absent
	public func raw(_ key: String) -> [UInt8]? {
		fields.first { $0.key == key }?.value
	}

	/// The first value of @key, "" if absent.  For what the service itself
	/// says (state, names it was given); a server's text goes through clean()
	public func get(_ key: String) -> String {
		raw(key).map { String(decoding: $0, as: UTF8.self) } ?? ""
	}

	public func all(_ key: String) -> [[UInt8]] {
		fields.filter { $0.key == key }.map(\.value)
	}

	public var ok: Bool { self.get("ok") == "1" }

	public var bodyText: String { String(decoding: body, as: UTF8.self) }

	public static func ok(_ fields: KeyValuePairs<String, String> = [:]) -> Msg {
		var m = Msg()
		m.set("ok", "1")
		for (k, v) in fields { m.set(k, v) }
		return m
	}

	public static func error(_ text: String) -> Msg {
		var m = Msg()
		m.set("ok", "0")
		m.set("error", text)
		return m
	}

	public static func request(_ cmd: String, _ fields: KeyValuePairs<String, String> = [:]) -> Msg {
		var m = Msg()
		m.set("cmd", cmd)
		for (k, v) in fields { m.set(k, v) }
		return m
	}

	public func encode() -> [UInt8] {
		var out: [UInt8] = []
		for f in fields {
			out += Array(f.key.utf8)
			out.append(UInt8(ascii: "="))
			out += f.value.filter { $0 != 0x0d && $0 != 0x0a }
			out.append(0x0a)
		}
		if !body.isEmpty {
			out.append(0x0a)
			out += body
		}
		return out
	}

	public static func decode(_ bytes: [UInt8]) -> Msg {
		var m = Msg()
		var pos = 0
		while pos < bytes.count {
			let nl = bytes[pos...].firstIndex(of: 0x0a) ?? bytes.count
			let line = Array(bytes[pos..<nl])
			pos = min(nl + 1, bytes.count)
			if line.isEmpty {
				// the body: the rest, as it is
				if nl < bytes.count { m.body = Array(bytes[pos...]) }
				break
			}
			guard let eq = line.firstIndex(of: UInt8(ascii: "=")) else { continue }
			let key = String(decoding: line[..<eq], as: UTF8.self)
			var value = Array(line[(eq + 1)...])
			if value.last == 0x0d { value.removeLast() }
			m.fields.append((key, value))
		}
		return m
	}
}
