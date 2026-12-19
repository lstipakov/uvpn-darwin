// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: what the screens need of managed mode's host
//
// The host is the app's own (ProviderHost), or on macOS the agent's, the
// app its client (AgentClient).
//
// Copyright (C) 2026 Clavenza Srl
// Author: Lev Stipakov <lev@lestisoftware.fi>

import Observation

@MainActor
public protocol ManagedHost: AnyObject, Observable {
    /// The GUI's fields (GUI-CONTRACT.md section 1); nil while the host
    /// cannot be reached.
    var fields: [String: String]? { get }
    /// Start it, or reach it: once, as the app's screen appears.
    func start()
    /// The user pressed @action: sign-in, cancel, connect, disconnect,
    /// sign-out or remove-device.
    func press(_ action: String)
}

extension ProviderHost: ManagedHost {
    public var fields: [String: String]? { status }
}
