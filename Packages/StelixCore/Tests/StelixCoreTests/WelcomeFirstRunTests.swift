// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

struct WelcomeFirstRunTests {
    private let defaults = MemoryDefaults()
    private var firstRun: WelcomeFirstRun { WelcomeFirstRun(defaults: defaults) }

    @Test(arguments: [true, false]) func aNewInstallOpensItAll(_ consent: Bool) {
        #expect(firstRun.opening(consent: consent) == .all)
    }

    /// Someone who updates from a version without it, to whichever one: it opens, once.
    @Test func whatEarlierVersionsSavedDoesNotCount() {
        defaults.set(Date(), forKey: "updates.lastCheck")
        defaults.set("high", forKey: "studio.level")
        #expect(firstRun.opening(consent: false) == .all)
    }

    @Test func openingItIsEnough() {
        firstRun.markOpened(.all)
        #expect(firstRun.opening(consent: false) == nil)
        #expect(defaults.bool(forKey: "welcome.seen"))
    }

    /// The app quit, or crashed, before the question: the question alone, once.
    @Test func whoNeverGotToTheConsentIsAskedOnce() {
        firstRun.markOpened(.all)
        #expect(firstRun.opening(consent: true) == .consentOnly)
        firstRun.markOpened(.consentOnly)
        #expect(firstRun.opening(consent: true) == nil)
    }

    /// Seen and closed without an answer: not asked again.
    @Test func whoSawTheConsentIsNotAskedAgain() {
        firstRun.markOpened(.all)
        firstRun.markConsentSeen()
        #expect(firstRun.opening(consent: true) == nil)
    }

    /// With no statistics, or an answer already given in Settings.
    @Test func withNothingToAskItStaysClosed() {
        firstRun.markOpened(.all)
        #expect(firstRun.opening(consent: false) == nil)
    }

    /// A build without statistics first, then one with them.
    @Test func whoSawTheSlidesWithoutTheConsentIsAskedLater() {
        firstRun.markOpened(.all)
        #expect(firstRun.opening(consent: false) == nil)
        #expect(firstRun.opening(consent: true) == .consentOnly)
    }
}
