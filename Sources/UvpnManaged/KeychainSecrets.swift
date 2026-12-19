// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: a provider's secrets in the keychain
//
// One generic password each, the service the host names, the account the
// secret's name.  Which keychain is the host's to say:
//
// - The data-protection keychain (iOS's, on macOS too), where the
//   program has a keychain group: the apps.  For this device only, so
//   never in a backup or a transfer; readable once the user has unlocked
//   the device since boot; no other program can ask for them.
// - The user's login keychain: the macOS agent, a program with no
//   provisioning profile, so no keychain group.  A file in the user's
//   Library: in Time Machine, and moved by Migration Assistant with the
//   account (the accessibility is ignored there).  Read without a prompt
//   only by the agent (the items' ACL, its signature: a team-signed update
//   keeps it).  Another program of the user's may ask, and the user may
//   allow it, or read them in Keychain Access with the password.  The
//   agent never prompts: what would takes an error instead (get() throws,
//   put() fails), as does a locked keychain.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation
import Security

public struct KeychainSecrets: ProviderSecrets {
    public enum Failure: Error { case unreadable(OSStatus) }

    private let service: String
    private let dataProtection: Bool

    /// @service: the items' (the program's bundle identifier);
    /// @dataProtection: the data-protection keychain, else the login one.
    public init(service: String, dataProtection: Bool) {
        self.service = service
        self.dataProtection = dataProtection
        if !dataProtection { _ = Self.noPrompts }
    }

    /// The login keychain's prompts off, for the process: an error
    /// instead (errSecAuthFailed).  The per-query kSecUseAuthenticationUI
    /// is the data-protection keychain's: the login keychain prompts
    /// regardless (measured, macOS 26).  For a background program only:
    /// the macOS agent.
    /// Deprecated with the rest of SecKeychain, and the only switch the
    /// login keychain honours.
    private static let noPrompts: Void = {
        #if os(macOS)
        _ = SecKeychainSetUserInteractionAllowed(false)
        #endif
    }()

    public func get(_ name: String) throws -> Data? {
        var q = query(name)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        switch SecItemCopyMatching(q as CFDictionary, &out) {
        case errSecSuccess: return out as? Data
        case errSecItemNotFound: return nil
        case let s: throw Failure.unreadable(s)
        }
    }

    public func put(_ name: String, _ data: Data) -> Bool {
        let set: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        switch SecItemUpdate(query(name) as CFDictionary, set as CFDictionary) {
        case errSecSuccess: return true
        case errSecItemNotFound:
            return SecItemAdd(query(name).merging(set) { $1 } as CFDictionary, nil) == errSecSuccess
        default: return false
        }
    }

    public func delete(_ name: String) -> Bool {
        let s = SecItemDelete(query(name) as CFDictionary)
        return s == errSecSuccess || s == errSecItemNotFound
    }

    private func query(_ name: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name,
            kSecUseDataProtectionKeychain as String: dataProtection,
        ]
    }
}
