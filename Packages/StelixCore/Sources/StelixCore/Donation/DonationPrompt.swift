// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// When the window that asks for a donation is due: once Stelix has been useful, then at most once a year,
/// whatever was answered (Stelix can't know whether a donation was made). Dates and count stay in the
/// preferences of this Mac.
public struct DonationPrompt {
    /// From the first launch to the first window.
    public static let firstWait: TimeInterval = 14 * 24 * 3600
    /// From one window to the next.
    public static let pause: TimeInterval = 365 * 24 * 3600
    /// After a window that opened for another reason.
    public static let quietAfterWindow: TimeInterval = 3 * 24 * 3600
    /// The days on which Stelix was used, before each window.
    public static let neededDays = 5

    static let firstLaunchKey = "donation.firstLaunch"
    static let lastUseKey = "donation.lastUse"
    static let usageDaysKey = "donation.usageDays"
    static let lastAskedKey = "donation.lastAsked"
    static let lastOtherWindowKey = "donation.lastOtherWindow"

    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date

    public init(defaults: UserDefaults, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
    }

    /// The first launch is remembered.
    public func launched() {
        if date(Self.firstLaunchKey) == nil { defaults.set(now(), forKey: Self.firstLaunchKey) }
        correctFutureDates()
    }

    /// A date in the future (the Mac's clock was ahead) becomes now, or the window could wait for years.
    private func correctFutureDates() {
        let now = now()
        for key in [Self.firstLaunchKey, Self.lastAskedKey, Self.lastOtherWindowKey] {
            if let saved = date(key), saved > now { defaults.set(now, forKey: key) }
        }
    }

    /// Live started, or the Studio finished a separation. A day counts once.
    public func used() {
        let now = now()
        if let last = date(Self.lastUseKey), calendar.isDate(last, inSameDayAs: now) { return }
        defaults.set(now, forKey: Self.lastUseKey)
        defaults.set(usageDays + 1, forKey: Self.usageDaysKey)
    }

    /// The welcome, an update or What's New.
    public func otherWindowShown() {
        defaults.set(now(), forKey: Self.lastOtherWindowKey)
    }

    /// The window opened, or the user opened the donation page: the year and the days of use start over.
    public func asked() {
        defaults.set(now(), forKey: Self.lastAskedKey)
        defaults.set(0, forKey: Self.usageDaysKey)
    }

    /// Asking also corrects the dates in the future: Stelix can stay open for weeks after the clock is set right.
    public var isDue: Bool {
        correctFutureDates()
        guard usageDays >= Self.neededDays, let first = date(Self.firstLaunchKey) else { return false }
        let now = now()
        if let other = date(Self.lastOtherWindowKey), now.timeIntervalSince(other) < Self.quietAfterWindow { return false }
        if let asked = date(Self.lastAskedKey) { return now.timeIntervalSince(asked) >= Self.pause }
        return now.timeIntervalSince(first) >= Self.firstWait
    }

    private var usageDays: Int { defaults.object(forKey: Self.usageDaysKey) as? Int ?? 0 }

    private func date(_ key: String) -> Date? { defaults.object(forKey: key) as? Date }
}
