// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// The welcome window opens by itself once per user: to whoever opens Stelix for the first time and, in
/// the version that brings it, also to whoever updates from an earlier one. Opening it is enough, even
/// if it is closed (or the app quits) half way. Later updates only have their notes.
public struct WelcomeFirstRun {
    static let seenKey = "welcome.seen"
    /// The version that brings the window, and the last to show it to whoever updates.
    static let introduced = AppVersion("1.2.0")!
    /// Saved by the versions before it: the first check for updates writes one, the others are choices.
    static let earlierKeys = ["updates.lastCheck", "updates.automatic", "live.level", "studio.level", "live.mix",
                              "soloHintSeen", "models.allOfferClosed", "audioCaptureConfirmed"]

    private let defaults: UserDefaults
    private let version: AppVersion?
    private let usedBefore: Bool

    public init(defaults: UserDefaults, version: AppVersion?, usedBefore: Bool) {
        self.defaults = defaults
        self.version = version
        self.usedBefore = usedBefore
    }

    /// Whether this user has had Stelix before. Asked at launch, before anything of this launch is saved.
    /// - Parameter supportFolder: Stelix's folder in Application Support, where the models are.
    public static func usedBefore(defaults: UserDefaults, supportFolder: URL) -> Bool {
        earlierKeys.contains { defaults.object(forKey: $0) != nil }
            || FileManager.default.fileExists(atPath: supportFolder.path)
    }

    public var shouldOpen: Bool {
        guard !defaults.bool(forKey: Self.seenKey) else { return false }
        guard usedBefore else { return true }
        return version.map { $0 <= Self.introduced } ?? false
    }

    public func markOpened() {
        defaults.set(true, forKey: Self.seenKey)
    }
}
