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

    /// How long an issued start may show nothing before its down is a
    /// failure: it may be refused before the system says connecting.
    public static let grace = 3.0

    private var issuedAt = 0.0
    /// the system took it: connecting, or on its way down
    private var taken = false

    public enum Outcome: Equatable, Sendable { case pending, running, failed }

    /// Start @g is to be handed to the system at @t (seconds, monotonic):
    /// false if it is no longer current, and then it must not be.
    public mutating func issue(_ g: Int, at t: Double) -> Bool {
        guard current(g) else { return false }
        (issued, issuedAt, taken) = (true, t, false)
        return true
    }

    /// The system's state @s at @t: what became of the issued start.  A
    /// down after it was taken, or a grace after it was issued, is its
    /// failure, whatever was sampled in between.
    public mutating func observe(_ s: TunnelPhase.State, at t: Double) -> Outcome {
        guard wanted && issued else { return .pending }
        switch s {
        case .up:
            (wanted, issued) = (false, false)
            return .running
        case .connecting, .disconnecting:
            taken = true
            return .pending
        case .down:
            guard taken || t - issuedAt >= Self.grace else { return .pending }
            (wanted, issued) = (false, false)
            return .failed
        }
    }
}
