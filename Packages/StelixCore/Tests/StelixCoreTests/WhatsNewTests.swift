// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

@MainActor struct WhatsNewTests {
    let defaults = UserDefaults(suiteName: "WhatsNewTests-\(UUID().uuidString)")!
    let work = FileManager.default.temporaryDirectory.appending(path: "WhatsNewTests-\(UUID().uuidString)")

    private func release(_ version: String, body: String? = "Something new.") -> AvailableUpdate {
        let page = URL(string: "https://github.com/someone/Stelix/releases/tag/\(version)")!
        return AvailableUpdate(version: AppVersion(version)!, notesURL: page, published: nil,
                               dmg: .init(name: "Stelix.dmg", url: page, size: 1, sha256: nil), body: body)
    }

    /// What an update leaves behind: its record, beside the old app.
    private func updated(to version: String, body: String? = "Something new.") throws {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try UpdateRecord(release(version, body: body), staged: Date()).write(in: work)
    }

    private func take(_ current: String) -> WhatsNew? {
        WhatsNew.take(work: work, current: AppVersion(current)!, defaults: defaults)
    }

    @Test func silentUpdateShowsItsNotesOnce() throws {
        try updated(to: "1.1")
        let news = try #require(take("1.1"))
        #expect(news.version == AppVersion("1.1"))
        #expect(news.notes == release("1.1").notes)
        #expect(news.notesURL == release("1.1").notesURL)
        #expect(take("1.1") == nil)
    }

    @Test func aRecordOfAnotherVersionShowsNothing() throws {
        // Still to install, or older than an app put there by hand.
        try updated(to: "1.1")
        #expect(take("1.0") == nil)
        #expect(take("1.2") == nil)
    }

    @Test func aFreshInstallShowsNothing() {
        #expect(take("1.1") == nil)
    }

    @Test func emptyNotesShowNothing() throws {
        try updated(to: "1.1", body: nil)
        #expect(take("1.1") == nil)
        try updated(to: "1.1", body: "  \n")
        #expect(take("1.1") == nil)
    }

    /// The update window showed them before Install and Restart.
    @Test func notesAlreadySeenAreNotShownAgain() async throws {
        let source = UpdateCenterTests.Source()
        source.set(UpdateCenterTests.release("1.1", body: "Something new."))
        let center = UpdateCenter(current: AppVersion("1.0")!, source: source, fetcher: UpdateCenterTests.Fetcher(),
                                  verifier: nil, installer: nil, defaults: defaults, downloads: work, work: work)
        center.notesShown()
        await center.checkNow()
        try updated(to: "1.1")
        center.notesShown()
        #expect(take("1.1") == nil)
        // The next version's are new again.
        try updated(to: "1.2")
        #expect(take("1.2") != nil)
    }
}
