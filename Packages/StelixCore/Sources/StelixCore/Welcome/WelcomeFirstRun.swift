// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// The welcome window opens by itself once per user: to whoever has never seen it, new to Stelix or
/// updating from a version without it. Opening it is enough, even if it is closed (or the app quits)
/// half way. Whoever has seen it never sees it again, whatever it becomes: updates have their notes.
/// The consent to the statistics alone opens once more, to whoever never got to it (the app quit first).
public struct WelcomeFirstRun {
    public enum Opening: Equatable, Sendable {
        case all, consentOnly
    }

    static let seenKey = "welcome.seen"
    static let consentSeenKey = "welcome.consentSeen"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// What opens by itself, if anything. `consent`: there are statistics, and no answer about them yet.
    public func opening(consent: Bool) -> Opening? {
        if !defaults.bool(forKey: Self.seenKey) { return .all }
        return consent && !defaults.bool(forKey: Self.consentSeenKey) ? .consentOnly : nil
    }

    public func markOpened(_ opening: Opening) {
        defaults.set(true, forKey: Self.seenKey)
        if opening == .consentOnly { markConsentSeen() }
    }

    /// The consent is on screen: from here on, closing the window is the user's choice.
    public func markConsentSeen() {
        defaults.set(true, forKey: Self.consentSeenKey)
    }
}
