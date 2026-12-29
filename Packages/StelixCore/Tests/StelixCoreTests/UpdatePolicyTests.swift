// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

@MainActor struct UpdatePolicyTests {
    let defaults = UserDefaults(suiteName: "UpdatePolicyTests-\(UUID().uuidString)")!

    private func make() -> UpdateCenter {
        let folder = FileManager.default.temporaryDirectory.appending(path: "UpdatePolicyTests-\(UUID().uuidString)")
        return UpdateCenter(current: AppVersion("1.0")!, source: UpdateCenterTests.Source(),
                            fetcher: UpdateCenterTests.Fetcher(), verifier: nil, installer: nil, defaults: defaults,
                            downloads: folder, work: folder)
    }

    @Test func startsByNotifying() {
        #expect(UpdatePolicy.stored(in: defaults) == .notify)
        #expect(make().policy == .notify)
    }

    @Test func theOldSwitchOffStaysOff() {
        defaults.set(false, forKey: "updates.automatic")
        #expect(UpdatePolicy.stored(in: defaults) == .off)
    }

    @Test func theOldSwitchOnNotifies() {
        defaults.set(true, forKey: "updates.automatic")
        #expect(UpdatePolicy.stored(in: defaults) == .notify)
    }

    @Test func theChoiceWinsOverTheOldSwitch() {
        defaults.set(false, forKey: "updates.automatic")
        make().policy = .install
        #expect(make().policy == .install)
    }

    @Test func anUnknownValueNotifies() {
        defaults.set("weekly", forKey: "updates.policy")
        #expect(UpdatePolicy.stored(in: defaults) == .notify)
    }
}
