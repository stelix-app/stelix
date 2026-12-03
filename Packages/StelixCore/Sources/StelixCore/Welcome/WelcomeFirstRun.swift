// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// The welcome window opens by itself once per user: to whoever has never seen it, new to Stelix or
/// updating from a version without it. Opening it is enough, even if it is closed (or the app quits)
/// half way. Whoever has seen it never sees it again, whatever it becomes: updates have their notes.
public struct WelcomeFirstRun {
    static let seenKey = "welcome.seen"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public var shouldOpen: Bool { !defaults.bool(forKey: Self.seenKey) }

    public func markOpened() {
        defaults.set(true, forKey: Self.seenKey)
    }
}
