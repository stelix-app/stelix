// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Observation

/// The welcome window's checkbox for the automatic updates. Made once per window, so that going back and
/// forth between the slides keeps what unchecking returns to.
@MainActor @Observable public final class AutoInstallChoice {
    private let updates: UpdateCenter
    /// What unchecking goes back to: the choice at the moment it was checked.
    private var before: UpdatePolicy

    /// Nil where there is nothing to offer: no update check, or they already install by themselves.
    public init?(updates: UpdateCenter?) {
        guard let updates, updates.policy != .install else { return nil }
        self.updates = updates
        before = updates.policy
    }

    public var isOn: Bool {
        get { updates.policy == .install }
        set {
            guard newValue else {
                updates.policy = before
                return
            }
            if updates.policy != .install { before = updates.policy }
            updates.policy = .install
        }
    }
}
