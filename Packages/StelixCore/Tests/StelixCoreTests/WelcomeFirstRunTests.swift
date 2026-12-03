// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

struct WelcomeFirstRunTests {
    private func withDefaults(_ body: (UserDefaults) -> Void) throws {
        let name = "stelix.tests.welcome.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        body(defaults)
    }

    @Test func aNewInstallOpensIt() throws {
        try withDefaults { #expect(WelcomeFirstRun(defaults: $0).shouldOpen) }
    }

    /// Someone who updates from a version without it, to whichever one: it opens, once.
    @Test func whatEarlierVersionsSavedDoesNotCount() throws {
        try withDefaults { defaults in
            defaults.set(Date(), forKey: "updates.lastCheck")
            defaults.set("high", forKey: "studio.level")
            #expect(WelcomeFirstRun(defaults: defaults).shouldOpen)
        }
    }

    @Test func openingItIsEnough() throws {
        try withDefaults { defaults in
            WelcomeFirstRun(defaults: defaults).markOpened()
            #expect(!WelcomeFirstRun(defaults: defaults).shouldOpen)
            #expect(defaults.bool(forKey: "welcome.seen"))
        }
    }
}
