// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import Testing
@testable import UvpnNet

@Suite struct Profiles {
    @Test func addListRemove() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("profiles-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProfileStore(directory: dir)
        #expect(store.names().isEmpty)
        try store.add("work", text: Data("remote a.example 1194\nremote b.example 443 tcp\n".utf8))
        try store.add("Home 2", text: Data("x".utf8))
        #expect(store.names() == ["Home 2", "work"])
        #expect(store.remotes("work") == ["a.example:1194", "b.example:443"])
        #expect(throws: ProfileStore.Failure.exists) { try store.add("work", text: Data()) }
        let mode = try FileManager.default.attributesOfItem(atPath: store.url("work").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        try store.rename("work", to: "office")
        #expect(store.names() == ["Home 2", "office"])
        try store.remove("Home 2")
        #expect(store.names() == ["office"])
    }

    @Test(arguments: ["", ".hidden", " lead", "a/b", "../x", "é", String(repeating: "x", count: 65)])
    func badNames(name: String) {
        let store = ProfileStore(directory: FileManager.default.temporaryDirectory)
        #expect(throws: ProfileStore.Failure.badName) { try store.add(name, text: Data()) }
    }

    @Test func unsafeDirectivesDropped() throws {
        let text = "client\n  tun-fd 3\nconfig /etc/x.conf\r\n# tun-fd 4\n<ca>\ntun-fd 5\n</ca>\nremote a 1\n"
        let (safe, dropped) = ProfileText.dropUnsafe(Data(text.utf8))
        #expect(String(decoding: safe, as: UTF8.self) == "client\n\n\n# tun-fd 4\n<ca>\ntun-fd 5\n</ca>\nremote a 1\n")
        #expect(dropped == ["tun-fd", "config"])
        // past an unterminated block the reader fails: nothing to drop
        let open = Data("<ca>\ntun-fd 3\n".utf8)
        #expect(ProfileText.dropUnsafe(open).dropped.isEmpty)
        // a CR anywhere is gone before the engine parses
        #expect(ProfileText.dropUnsafe(Data("tun\r-fd 3\r\n".utf8)) == (Data("\n".utf8), ["tun-fd"]))
        let tag = ProfileText.dropUnsafe(Data("<x\r>\na\n</x>\ntun-fd 3\n".utf8))
        #expect(tag.dropped == ["tun-fd"])
        #expect(String(decoding: tag.text, as: UTF8.self) == "<x>\na\n</x>\n\n")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("profiles-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProfileStore(directory: dir)
        #expect(try store.add("x", text: Data(text.utf8)) == ["tun-fd", "config"])
        #expect(FileManager.default.contents(atPath: store.url("x").path) == safe)
        #expect(throws: ProfileStore.Failure.tooLarge) {
            try store.add("big", text: Data(count: ProfileText.maxSize + 1))
        }
        #expect(store.names() == ["x"])
    }

    @Test func credentials() {
        #expect(ProfileText.promptsForCredentials(Data("client\nauth-user-pass\n".utf8)))
        #expect(!ProfileText.promptsForCredentials(Data("auth-user-pass\n<auth-user-pass>\na\nb\n</auth-user-pass>\n".utf8)))
        #expect(!ProfileText.promptsForCredentials(Data("auth-user-pass creds.txt\n".utf8)))
        #expect(!ProfileText.promptsForCredentials(Data("# auth-user-pass\n".utf8)))
        #expect(ProfileText.promptsForCredentials(Data("auth\r-user-pass\r\n".utf8)))
    }

    @Test func importedNames() {
        #expect(ProfileStore.name(forImported: URL(fileURLWithPath: "/x/My VPN.ovpn")) == "My VPN")
        #expect(ProfileStore.name(forImported: URL(fileURLWithPath: "/x/Zürich.conf")) == "Z_rich")
        #expect(ProfileStore.name(forImported: URL(fileURLWithPath: "/x/.ovpn")) == "ovpn")
        #expect(ProfileStore.name(forImported: URL(fileURLWithPath: "/x/ .conf")) == "profile")
    }
}
