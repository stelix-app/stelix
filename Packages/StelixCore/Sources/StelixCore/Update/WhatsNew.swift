// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// The notes of the version now running, for whoever got it without a window: shown once, at the
/// first launch after an update that installed by itself.
public struct WhatsNew: Equatable, Sendable {
    public let version: AppVersion
    public let notes: ReleaseNotes
    public let notesURL: URL

    /// The version whose notes were last in a window: `UpdateCenter.notesShown`, or this.
    static let seenKey = "updates.notesSeen"

    /// Reads the record the update left in `work`, so before `UpdateCenter.clearLeftovers` removes it. Nil
    /// unless its version is the one running and its notes were never on screen. They count as seen from now.
    public static func take(work: URL, current: AppVersion, defaults: UserDefaults) -> WhatsNew? {
        guard let update = UpdateRecord.read(in: work)?.update, update.version == current, let notes = update.notes,
              defaults.string(forKey: seenKey).flatMap(AppVersion.init) != current
        else { return nil }
        defaults.set(current.description, forKey: seenKey)
        return WhatsNew(version: current, notes: notes, notesURL: update.notesURL)
    }
}
