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

    private func firstRun(_ defaults: UserDefaults, _ version: String, usedBefore: Bool) -> WelcomeFirstRun {
        WelcomeFirstRun(defaults: defaults, version: AppVersion(version), usedBefore: usedBefore)
    }

    @Test(arguments: ["1.2.0", "1.2.1", "1.3.0", "2.0.0"]) func aNewInstallOpensIt(version: String) throws {
        try withDefaults { #expect(firstRun($0, version, usedBefore: false).shouldOpen) }
    }

    /// 1.2.0 brings the window: whoever updates to it sees it too.
    @Test func updatingToTheVersionThatBringsItOpensIt() throws {
        try withDefaults { #expect(firstRun($0, "1.2.0", usedBefore: true).shouldOpen) }
    }

    @Test(arguments: ["1.2.1", "1.3.0", "1.10.0", "2.0.0"]) func updatingToALaterOneDoesNot(version: String) throws {
        try withDefaults { #expect(!firstRun($0, version, usedBefore: true).shouldOpen) }
    }

    @Test func openingItIsEnough() throws {
        try withDefaults { defaults in
            firstRun(defaults, "1.2.0", usedBefore: false).markOpened()
            #expect(!firstRun(defaults, "1.2.0", usedBefore: false).shouldOpen)
            #expect(!firstRun(defaults, "1.2.0", usedBefore: true).shouldOpen)
            #expect(!firstRun(defaults, "1.3.0", usedBefore: true).shouldOpen)
            #expect(defaults.bool(forKey: "welcome.seen"))
        }
    }

    // MARK: - Used before

    @Test func aMacThatNeverHadItWasNotUsedBefore() throws {
        try withDefaults { #expect(!WelcomeFirstRun.usedBefore(defaults: $0, supportFolder: Self.missing)) }
    }

    /// What every earlier version leaves: the first check for updates, or any choice.
    @Test(arguments: ["updates.lastCheck", "updates.automatic", "live.level", "studio.level", "live.mix",
                      "soloHintSeen", "models.allOfferClosed", "audioCaptureConfirmed"])
    func aSavedPreferenceIsAMacThatHadIt(key: String) throws {
        try withDefaults { defaults in
            defaults.set(true, forKey: key)
            #expect(WelcomeFirstRun.usedBefore(defaults: defaults, supportFolder: Self.missing))
        }
    }

    /// What AppKit writes by itself on a first launch says nothing.
    @Test func otherKeysDoNotCount() throws {
        try withDefaults { defaults in
            defaults.set(120, forKey: "NSStatusItem Preferred Position Item-0")
            #expect(!WelcomeFirstRun.usedBefore(defaults: defaults, supportFolder: Self.missing))
        }
    }

    @Test func modelsAlreadyDownloadedCount() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "stelix-welcome-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try withDefaults { #expect(WelcomeFirstRun.usedBefore(defaults: $0, supportFolder: folder)) }
    }

    private static let missing = FileManager.default.temporaryDirectory.appending(path: "stelix-missing-\(UUID().uuidString)")
}
