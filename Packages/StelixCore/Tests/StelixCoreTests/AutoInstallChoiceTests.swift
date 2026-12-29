// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

/// The welcome window's checkbox for the automatic updates.
@MainActor struct AutoInstallChoiceTests {
    let defaults = UserDefaults(suiteName: "AutoInstallChoiceTests-\(UUID().uuidString)")!

    private func updates(_ policy: UpdatePolicy) -> UpdateCenter {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AutoInstallChoiceTests-\(UUID().uuidString)")
        let center = UpdateCenter(current: AppVersion("1.0")!, source: UpdateCenterTests.Source(),
                                  fetcher: UpdateCenterTests.Fetcher(), verifier: nil, installer: nil,
                                  defaults: defaults, downloads: folder, work: folder)
        center.policy = policy
        return center
    }

    @Test func thereIsNoneWithoutAnUpdateCheck() {
        #expect(AutoInstallChoice(updates: nil) == nil)
    }

    @Test func thereIsNoneWhenTheyAlreadyInstallByThemselves() {
        #expect(AutoInstallChoice(updates: updates(.install)) == nil)
    }

    @Test(arguments: [UpdatePolicy.notify, .off]) func itStartsEmptyAndChangesNothing(_ policy: UpdatePolicy) throws {
        let center = updates(policy)
        let choice = try #require(AutoInstallChoice(updates: center))
        #expect(!choice.isOn)
        #expect(center.policy == policy)
    }

    @Test(arguments: [UpdatePolicy.notify, .off])
    func uncheckingGoesBackToTheChoiceBefore(_ policy: UpdatePolicy) throws {
        let center = updates(policy)
        let choice = try #require(AutoInstallChoice(updates: center))
        choice.isOn = true
        #expect(choice.isOn)
        #expect(UpdatePolicy.stored(in: defaults) == .install)
        choice.isOn = false
        #expect(!choice.isOn)
        #expect(UpdatePolicy.stored(in: defaults) == policy)
    }

    /// Settings can be opened while the welcome window is up: the choice made there is the one to go back to.
    @Test func uncheckingGoesBackToWhatWasThereWhenItWasChecked() throws {
        let center = updates(.notify)
        let choice = try #require(AutoInstallChoice(updates: center))
        center.policy = .off
        choice.isOn = true
        choice.isOn = false
        #expect(center.policy == .off)
    }
}
