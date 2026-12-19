// SPDX-License-Identifier: MPL-2.0
//
// UvpnManaged: a managed start, from the provider's tunnel-up on
//
// The platform's start suspends (saving the configuration, the system's
// prompt): a stop, or a newer start, must end one still on its way.  Its
// owner takes a generation, checks it after each await, and issues the
// start only while it is current.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

public struct ManagedStart: Sendable {
    public private(set) var generation = 0
    /// a start is wanted, and not yet seen to run, fail or stop
    public private(set) var wanted = false
    /// the wanted start was handed to the system
    public private(set) var issued = false

    public init() {}

    /// A new start, ending any older one: its generation.
    public mutating func begin() -> Int {
        generation &+= 1
        (wanted, issued) = (true, false)
        return generation
    }

    /// Stopped: no start wanted, the one on its way gives up.
    public mutating func cancel() {
        generation &+= 1
        (wanted, issued) = (false, false)
    }

    /// @g is still the start wanted.
    public func current(_ g: Int) -> Bool { wanted && g == generation }

    /// Start @g is to be handed to the system: false if it is no longer
    /// current, and then it must not be.
    public mutating func issue(_ g: Int) -> Bool {
        guard current(g) else { return false }
        issued = true
        return true
    }

    /// The system runs it: no longer a start.
    public mutating func ran() { (wanted, issued) = (false, false) }
}
