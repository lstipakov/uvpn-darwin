// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: a provider's sign-in page, as the host shows it
//
// macOS: the user's browser; the app, or the agent, keeps running.
//
// iOS: a sheet over the app (ASWebAuthenticationSession), which stays in
// front: in the browser the app would be suspended, and a provider's
// listener on 127.0.0.1 would never answer the redirect.  No callback
// scheme: the page's answer goes to that listener, and the provider
// closes the sheet (close()).  The user's Safari sign-ins are shared with
// it.  While it is up the app asks for background time, so that a short
// trip to another app (an authenticator, a mail) leaves the listener
// answering.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Foundation
#if os(macOS)
import AppKit
#else
import AuthenticationServices
import UIKit
#endif

/// Its state is the main queue's: open() and close() go there, in order.
public final class SignInPage: ProviderBrowser, @unchecked Sendable {
    #if os(iOS)
    @MainActor private var sheet: ASWebAuthenticationSession?
    /// the sheet hide() is taking down, a moment after it closed
    @MainActor private var leaving: ASWebAuthenticationSession?
    @MainActor private var sheetID = 0
    @MainActor private var task = UIBackgroundTaskIdentifier.invalid
    @MainActor private lazy var anchor = SheetAnchor()
    #endif

    public init() {}

    public func open(_ url: URL, ended: @escaping @Sendable (String) -> Void) {
        // the page is the controller's, through the provider: a web page,
        // never another app's scheme (on iOS the sheet would raise)
        guard Self.isWebPage(url) else {
            return DispatchQueue.main.async { ended("not a web page: \(url.scheme ?? "no scheme")") }
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                #if os(macOS)
                if !NSWorkspace.shared.open(url) { ended("the browser could not be opened") }
                #else
                self.show(url, ended: ended)
                #endif
            }
        }
    }

    public func close() {
        #if os(iOS)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.hide() } }
        #endif
    }

    /// https, or http to the loopback.
    static func isWebPage(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "https": return url.host?.isEmpty == false
        case "http": return ["127.0.0.1", "::1", "[::1]"].contains(url.host ?? "")
        default: return false
        }
    }

    #if os(iOS)
    @MainActor private func show(_ url: URL, ended: @escaping @Sendable (String) -> Void) {
        // one sheet at a time: the old one goes at once, its end ignored
        // (its id is old)
        leaving?.cancel()
        leaving = nil
        sheet?.cancel()
        sheet = nil
        sheetID += 1
        let id = sheetID
        let s = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { @Sendable [weak self] _, error in
            // why, as text: the error itself is not to cross queues
            let closed = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            let why = closed ? "sign-in sheet: closed" : "sign-in sheet: \(error?.localizedDescription ?? "ended")"
            let me = self
            DispatchQueue.main.async {
                MainActor.assumeIsolated { me?.gone(id, why, ended: ended) }
            }
        }
        s.presentationContextProvider = anchor
        sheet = s
        if task == .invalid {
            task = UIApplication.shared.beginBackgroundTask(withName: "sign-in") { [weak self] in
                let me = self
                MainActor.assumeIsolated { me?.endTask() }
            }
        }
        if !s.start() {
            sheet = nil
            endTask()
            ended("sign-in sheet: could not be shown")
        }
    }

    /// The sheet gone by itself: the user closed it, or declined the
    /// system's question.  hide()'s own cancel comes here with no sheet:
    /// ignored.
    @MainActor private func gone(_ id: Int, _ why: String, ended: @Sendable (String) -> Void) {
        guard sheet != nil, id == sheetID else { return }
        sheet = nil
        endTask()
        ended(why)
    }

    /// The sheet goes, after a moment to show the page's answer.
    @MainActor private func hide() {
        endTask()
        guard let s = sheet else { return }
        sheet = nil
        leaving = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                s.cancel()
                if self.leaving === s { self.leaving = nil }
            }
        }
    }

    @MainActor private func endTask() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
    #endif
}

#if os(iOS)
/// The window the sheet is shown over: the active scene's key window,
/// else any of the app's.
@MainActor
private final class SheetAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.filter { $0.activationState == .foregroundActive }
        if let w = active.lazy.compactMap(\.keyWindow).first ?? (active + scenes).lazy.flatMap(\.windows).first {
            return w
        }
        return scenes.first.map { UIWindow(windowScene: $0) } ?? UIWindow()
    }
}
#endif
