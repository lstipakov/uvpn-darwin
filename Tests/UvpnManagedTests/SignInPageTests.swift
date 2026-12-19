// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

#if os(macOS)
import Foundation
import Testing
import UvpnNet
@testable import UvpnManaged

@Suite struct SignInPages {
    @Test func webPagesOnly() {
        for ok in ["https://login.example.com/x", "http://127.0.0.1:52443/callback", "http://[::1]:8/"] {
            #expect(SignInPage.isWebPage(URL(string: ok)!), "\(ok)")
        }
        for no in ["http://example.com/", "smb://server/share", "file:///etc/passwd",
                   "x-apple.systempreferences:com.apple.preference", "https:///nohost"] {
            #expect(!SignInPage.isWebPage(URL(string: no)!), "\(no)")
        }
    }
}

#endif
