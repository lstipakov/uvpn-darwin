// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: a provider, as the apps run one
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation
import UvpnNet

/// A vendor's code that talks to its organisation's controller and turns
/// its state into a uvpn profile (uvpn's docs/PROVIDER.md).  Compiled into
/// the vendor's flavour of the app, it speaks the provider protocol's
/// messages with its host, never with uvpn: requests (tunnel-up,
/// tunnel-down, log, account-set) and their replies, and events (tunnel,
/// user).
///
/// The host calls start() once, then receive() for each reply and event,
/// one at a time, on a queue of the provider's own: a provider does its
/// slow work (its controller, a sign-in) elsewhere, so that the host's
/// messages are never held up.  It keeps its own secrets (the keychain);
/// the host holds none.
public protocol Provider: AnyObject, Sendable {
    /// The app started: send the account (signed out, or signed in from a
    /// stored session) through @link.  Until the provider sends anything,
    /// the account shows as starting.
    func start(link: ProviderLink)

    /// A message from the host: a reply to a request, or an event.
    func receive(_ msg: Message)
}

/// The way to the host.  send() may be called from any thread.
public struct ProviderLink: Sendable {
    let deliver: @Sendable (Message) -> Void

    public func send(_ msg: Message) { deliver(msg) }
}

extension Message {
    /// A provider's request: op=, id=, the @fields not nil, and @body.
    public static func request(_ op: String, id: String, _ fields: [(String, String?)] = [],
                               body: Data = Data()) -> Message {
        Message([("op", op), ("id", id)] + fields.compactMap { k, v in v.map { (k, $0) } }, body: body)
    }

    /// The most a provider message can be.
    public static let providerMax = (1 << 20) + (4 << 10)
}
