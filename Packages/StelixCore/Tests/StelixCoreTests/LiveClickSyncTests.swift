// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

struct LiveClickSyncTests {
    /// The state between two calls, in a class so that `#expect` can call it.
    private final class Box {
        private var sync = LiveClickSync()
        func shows(clickOn: Bool = true, musicSincePause: Double? = nil, syncing: Bool = true, now: Double) -> Bool {
            sync.shows(clickOn: clickOn, musicSincePause: musicSincePause, syncing: syncing, now: now)
        }
    }

    private let sync = Box()

    @Test func itShowsWhileTheClickSyncs() {
        #expect(sync.shows(now: 100))
        #expect(sync.shows(now: 107))
        #expect(!sync.shows(syncing: false, now: 107.05))
    }

    /// Not in sync: the note goes after 15 s, and stays away.
    @Test func itGoesAfterFifteenSeconds() {
        #expect(LiveClickSync.seconds == 15)
        #expect(sync.shows(now: 100))
        #expect(sync.shows(now: 114.95))
        #expect(!sync.shows(now: 115))
        #expect(!sync.shows(now: 300))
    }

    @Test func notWithTheClickMuted() {
        #expect(!sync.shows(clickOn: false, now: 100))
    }

    /// Unmuting syncs again: 15 s from there.
    @Test func unmutingStartsTheSecondsAgain() {
        _ = sync.shows(now: 100)
        #expect(!sync.shows(now: 120))
        #expect(!sync.shows(clickOn: false, now: 121))
        #expect(sync.shows(now: 130))
        #expect(sync.shows(now: 144))
        #expect(!sync.shows(now: 145))
    }

    /// Out of sync again, as with the next song without a pause: 15 s from there; not while it never got in sync.
    @Test func syncingAgainStartsTheSecondsAgain() {
        #expect(sync.shows(now: 100))
        #expect(!sync.shows(syncing: false, now: 108))
        #expect(sync.shows(now: 200))
        #expect(!sync.shows(now: 215))
        #expect(!sync.shows(now: 400))
    }

    /// Nothing plays, nothing to sync with: the seconds count from the music after the pause.
    @Test func aPauseHidesItUntilTheMusicIsBack() {
        _ = sync.shows(now: 100)
        #expect(!sync.shows(musicSincePause: 0, now: 105))
        #expect(!sync.shows(musicSincePause: 0, now: 160))
        #expect(sync.shows(musicSincePause: 0.05, now: 160.05))
        #expect(sync.shows(musicSincePause: 14.9, now: 174.95))
        #expect(!sync.shows(musicSincePause: 15.1, now: 175.1))
    }
}
