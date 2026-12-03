// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

/// Whether the app says that the Live click is getting in sync: while the click plays, some music is there and the
/// planner is syncing (`LiveClickPlanner.isSyncing`), for `seconds` at most. It starts again after a pause, when the
/// click is unmuted out of sync, or when it falls out of sync.
public struct LiveClickSync: Sendable, Equatable {
    public static let seconds = 15.0

    /// When this search began; `nil` while there is none.
    private var since: Double?

    public init() {}

    /// At `now` (seconds of any clock). `musicSincePause`: 0 during a pause (`LivePauseWatch`).
    public mutating func shows(clickOn: Bool, musicSincePause: Double?, syncing: Bool, now: Double) -> Bool {
        guard clickOn, syncing, musicSincePause != 0 else {
            since = nil
            return false
        }
        let start = since ?? now
        since = start
        return now - start < Self.seconds
    }
}
