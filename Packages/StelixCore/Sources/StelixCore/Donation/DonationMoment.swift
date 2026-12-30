// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

/// Whether the donation window can open now without getting in the way. Stems left in the Studio don't count:
/// the window doesn't touch them.
public struct DonationMoment: Equatable, Sendable {
    public var panelOpen: Bool
    /// Chosen, whatever its state: before sleep and after an error too.
    public var liveSelected: Bool
    /// Recording, separating, playing or saving.
    public var studioBusy: Bool
    /// A newer version waits for an answer: it goes first.
    public var updateWaiting: Bool
    public var otherWindowOpen: Bool
    public var quitting: Bool

    public init(panelOpen: Bool, liveSelected: Bool, studioBusy: Bool, updateWaiting: Bool, otherWindowOpen: Bool,
                quitting: Bool) {
        self.panelOpen = panelOpen
        self.liveSelected = liveSelected
        self.studioBusy = studioBusy
        self.updateWaiting = updateWaiting
        self.otherWindowOpen = otherWindowOpen
        self.quitting = quitting
    }

    public var isFree: Bool {
        !(panelOpen || liveSelected || studioBusy || updateWaiting || otherWindowOpen || quitting)
    }
}
