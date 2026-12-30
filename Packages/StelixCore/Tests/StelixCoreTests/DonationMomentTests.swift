// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

struct DonationMomentTests {
    private static let quiet = DonationMoment(panelOpen: false, liveSelected: false, studioBusy: false,
                                              updateWaiting: false, otherWindowOpen: false, quitting: false)

    @Test func withNothingGoingOnItIsFree() {
        #expect(Self.quiet.isFree)
    }

    @Test(arguments: [\DonationMoment.panelOpen, \.liveSelected, \.studioBusy, \.updateWaiting, \.otherWindowOpen,
                      \.quitting] as [WritableKeyPath<DonationMoment, Bool> & Sendable])
    func anyOfThemIsEnoughToWait(_ reason: WritableKeyPath<DonationMoment, Bool> & Sendable) {
        var moment = Self.quiet
        moment[keyPath: reason] = true
        #expect(!moment.isFree)
    }
}
