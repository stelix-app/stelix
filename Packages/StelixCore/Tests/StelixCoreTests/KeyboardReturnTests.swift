// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

struct KeyboardReturnTests {
    @Test func withNothingLeftToTypeIntoItIsGivenBack() {
        #expect(KeyboardReturn.isDue(active: true, panelOpen: false, holdingWindows: 0))
    }

    /// The welcome window stays when the update window closes, and the other way around.
    @Test func anotherWindowThatHasItKeepsIt() {
        #expect(!KeyboardReturn.isDue(active: true, panelOpen: false, holdingWindows: 1))
    }

    @Test func theOpenPanelKeepsIt() {
        #expect(!KeyboardReturn.isDue(active: true, panelOpen: true, holdingWindows: 0))
    }

    @Test func anInactiveAppHasNothingToGiveBack() {
        #expect(!KeyboardReturn.isDue(active: false, panelOpen: false, holdingWindows: 0))
    }
}
