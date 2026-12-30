// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

struct DonationPromptTests {
    private final class Clock {
        var date = Date(timeIntervalSince1970: 1_800_014_400) // 2027-01-15 12:00 UTC
        func advance(days: Double) { date += days * 24 * 3600 }
    }

    private let clock = Clock()
    private let defaults = MemoryDefaults()

    private var prompt: DonationPrompt {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return DonationPrompt(defaults: defaults, calendar: calendar, now: { [clock] in clock.date })
    }

    private var usageDays: Int { defaults.object(forKey: "donation.usageDays") as? Int ?? 0 }

    /// Launched, then used on the first `days` days, then `total` days after the launch.
    private func use(days: Int, total: Double) {
        let start = clock.date
        prompt.launched()
        for _ in 0..<days {
            prompt.used()
            clock.advance(days: 1)
        }
        clock.date = start + total * 24 * 3600
    }

    @Test func notAtTheFirstLaunch() {
        prompt.launched()
        #expect(!prompt.isDue)
    }

    @Test(arguments: [(5, 14.0, true), (5, 13.0, false), (4, 14.0, false)])
    func theFirstTimeTakesFourteenDaysAndFiveOfUse(_ days: Int, _ total: Double, _ due: Bool) {
        use(days: days, total: total)
        #expect(prompt.isDue == due)
    }

    @Test func openingStelixWithoutUsingItDoesNotCount() {
        for _ in 0..<30 {
            prompt.launched()
            clock.advance(days: 1)
        }
        #expect(!prompt.isDue)
    }

    @Test func manyUsesInADayCountOnce() {
        for _ in 0..<10 { prompt.used() }
        #expect(usageDays == 1)
    }

    @Test func midnightStartsAnotherDay() {
        clock.date = Date(timeIntervalSince1970: 1_800_057_540) // 23:59 UTC
        prompt.used()
        clock.date += 120
        prompt.used()
        #expect(usageDays == 2)
    }

    @Test(arguments: [(2.0, false), (3.0, true)])
    func itWaitsThreeDaysAfterAnotherWindow(_ days: Double, _ due: Bool) {
        use(days: 5, total: 20)
        prompt.otherWindowShown()
        clock.advance(days: days)
        #expect(prompt.isDue == due)
    }

    @Test(arguments: [(5, 364.0, false), (5, 365.0, true), (4, 365.0, false)])
    func afterAskingItTakesAYearAndFiveMoreDaysOfUse(_ days: Int, _ total: Double, _ due: Bool) {
        use(days: 5, total: 20)
        prompt.asked()
        #expect(!prompt.isDue)
        let asked = clock.date
        for _ in 0..<days {
            clock.advance(days: 1)
            prompt.used()
        }
        clock.date = asked + total * 24 * 3600
        #expect(prompt.isDue == due)
    }

    /// The link in Settings, before the window was ever shown.
    @Test func openingTheLinkFirstCountsAsAsking() {
        prompt.launched()
        prompt.asked()
        use(days: 5, total: 14)
        #expect(!prompt.isDue)
        clock.advance(days: 351)
        #expect(prompt.isDue)
    }

    @Test func aDayAlreadyCountedIsNotCountedAgainAfterAsking() {
        prompt.used()
        prompt.asked()
        prompt.used()
        #expect(usageDays == 0)
    }

    /// The Mac's clock was ahead, then corrected: the wait starts from now, not from that date.
    @Test(arguments: ["donation.firstLaunch", "donation.lastAsked", "donation.lastOtherWindow"])
    func aDateInTheFutureBecomesNow(_ key: String) {
        defaults.set(clock.date + 3650 * 24 * 3600, forKey: key)
        prompt.launched()
        #expect(defaults.object(forKey: key) as? Date == clock.date)
    }

    /// Corrected while Stelix keeps running: no launch to notice it.
    @Test func aClockCorrectedWithoutALaunchStartsTheWaitFromTheFirstLook() {
        let real = clock.date
        clock.advance(days: 1000)
        use(days: 5, total: 5)
        clock.date = real
        #expect(!prompt.isDue)
        clock.advance(days: 14)
        #expect(prompt.isDue)
    }

    @Test func theFirstLaunchIsKept() {
        let first = clock.date
        prompt.launched()
        clock.advance(days: 3)
        prompt.launched()
        #expect(defaults.object(forKey: "donation.firstLaunch") as? Date == first)
    }
}
