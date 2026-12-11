// SPDX-License-Identifier: MPL-2.0
// What a server said, as the window may show it.  Everything that comes
// from a server goes through here: peer names, remotes, addresses, DNS,
// domains, routes, errors, sign-in prompts and URLs.  The rules are uvpn's
// docs/STATUS.md, shared by every platform's GUI:
//
//   - UTF-8 decoded strictly: one U+FFFD per maximal subpart of a bad
//     sequence (overlong, surrogate, past U+10FFFF, cut short);
//   - tab is a space; C0 controls (but newline, where lines are allowed),
//     DEL and C1 are dropped;
//   - the bidirectional and zero-width characters are dropped: U+202E can
//     make "evil.com/x.example" read as another host;
//   - at most @max code points (Unicode scalars), "…" ending one cut short.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

public enum Limit {
	public static let name = 64
	public static let word = 16 // kind, state, proto
	public static let remote = 256
	public static let address = 64 // addr, vpn4, vpn6, a DNS server, a route
	public static let domain = 253
	public static let error = 512
	public static let authURL = 2048
	public static let authChallenge = 1024
	public static let items = 64 // DNS servers, domains or routes per peer
	public static let crResponseBytes = 511
}

/// Characters that change how the text around them looks
func invisible(_ c: UInt32) -> Bool {
	c == 0x061c || (0x200b...0x200f).contains(c) || (0x202a...0x202e).contains(c)
		|| (0x2060...0x2069).contains(c) || c == 0xfeff
}

public func clean(_ bytes: [UInt8], max: Int, lines: Bool = false) -> String {
	// one U+FFFD per maximal subpart of bad UTF-8 (Unicode ch. 3, WHATWG)
	cleanScalars(String(decoding: bytes, as: UTF8.self).unicodeScalars, max: max, lines: lines)
}

func cleanScalars(_ scalars: String.UnicodeScalarView, max: Int, lines: Bool) -> String {
	var out = String.UnicodeScalarView()
	var n = 0
	for var c in scalars {
		if c == "\t" { c = " " }
		let v = c.value
		if (v < 0x20 && !(lines && v == 0x0a)) || (0x7f..<0xa0).contains(v) || invisible(v) {
			continue
		}
		// "…" only if something is left past the limit
		if n == max {
			out.append("…")
			break
		}
		out.append(c)
		n += 1
	}
	return String(out)
}

public func clean(_ s: String, max: Int, lines: Bool = false) -> String {
	cleanScalars(s.unicodeScalars, max: max, lines: lines)
}

/// A comma-separated list: at most Limit.items of them, each cleaned
func cleanList(_ bytes: [UInt8], each: Int) -> [String] {
	bytes.split(separator: UInt8(ascii: ","), omittingEmptySubsequences: true)
		.prefix(Limit.items)
		.map { clean(Array($0), max: each) }
}
