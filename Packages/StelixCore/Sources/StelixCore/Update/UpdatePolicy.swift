// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// What Stelix does about a new version, chosen in Settings.
public enum UpdatePolicy: String, CaseIterable, Sendable {
    /// Downloads it by itself and installs it when Stelix quits. Never on without a click of the user.
    case install
    /// Opens the update window: nothing is downloaded without a click. The one it starts with.
    case notify
    /// Never asks GitHub by itself.
    case off

    static let key = "updates.policy"
    /// The switch of the versions before this choice: off, nothing was checked.
    static let oldSwitchKey = "updates.automatic"

    /// The stored choice; without one, `.off` where the old switch was off, else `.notify`.
    static func stored(in defaults: UserDefaults) -> UpdatePolicy {
        if let choice = defaults.string(forKey: key).flatMap(UpdatePolicy.init(rawValue:)) { return choice }
        return defaults.object(forKey: oldSwitchKey) as? Bool == false ? .off : .notify
    }
}
