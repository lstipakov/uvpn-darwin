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
/// the vendor's flavour of the app, or of the macOS agent, it speaks the
/// provider protocol's messages with its host, never with uvpn: requests
/// (tunnel-up, tunnel-down, log, account-set) and their replies, and
/// events (tunnel, user).
///
/// The host calls start() once, then receive() for each reply and event,
/// one at a time, on a serial queue of the host's: a provider does its
/// slow work (its controller, a sign-in) elsewhere, so that the host's
/// messages are never held up.  What depends on where it runs (the app,
/// or the macOS agent) the host gives it with the link: a store for its
/// secrets, and the sign-in's page.  docs/PROVIDER.md has the rest.
public protocol Provider: AnyObject, Sendable {
    /// The app started: send the account (signed out, or signed in from a
    /// stored session) through @link.  Until the provider sends anything,
    /// the account shows as starting.
    func start(link: ProviderLink)

    /// A message from the host: a reply to a request, or an event.
    func receive(_ msg: Message)
}

/// The flavour's (apple.provider in flavour.json): an NSObject subclass
/// of that Objective-C name, compiled into this program (the app, or the
/// macOS agent).  nil: there is none.
public func flavourProvider() -> (any Provider)? {
    guard let url = Bundle.main.url(forResource: "flavour", withExtension: "json"),
          let data = try? Data(contentsOf: url),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let name = (json["apple"] as? [String: Any])?["provider"] as? String,
          let type = NSClassFromString(name) as? NSObject.Type else { return nil }
    return type.init() as? any Provider
}

/// The way to the host, and what the host gives the provider where it
/// runs.  send() may be called from any thread.
public struct ProviderLink: Sendable {
    let deliver: @Sendable (Message) -> Void
    let services: ProviderServices

    /// A request to the host: handled in the order sent.
    public func send(_ msg: Message) { deliver(msg) }
    /// Where it keeps its secrets: its own, the host never reads them.
    public var secrets: any ProviderSecrets { services.secrets }
    /// The sign-in's page, as the user sees it.
    public var browser: any ProviderBrowser { services.browser }
}

/// What the host gives its provider: the app's (the iOS app, and the macOS
/// app that runs its provider itself) or the macOS agent's.
public struct ProviderServices: Sendable {
    public var secrets: any ProviderSecrets
    public var browser: any ProviderBrowser

    public init(secrets: any ProviderSecrets, browser: any ProviderBrowser) {
        (self.secrets, self.browser) = (secrets, browser)
    }
}

/// A provider's secrets (its device's keys, its session), by name: each
/// put replaces one whole.  Any thread.
public protocol ProviderSecrets: Sendable {
    /// nil if absent; throws if it is there but cannot be read
    func get(_ name: String) throws -> Data?
    func put(_ name: String, _ data: Data) -> Bool
    /// true if it is gone, or was never there
    func delete(_ name: String) -> Bool
}

/// The sign-in's page, shown by the host: on macOS in the user's browser,
/// on iOS in a sheet over the app (the browser would suspend the app, and
/// a listener of the provider's on 127.0.0.1 with it).
public protocol ProviderBrowser: Sendable {
    /// Show @url: https, or http to 127.0.0.1 or ::1.  Any thread; in
    /// order with close().  A page already up is replaced.  @ended: the
    /// page went before close(), on the main queue: the user closed it, or
    /// it could not be shown (why); the provider then cancels its sign-in.
    /// The user's closing a browser's tab is not seen.
    func open(_ url: URL, ended: @escaping @Sendable (String) -> Void)
    /// The sign-in is over (its redirect answered, or given up): the page
    /// may go.  Any thread.
    func close()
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
