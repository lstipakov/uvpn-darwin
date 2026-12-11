// SPDX-License-Identifier: MPL-2.0
// Cleaning what servers send: controls, invisible characters, bad UTF-8
// and lengths.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation
import Testing
@testable import UVPNCore

func bytes(_ s: String) -> [UInt8] { Array(s.utf8) }

@Suite struct CleanTests {
	@Test func rules() {
		#expect(clean("plain", max: 64) == "plain")
		#expect(clean(bytes("a\u{01}b\u{7f}c\td"), max: 64) == "abc d") // controls go, a tab is a space
		#expect(clean("one\ntwo", max: 64) == "onetwo") // no newline in a label
		#expect(clean("one\ntwo", max: 64, lines: true) == "one\ntwo") // but in a message
		#expect(clean("x\u{202e}moc.live", max: 64) == "xmoc.live") // right-to-left override
		#expect(clean("a\u{200b}b", max: 64) == "ab") // zero width
		#expect(clean("\u{85}c", max: 64) == "c") // a C1 control
		#expect(clean("café", max: 64) == "café")
		#expect(clean([0xff, 0x61, 0xc0, 0xaf], max: 64) == "\u{fffd}a\u{fffd}\u{fffd}") // bad UTF-8
		#expect(clean("abcdef", max: 3) == "abc…") // cut, with …
		#expect(clean("abc", max: 3) == "abc")
		#expect(clean("abc\u{200b}", max: 3) == "abc") // nothing shown is left: no …
		#expect(clean("e\u{301}e\u{301}", max: 3) == "e\u{301}e…") // code points, not characters
	}

	@Test func maximalSubparts() {
		// one U+FFFD per maximal subpart (Unicode ch. 3)
		#expect(clean([0xe0, 0x80, 0x80], max: 9) == "\u{fffd}\u{fffd}\u{fffd}") // overlong
		#expect(clean([0xed, 0xa0, 0x80], max: 9) == "\u{fffd}\u{fffd}\u{fffd}") // a surrogate
		#expect(clean([0xf4, 0x90, 0x80, 0x80], max: 9) == "\u{fffd}\u{fffd}\u{fffd}\u{fffd}") // past U+10FFFF
		#expect(clean([0xe2, 0x82, 0x61], max: 9) == "\u{fffd}a") // cut short: one
	}

}
