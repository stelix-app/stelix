// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import StelixCore

@MainActor struct UpdateCenterTests {
    nonisolated static let twoDays: TimeInterval = 2 * 24 * 3600
    nonisolated static let dmgBytes = Data(repeating: 7, count: 4_096)
    nonisolated static var dmgDigest: String { SHA256.hash(data: dmgBytes).map { String(format: "%02x", $0) }.joined() }

    nonisolated static func release(_ tag: String, digest: String? = dmgDigest, size: Int = dmgBytes.count,
                                    body: String? = nil) -> Data {
        let asset: [String: Any] = [
            "name": "Stelix-\(tag).dmg", "size": size, "digest": digest.map { "sha256:" + $0 } ?? NSNull(),
            "browser_download_url": "https://github.com/someone/Stelix/releases/download/\(tag)/Stelix.dmg",
        ]
        let object: [String: Any] = [
            "tag_name": tag, "body": body ?? NSNull(), "draft": false, "prerelease": false, "assets": [asset],
            "html_url": "https://github.com/someone/Stelix/releases/tag/\(tag)", "published_at": "2026-12-02T10:30:00Z",
        ]
        return try! JSONSerialization.data(withJSONObject: object)
    }

    final class Source: ReleaseSource, @unchecked Sendable {
        let answer = Mutex<Result<Data?, any Error>>(.success(nil))
        let calls = Mutex(0)
        /// While true the answer waits, as a slow GitHub would.
        let hold = Mutex(false)
        func latest() async throws -> Data? {
            calls.withLock { $0 += 1 }
            while hold.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
            return try answer.withLock { $0 }.get()
        }
        func set(_ data: Data?) { answer.withLock { $0 = .success(data) } }
        func fail() { answer.withLock { $0 = .failure(URLError(.notConnectedToInternet)) } }
    }

    final class Fetcher: ModelFetcher, @unchecked Sendable {
        let bytes = Mutex(UpdateCenterTests.dmgBytes)
        let failure = Mutex<(any Error)?>(nil)
        let hang = Mutex(false)
        /// While true a finished fetch does not return yet: the file is already written.
        let holdAfterWrite = Mutex(false)
        let started = AsyncStream<Void>.makeStream()
        let fetched = Mutex(0)
        func fetch(_ url: URL, expectedSize: Int64, to destination: URL,
                   progress: @escaping @Sendable (Int64) -> Void) async throws {
            started.continuation.yield()
            fetched.withLock { $0 += 1 }
            if hang.withLock({ $0 }) {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([1, 2, 3]).write(to: destination)
                while true { try await Task.sleep(for: .milliseconds(5)) }
            }
            if let failure = failure.withLock({ $0 }) { throw failure }
            let data = bytes.withLock { $0 }
            try data.write(to: destination)
            progress(Int64(data.count))
            while holdAfterWrite.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
        }
    }

    final class Verifier: DiskImageVerifying, @unchecked Sendable {
        let failure = Mutex<DiskImageCheckError?>(nil)
        let checked = Mutex<[AppVersion]>([])
        /// How many of the next checks wait for `released`, which a Cancel does not stop, as with hdiutil.
        let held = Mutex(0)
        let released = Mutex(false)
        let finished = Mutex(0)
        /// What `validate` finds in the staged copy just before the swap.
        let invalid = Mutex(false)
        func validate(_ bundle: URL, version: AppVersion) throws {
            if invalid.withLock({ $0 }) { throw DiskImageCheckError.signature }
        }
        /// The "app" it stages is a folder with the version in a file.
        func stage(_ dmg: URL, version: AppVersion, to folder: URL) async throws {
            #expect(FileManager.default.fileExists(atPath: dmg.path))
            checked.withLock { $0.append(version) }
            let wait = held.withLock { count -> Bool in
                guard count > 0 else { return false }
                count -= 1
                return true
            }
            if wait {
                await Task.detached { [self] in
                    while !self.released.withLock({ $0 }) { usleep(1_000) }
                }.value
            }
            defer { finished.withLock { $0 += 1 } }
            if let failure = failure.withLock({ $0 }) { throw failure }
            try UpdateCenterTests.makeApp(folder, version.description)
        }
    }

    final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    let source = Source()
    let fetcher = Fetcher()
    /// Only for the downloads nobody clicked.
    let quiet = Fetcher()
    let verifier = Verifier()
    let clock = Clock()
    let defaults: UserDefaults
    let suite = "UpdateCenterTests-\(UUID().uuidString)"
    let root: URL

    init() {
        defaults = UserDefaults(suiteName: suite)!
        root = FileManager.default.temporaryDirectory.appending(path: suite)
    }

    var downloads: URL { root.appending(path: "Downloads") }
    var work: URL { root.appending(path: "Work") }
    var staged: URL { work.appending(path: "staged") }
    /// The installed app.
    var app: URL { root.appending(path: "Applications/Stelix.app") }

    nonisolated static func makeApp(_ folder: URL, _ version: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(version.utf8).write(to: folder.appending(path: "version"))
    }

    /// The version in an "app" folder, nil when it isn't there.
    func version(_ folder: URL) -> String? {
        FileManager.default.contents(atPath: folder.appending(path: "version").path).map { String(decoding: $0, as: UTF8.self) }
    }

    func make(_ current: String = "1.0") -> UpdateCenter {
        try? Self.makeApp(app, current)
        return UpdateCenter(current: AppVersion(current)!, source: source, fetcher: fetcher, quietFetcher: quiet,
                            verifier: verifier,
                            installer: UpdateInstaller(target: app, verifier: verifier),
                            defaults: defaults, downloads: downloads, work: work, now: { [clock] in clock.now })
    }

    /// As at the next launch: what the last one left is looked at first.
    func relaunched(_ current: String = "1.0") -> UpdateCenter {
        let center = make(current)
        center.clearLeftovers()
        return center
    }

    func files(_ dir: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.sorted() ?? []
    }

    // MARK: - Checking

    @Test func checksAtMostOnceADay() async {
        source.set(Self.release("v1.0"))
        let center = make()
        await center.checkIfDue()
        await center.checkIfDue()
        #expect(source.calls.withLock { $0 } == 1)
        clock.now += 23 * 3600
        await center.checkIfDue()
        #expect(source.calls.withLock { $0 } == 1)
        clock.now += 2 * 3600
        await center.checkIfDue()
        #expect(source.calls.withLock { $0 } == 2)
        // The day counts across launches.
        await make().checkIfDue()
        #expect(source.calls.withLock { $0 } == 2)
    }

    /// A clock once set ahead must not stop the checks until that date.
    @Test func aLastCheckInTheFutureIsDue() async {
        defaults.set(clock.now.addingTimeInterval(365 * 24 * 3600), forKey: UpdateCenter.lastCheckKey)
        source.set(Self.release("v1.0"))
        await make().checkIfDue()
        #expect(source.calls.withLock { $0 } == 1)
    }

    /// Check Now while the automatic check waits for GitHub: Checking… at once, then the outcome of
    /// that same answer, with one request.
    @Test func checkNowDuringTheAutomaticCheckSaysHowItWent() async {
        source.set(Self.release("v1.0"))
        source.hold.withLock { $0 = true }
        let center = make()
        let automatic = Task { await center.checkIfDue() }
        for _ in 0..<400 where source.calls.withLock({ $0 }) == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        let manual = Task { await center.checkNow() }
        for _ in 0..<400 where center.check != .checking { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(center.check == .checking)
        source.hold.withLock { $0 = false }
        await automatic.value
        await manual.value
        #expect(center.check == .upToDate)
        #expect(source.calls.withLock { $0 } == 1)
    }

    @Test func checkNowDuringTheAutomaticCheckWaitsForTheVersion() async {
        source.set(Self.release("v1.1"))
        source.hold.withLock { $0 = true }
        let center = make()
        let automatic = Task { await center.checkIfDue() }
        for _ in 0..<400 where source.calls.withLock({ $0 }) == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        let manual = Task { await center.checkNow() }
        try? await Task.sleep(for: .milliseconds(20))
        source.hold.withLock { $0 = false }
        await manual.value
        // Check Now's answer is the automatic check's: the version is there when it returns.
        #expect(center.available?.version == AppVersion("1.1"))
        await automatic.value
    }

    @Test func automaticOffNeverChecksButCheckNowDoes() async {
        source.set(Self.release("v1.1"))
        let center = make()
        center.policy = .off
        #expect(make().policy == .off)
        await center.checkIfDue()
        #expect(source.calls.withLock { $0 } == 0)
        #expect(center.available == nil)
        await center.checkNow()
        #expect(center.available?.version == AppVersion("1.1"))
    }

    @Test func offersOnlyANewerVersion() async {
        let center = make("1.1")
        for tag in ["v1.0", "v1.1", "1.1.0"] {
            source.set(Self.release(tag))
            await center.checkNow()
            #expect(center.available == nil, "\(tag)")
            #expect(center.check == .upToDate)
        }
        source.set(Self.release("v1.1.1"))
        await center.checkNow()
        #expect(center.available?.version == AppVersion("1.1.1"))
        #expect(center.showsDot)
        #expect(center.stage == .offer)
        #expect(center.check == .idle)
    }

    @Test func noReleaseYetIsUpToDate() async {
        source.set(nil)
        let center = make()
        await center.checkNow()
        #expect(center.available == nil)
        #expect(center.check == .upToDate)
    }

    @Test func aFailedCheckIsRetriedAndOnlyCheckNowSaysSo() async {
        source.fail()
        let center = make()
        await center.checkIfDue()
        #expect(center.check == .idle)
        await center.checkIfDue()
        #expect(source.calls.withLock { $0 } == 2)
        await center.checkNow()
        #expect(center.check == .failed)
        source.set(Self.release("v1.1"))
        await center.checkNow()
        #expect(center.available != nil)
        #expect(center.check == .idle)
    }

    @Test func aMalformedAnswerIsAFailedCheck() async {
        source.set(Data("<html>rate limited</html>".utf8))
        let center = make()
        await center.checkNow()
        #expect(center.check == .failed)
        #expect(center.available == nil)
    }

    // MARK: - Later and Skip This Version

    @Test func skipHidesUntilTheNextVersion() async {
        source.set(Self.release("v1.1"))
        let center = make()
        await center.checkNow()
        center.skip()
        #expect(!center.showsDot)
        #expect(center.stage == .offer)
        // Remembered across launches, and long after.
        let again = make()
        await again.checkIfDue()
        clock.now += 30 * 24 * 3600
        await again.checkIfDue()
        #expect(again.available != nil)
        #expect(!again.showsDot)
        source.set(Self.release("v1.2"))
        clock.now += 25 * 3600
        await again.checkIfDue()
        #expect(again.showsDot)
    }

    @Test func laterHidesForTwoDays() async {
        source.set(Self.release("v1.1"))
        let center = make()
        await center.checkNow()
        center.later()
        #expect(!center.showsDot)
        // A day and more: the daily check finds the same version, still put off.
        clock.now += 47 * 3600
        await center.checkIfDue()
        #expect(!center.showsDot)
        // Remembered across launches, Check Now included.
        let again = make()
        await again.checkNow()
        #expect(!again.showsDot)
        again.later()
        clock.now += Self.twoDays - 60
        await again.checkIfDue()
        #expect(!again.showsDot)
        // Two days after this press: the hourly call brings it back, without asking GitHub
        // (the last answer is a minute old).
        let calls = source.calls.withLock { $0 }
        clock.now += 120
        await again.checkIfDue()
        #expect(again.showsDot)
        #expect(source.calls.withLock { $0 } == calls)
    }

    @Test func laterEachTimeStartsTwoDaysAgain() async {
        source.set(Self.release("v1.1"))
        let center = make()
        await center.checkNow()
        center.later()
        clock.now += Self.twoDays + 60
        await center.checkIfDue()
        #expect(center.showsDot)
        center.later()
        clock.now += Self.twoDays - 60
        await center.checkIfDue()
        #expect(!center.showsDot)
    }

    @Test func laterDoesNotHideANewerVersion() async {
        source.set(Self.release("v1.1"))
        let center = make()
        await center.checkNow()
        center.later()
        source.set(Self.release("v1.2"))
        clock.now += 25 * 3600
        await center.checkIfDue()
        #expect(center.showsDot)
        #expect(center.available?.version == AppVersion("1.2"))
    }

    @Test func checkNowLeavesAPutOffVersionPutOff() async {
        source.set(Self.release("v1.1"))
        let center = make()
        await center.checkNow()
        center.skip()
        await center.checkNow()
        #expect(!center.showsDot)
        #expect(center.available?.version == AppVersion("1.1"))
    }

    @Test func theNewestVersionAlwaysReplacesTheOneShown() async {
        source.set(Self.release("v1.1", size: 4_096))
        let center = make()
        await center.checkNow()
        center.skip()
        for (tag, size) in [("v1.2", 5_000), ("v1.3", 6_000)] {
            source.set(Self.release(tag, size: size))
            clock.now += 25 * 3600
            await center.checkIfDue()
            #expect(center.available?.version == AppVersion(tag))
            #expect(center.available?.dmg.size == Int64(size), "the size GitHub gives for this file")
            #expect(center.showsDot)
        }
        #expect(center.stage == .offer)
    }

    // MARK: - Window

    /// What `present` was asked, in order.
    final class Presented {
        var calls: [UpdateCenter.Presentation] = []
    }

    func watched(_ center: UpdateCenter) -> Presented {
        let presented = Presented()
        center.present = { presented.calls.append($0) }
        return presented
    }

    @Test func aNewVersionOpensTheWindowOnce() async {
        source.set(Self.release("v1.1"))
        let center = make()
        let presented = watched(center)
        await center.checkIfDue()
        #expect(presented.calls == [.automatic])
        clock.now += 25 * 3600
        await center.checkIfDue()
        #expect(source.calls.withLock { $0 } == 2)
        #expect(presented.calls == [.automatic], "the same version, still on screen or closed by hand")
    }

    @Test func nothingNewOpensNothing() async {
        source.set(Self.release("v1.0"))
        let center = make()
        let presented = watched(center)
        await center.checkIfDue()
        await center.checkNow()
        #expect(presented.calls == [])
    }

    @Test func aPutOffVersionDoesNotOpenIt() async {
        source.set(Self.release("v1.1"))
        let first = make()
        await first.checkIfDue()
        first.skip()
        clock.now += 25 * 3600
        let center = make()
        let presented = watched(center)
        await center.checkIfDue()
        #expect(center.available?.version == AppVersion("1.1"))
        #expect(presented.calls == [])
    }

    /// The hourly call after Later's two days: once, not every hour after.
    @Test func laterReopensOnceWhenTheTwoDaysEnd() async {
        source.set(Self.release("v1.1"))
        let center = make()
        let presented = watched(center)
        await center.checkIfDue()
        center.later()
        clock.now += Self.twoDays + 60
        for _ in 0..<3 {
            await center.checkIfDue()
            clock.now += 3600
        }
        #expect(presented.calls == [.automatic, .automatic])
    }

    @Test func aNewerVersionOpensItAgain() async {
        source.set(Self.release("v1.1"))
        let center = make()
        let presented = watched(center)
        await center.checkIfDue()
        source.set(Self.release("v1.2"))
        clock.now += 25 * 3600
        await center.checkIfDue()
        #expect(presented.calls == [.automatic, .automatic])
        #expect(center.available?.version == AppVersion("1.2"))
    }

    @Test func checkNowOpensItAsRequested() async {
        source.set(Self.release("v1.1"))
        let center = make()
        let presented = watched(center)
        await center.checkNow()
        await center.checkNow()
        #expect(presented.calls == [.requested, .requested])
        center.skip()
        await center.checkNow()
        #expect(presented.calls == [.requested, .requested], "skipped: only the line in Settings")
    }

    @Test func openWindowWorksEvenWhenPutOff() async {
        source.set(Self.release("v1.1"))
        let center = make()
        let presented = watched(center)
        await center.checkIfDue()
        center.skip()
        center.openWindow()
        #expect(presented.calls == [.automatic, .requested])
        #expect(center.putOff)
        #expect(make().isPutOff(AppVersion("1.1")!))
    }

    @Test func openWindowWithoutAVersionDoesNothing() {
        let center = make()
        let presented = watched(center)
        center.openWindow()
        #expect(presented.calls == [])
    }

    @Test func closingIsLater() async {
        source.set(Self.release("v1.1"))
        let center = make()
        let presented = watched(center)
        await center.checkIfDue()
        center.windowClosed()
        #expect(center.putOff)
        #expect(!center.showsDot)
        clock.now += Self.twoDays + 60
        await center.checkIfDue()
        #expect(center.showsDot)
        #expect(presented.calls == [.automatic, .automatic])
    }

    @Test func closingDuringADownloadLeavesIt() async {
        let center = await offered()
        let presented = watched(center)
        fetcher.hang.withLock { $0 = true }
        center.confirmDownload()
        center.windowClosed()
        #expect(center.stage == .downloading(fraction: 0))
        #expect(!center.putOff)
        center.openWindow()
        #expect(presented.calls == [.requested])
        center.cancelDownload()
    }

    @Test func closingTheReadyWindowIsLater() async {
        let center = await ready()
        let presented = watched(center)
        center.windowClosed()
        #expect(center.stage == .ready)
        #expect(center.putOff)
        clock.now += Self.twoDays + 60
        await center.checkIfDue()
        #expect(presented.calls == [.automatic])
        #expect(center.stage == .ready)
    }

    @Test func closingAfterAFailureForgetsIt() async {
        fetcher.failure.withLock { $0 = ModelFetchError.network }
        let center = await offered()
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .failed(.network))
        center.windowClosed()
        #expect(center.stage == .offer)
        #expect(center.putOff)
    }

    @Test func noWindowDuringADownload() async {
        let center = await offered()
        let presented = watched(center)
        fetcher.hang.withLock { $0 = true }
        center.confirmDownload()
        source.set(Self.release("v1.2"))
        clock.now += 25 * 3600
        await center.checkIfDue()
        #expect(presented.calls == [])
        #expect(center.available?.version == AppVersion("1.1"))
        center.cancelDownload()
    }

    // MARK: - By itself

    /// "Install automatically", with `tag` out and the daily check just done.
    private func silent(_ tag: String = "v1.1") async -> (center: UpdateCenter, presented: Presented) {
        source.set(Self.release(tag, body: "Something new."))
        let center = make()
        center.policy = .install
        let presented = watched(center)
        await center.checkIfDue()
        await finish(center)
        return (center, presented)
    }

    @Test func installDownloadsWithoutAWindow() async {
        let (center, presented) = await silent()
        #expect(center.stage == .ready)
        #expect(version(staged) == "1.1")
        #expect(presented.calls == [])
        #expect(!center.showsDot)
        #expect(!center.isPending)
        #expect(quiet.fetched.withLock { $0 } == 1)
        #expect(fetcher.fetched.withLock { $0 } == 0)
    }

    @Test func notifyNeverDownloadsByItself() async {
        for policy in [UpdatePolicy.notify, .off] {
            source.set(Self.release("v1.1"))
            let center = make()
            center.policy = policy
            await center.checkIfDue()
            await center.checkNow()
            clock.now += 25 * 3600
            await center.checkIfDue()
            #expect(center.stage == .offer)
        }
        #expect(quiet.fetched.withLock { $0 } == 0)
        #expect(fetcher.fetched.withLock { $0 } == 0)
    }

    @Test func aClickUsesTheNormalFetcher() async {
        source.set(Self.release("v1.1"))
        let center = make()
        center.policy = .install
        await center.checkNow()
        #expect(center.stage == .offer, "Check Now opens the window: the user decides there")
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .ready)
        #expect(fetcher.fetched.withLock { $0 } == 1)
        #expect(quiet.fetched.withLock { $0 } == 0)
    }

    @Test func quittingInstallsWithoutRelaunch() async {
        let (center, _) = await silent()
        #expect(center.installAtQuit() == .installed(relaunch: false))
        #expect(version(app) == "1.1")
    }

    @Test func quittingInstallsAfterARestartToo() async {
        _ = await silent()
        source.fail()
        let again = relaunched()
        let presented = watched(again)
        await again.checkIfDue()
        #expect(presented.calls == [])
        #expect(!again.showsDot)
        #expect(again.installAtQuit() == .installed(relaunch: false))
    }

    @Test func quittingInstallsNothingOnceTheUserSaysNo() async {
        for policy in [UpdatePolicy.notify, .off] {
            let (center, _) = await silent()
            center.policy = policy
            #expect(center.installAtQuit() == .none, "\(policy)")
            defaults.removeObject(forKey: UpdateCenter.lastCheckKey)
        }
        let (center, _) = await silent()
        center.skip()
        #expect(center.installAtQuit() == .none)
        #expect(relaunched().installAtQuit() == .none)
        #expect(version(app) == "1.0")
    }

    /// "Don't check" with a copy already here: no window about it, now or at the next launch.
    @Test func turningTheChecksOffOpensNothing() async {
        let (center, presented) = await silent()
        center.policy = .off
        await center.checkIfDue()
        #expect(presented.calls == [])
        let again = relaunched()
        let later = watched(again)
        await again.checkIfDue()
        #expect(later.calls == [])
    }

    @Test func goingBackToNotifyOpensTheWindow() async {
        let (center, presented) = await silent()
        center.policy = .notify
        #expect(center.showsDot)
        await center.checkIfDue()
        #expect(presented.calls == [.automatic])
        #expect(center.stage == .ready)
    }

    @Test func aSkippedVersionIsNotDownloaded() async {
        defaults.set("1.1", forKey: UpdateCenter.skippedKey)
        let (center, presented) = await silent()
        #expect(center.stage == .offer)
        #expect(quiet.fetched.withLock { $0 } == 0)
        #expect(presented.calls == [])
    }

    @Test func aNewerVersionIsDownloadedOverTheStagedOne() async {
        let (center, presented) = await silent()
        source.set(Self.release("v1.2"))
        clock.now += 25 * 3600
        await center.checkIfDue()
        await finish(center)
        #expect(center.stage == .ready)
        #expect(version(staged) == "1.2")
        #expect(presented.calls == [])
        #expect(center.installAtQuit() == .installed(relaunch: false))
        #expect(version(app) == "1.2")
    }

    @Test func afterThreeDaysTheWindowOpens() async {
        let (center, presented) = await silent()
        clock.now += 3 * 24 * 3600 - 3600
        await center.checkIfDue()
        #expect(presented.calls == [])
        #expect(!center.isPending)
        clock.now += 3600
        await center.checkIfDue()
        await center.checkIfDue()
        #expect(presented.calls == [.automatic])
        #expect(center.isPending)
        #expect(center.showsDot)
        // Later: two days more, and quitting installs it anyway.
        center.later()
        #expect(!center.showsDot)
        clock.now += Self.twoDays - 60
        await center.checkIfDue()
        #expect(presented.calls == [.automatic])
        clock.now += 120
        await center.checkIfDue()
        #expect(presented.calls == [.automatic, .automatic])
        center.later()
        #expect(center.installAtQuit() == .installed(relaunch: false))
    }

    /// The three days are counted from the copy, not from the launch.
    @Test func theThreeDaysCountAcrossLaunches() async {
        _ = await silent()
        clock.now += 3 * 24 * 3600
        let again = relaunched()
        let presented = watched(again)
        #expect(again.isPending)
        await again.checkIfDue()
        #expect(presented.calls == [.automatic])
    }

    @Test func pendingIsOnlyForTheAutomaticInstallation() async {
        let center = await ready()
        clock.now += 4 * 24 * 3600
        await center.checkIfDue()
        #expect(!center.isPending)
        center.policy = .install
        #expect(center.isPending)
        center.policy = .notify
        #expect(!center.isPending)
    }

    @Test func aNetworkErrorStaysQuiet() async {
        quiet.failure.withLock { $0 = ModelFetchError.network }
        let (center, presented) = await silent()
        #expect(center.stage == .offer)
        #expect(presented.calls == [])
        #expect(!center.showsDot)
        // The hourly call does not try again; the next day's check does.
        clock.now += 3600
        await center.checkIfDue()
        await finish(center)
        #expect(quiet.fetched.withLock { $0 } == 1)
        quiet.failure.withLock { $0 = nil }
        clock.now += 24 * 3600
        await center.checkIfDue()
        await finish(center)
        #expect(center.stage == .ready)
        #expect(presented.calls == [])
    }

    /// Room for the DMG and not for the copy, day after day: said once, not downloaded again every day.
    @Test func aFullDiskOpensTheWindow() async {
        verifier.failure.withLock { $0 = .copy }
        let (center, presented) = await silent()
        #expect(center.stage == .failed(.write))
        #expect(presented.calls == [.automatic])
        center.windowClosed()
        for _ in 0..<3 {
            clock.now += 25 * 3600
            await center.checkIfDue()
            await finish(center)
        }
        #expect(quiet.fetched.withLock { $0 } == 1)
    }

    /// Nothing is downloaded without a click unless the user wants it, also when they change their mind halfway.
    @Test func turningItOffStopsTheQuietDownload() async {
        for policy in [UpdatePolicy.notify, .off] {
            quiet.hang.withLock { $0 = true }
            source.set(Self.release("v1.1"))
            let center = make()
            center.policy = .install
            await center.checkIfDue()
            #expect(center.stage == .downloading(fraction: 0))
            center.policy = policy
            #expect(center.stage == .offer, "\(policy)")
            defaults.removeObject(forKey: UpdateCenter.lastCheckKey)
        }
    }

    @Test func turningItOffLeavesAClickedDownloadAlone() async {
        fetcher.hang.withLock { $0 = true }
        source.set(Self.release("v1.1"))
        let center = make()
        center.policy = .install
        await center.checkNow()
        center.confirmDownload()
        center.policy = .notify
        #expect(center.stage == .downloading(fraction: 0))
        center.cancelDownload()
    }

    @Test func offAndBackStillOpensTheWindowAfterThreeDays() async {
        let (center, presented) = await silent()
        center.policy = .off
        center.policy = .install
        clock.now += 3 * 24 * 3600
        await center.checkIfDue()
        #expect(presented.calls == [.automatic])
    }

    /// Skipped, then downloaded by hand: the user wants it after all.
    @Test func downloadingASkippedVersionInstallsIt() async {
        source.set(Self.release("v1.1"))
        let center = make()
        center.policy = .install
        await center.checkNow()
        center.skip()
        center.confirmDownload()
        await finish(center)
        center.later()
        #expect(center.installAtQuit() == .installed(relaunch: false))
    }

    /// The app was replaced by hand while this one ran: an older staged version must not go over it.
    @Test func aNewerAppOnDiskIsNotDowngraded() async throws {
        let (center, _) = await silent()
        let contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "1.2"], format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        try Self.makeApp(app, "1.2")
        #expect(center.installAtQuit() == .failed(relaunch: false))
        #expect(version(app) == "1.2")
        #expect(files(work).isEmpty)
        let updated = relaunched("1.2")
        #expect(updated.stage == .offer)
        #expect(files(downloads).isEmpty)
    }

    /// The failure of one attempt says nothing about a later copy of the same version.
    @Test func anOldFailureIsNotSaidOfANewCopy() async throws {
        let (center, _) = await silent()
        try FileManager.default.removeItem(at: staged)
        #expect(center.installAtQuit() == .failed(relaunch: false))
        let second = relaunched()
        #expect(second.stage == .offer)
        await second.checkNow()
        second.confirmDownload()
        await finish(second)
        #expect(second.stage == .ready)
        #expect(relaunched().stage == .ready)
    }

    /// The menu bar icon is redrawn when what `showsDot` reads changes.
    @Test func theDotFollowsABadQuietFile() async {
        final class Flag: @unchecked Sendable { var set = false }
        verifier.failure.withLock { $0 = .signature }
        source.set(Self.release("v1.1"))
        let center = make()
        center.policy = .install
        await center.checkIfDue()
        #expect(!center.showsDot)
        let changed = Flag()
        withObservationTracking { _ = center.showsDot } onChange: { changed.set = true }
        await finish(center)
        #expect(center.showsDot)
        #expect(changed.set)
    }

    /// Downloaded with the clock ahead, then set right: the three days start from there.
    @Test func aCopyFromTheFutureStillOpensTheWindowAfterThreeDays() async {
        _ = await silent()
        clock.now -= 30 * 24 * 3600
        let center = relaunched()
        let presented = watched(center)
        await center.checkIfDue()
        #expect(presented.calls.isEmpty)
        clock.now += 3 * 24 * 3600
        await center.checkIfDue()
        #expect(presented.calls == [.automatic])
    }

    @Test func aFolderMadeWritableAgainGetsTheUpdate() async {
        source.set(Self.release("v1.1"))
        let center = make()
        center.policy = .install
        let folder = app.deletingLastPathComponent().path
        chmod(folder, 0o555)
        defer { chmod(folder, 0o755) }
        await center.checkIfDue()
        #expect(center.stage == .offer)
        #expect(center.showsDot)
        #expect(quiet.fetched.withLock { $0 } == 0)
        chmod(folder, 0o755)
        clock.now += 25 * 3600
        await center.checkIfDue()
        await finish(center)
        #expect(center.stage == .ready)
        #expect(!center.showsDot)
    }

    /// Whoever pressed Check Now is looking at the window: it offers Download, nothing starts behind it.
    @Test func checkNowDuringTheAutomaticCheckDownloadsNothing() async {
        source.set(Self.release("v1.1"))
        source.hold.withLock { $0 = true }
        let center = make()
        center.policy = .install
        let presented = watched(center)
        let automatic = Task { await center.checkIfDue() }
        for _ in 0..<400 where source.calls.withLock({ $0 }) == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        let manual = Task { await center.checkNow() }
        for _ in 0..<400 where center.check != .checking { try? await Task.sleep(for: .milliseconds(5)) }
        source.hold.withLock { $0 = false }
        await automatic.value
        await manual.value
        #expect(center.stage == .offer)
        #expect(quiet.fetched.withLock { $0 } == 0)
        #expect(presented.calls == [.requested])
    }

    @Test func aBadFileOpensTheWindow() async {
        verifier.failure.withLock { $0 = .signature }
        let (center, presented) = await silent()
        #expect(center.stage == .failed(.verification))
        #expect(presented.calls == [.automatic])
        #expect(center.showsDot)
        center.windowClosed()
        // Not downloaded by itself again, also at the next launch: it goes on as with "Notify me".
        for _ in 0..<3 {
            clock.now += 25 * 3600
            await center.checkIfDue()
            await finish(center)
        }
        #expect(quiet.fetched.withLock { $0 } == 1)
        #expect(presented.calls == [.automatic, .automatic])
        let again = relaunched()
        clock.now += 25 * 3600
        await again.checkIfDue()
        #expect(quiet.fetched.withLock { $0 } == 1)
        #expect(again.showsDot)
        // A newer version starts afresh.
        verifier.failure.withLock { $0 = nil }
        source.set(Self.release("v1.2"))
        clock.now += 25 * 3600
        await again.checkIfDue()
        await finish(again)
        #expect(again.stage == .ready)
        #expect(quiet.fetched.withLock { $0 } == 2)
    }

    /// Stelix run from the disk image, or in a folder it can't change: a download could only end in
    /// Downloads, a new one each day.
    @Test func anAppThatCannotBeReplacedNotifies() async throws {
        source.set(Self.release("v1.1"))
        let center = make()
        try FileManager.default.removeItem(at: app)
        center.policy = .install
        let presented = watched(center)
        await center.checkIfDue()
        #expect(center.stage == .offer)
        #expect(quiet.fetched.withLock { $0 } == 0)
        #expect(presented.calls == [.automatic])
        #expect(center.showsDot)
    }

    @Test func aFailedSwapAtQuitIsSaidAtTheNextLaunch() async throws {
        let (center, _) = await silent()
        center.later()
        chmod(app.deletingLastPathComponent().path, 0o555)
        defer { chmod(app.deletingLastPathComponent().path, 0o755) }
        #expect(center.installAtQuit() == .failed(relaunch: false))
        let again = relaunched()
        let presented = watched(again)
        await again.checkIfDue()
        #expect(again.stage == .manual(downloads.appending(path: "Stelix-1.1.dmg")))
        #expect(presented.calls == [.automatic])
        // And its DMG does not pile up in Downloads.
        let third = relaunched()
        clock.now += 25 * 3600
        await third.checkIfDue()
        await finish(third)
        #expect(quiet.fetched.withLock { $0 } == 1)
        #expect(files(downloads) == ["Stelix-1.1.dmg"])
    }

    @Test func aDownloadUnderWayInstallsNothing() async {
        quiet.hang.withLock { $0 = true }
        source.set(Self.release("v1.1"))
        let center = make()
        center.policy = .install
        await center.checkIfDue()
        #expect(center.stage == .downloading(fraction: 0))
        #expect(!center.showsDot)
        #expect(center.installAtQuit() == .none)
        center.cancelDownload()
    }

    // MARK: - Download

    private func offered(_ tag: String = "v1.1", digest: String? = dmgDigest) async -> UpdateCenter {
        source.set(Self.release(tag, digest: digest))
        let center = make()
        await center.checkNow()
        return center
    }

    private func finish(_ center: UpdateCenter) async {
        for _ in 0..<500 {
            switch center.stage {
            case .downloading, .verifying: try? await Task.sleep(for: .milliseconds(5))
            default: return
            }
        }
    }

    private func ready(_ tag: String = "v1.1") async -> UpdateCenter {
        let center = await offered(tag)
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .ready)
        return center
    }

    @Test func laterAndSkipResetTheStage() async {
        let center = await offered()
        center.later()
        #expect(center.stage == .offer)
        #expect(!center.showsDot)
        center.confirmDownload()
        await finish(center)
        center.later()
        #expect(center.stage == .ready, "still there to install")
        #expect(version(staged) == "1.1")
        center.skip()
        #expect(center.stage == .offer)
        #expect(files(work).isEmpty, "nobody wants this version any more")
    }

    @Test func aVerifiedDownloadIsReadyToInstall() async {
        let center = await ready()
        #expect(verifier.checked.withLock { $0 } == [AppVersion("1.1")!])
        #expect(files(work) == ["staged", "update.dmg", "update.json"])
        #expect(version(staged) == "1.1")
        #expect(FileManager.default.contents(atPath: work.appending(path: "update.dmg").path) == Self.dmgBytes)
        #expect(files(downloads).isEmpty)
        #expect(version(app) == "1.0", "nothing is replaced yet")
        #expect(center.available?.version == AppVersion("1.1"))
    }

    // MARK: - The staged update at the next launches

    @Test func aRestartFindsTheStagedUpdate() async {
        _ = await ready()
        fetcher.fetched.withLock { $0 = 0 }
        let again = relaunched()
        // Without asking GitHub: it may be offline, or have been asked an hour ago.
        #expect(again.stage == .ready)
        #expect(again.available?.version == AppVersion("1.1"))
        #expect(again.available?.published != nil)
        clock.now += 25 * 3600
        await again.checkIfDue()
        #expect(again.stage == .ready)
        #expect(fetcher.fetched.withLock { $0 } == 0)
        #expect(files(work) == ["staged", "update.dmg", "update.json"])
    }

    @Test func theNotesOfTheStagedUpdateAreKept() async {
        source.set(Self.release("v1.1", body: "Something new."))
        let center = make()
        await center.checkNow()
        center.confirmDownload()
        await finish(center)
        #expect(relaunched().available?.notes == center.available?.notes)
        #expect(center.available?.notes != nil)
    }

    /// The record is written last: without it the copy may be half made.
    @Test func aStagedCopyWithoutRecordIsThrownAway() async throws {
        _ = await ready()
        try FileManager.default.removeItem(at: work.appending(path: "update.json"))
        let again = relaunched()
        #expect(again.stage == .offer)
        #expect(again.available == nil)
        #expect(files(work).isEmpty)
    }

    @Test func aRecordWithoutCopyIsThrownAway() async throws {
        _ = await ready()
        try FileManager.default.removeItem(at: staged)
        #expect(relaunched().available == nil)
        #expect(files(work).isEmpty)
    }

    /// Also what cleans up after an update: the staged folder then holds the old app.
    @Test func aStagedVersionNotNewerIsThrownAway() async {
        _ = await ready()
        for current in ["1.1", "1.2"] {
            let again = relaunched(current)
            #expect(again.available == nil)
            #expect(files(work).isEmpty)
        }
    }

    @Test func aHalfDownloadedFileGoesAndTheStagedCopyStays() async throws {
        _ = await ready()
        try Data([1]).write(to: work.appending(path: "update-9.dmg.partial"))
        try Self.makeApp(work.appending(path: "staged-9"), "half")
        _ = relaunched()
        #expect(files(work) == ["staged", "update.dmg", "update.json"])
    }

    @Test func aNewerVersionReplacesTheStagedOne() async {
        let center = await ready()
        source.set(Self.release("v1.2"))
        clock.now += 25 * 3600
        await center.checkIfDue()
        #expect(center.available?.version == AppVersion("1.2"))
        #expect(center.stage == .offer)
        #expect(files(work).isEmpty)
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .ready)
        #expect(version(staged) == "1.2")
        #expect(UpdateRecord.read(in: work)?.version == "1.2")
    }

    /// The release was withdrawn: nobody should get it any more.
    @Test func aWithdrawnReleaseIsNotInstalled() async {
        let center = await ready()
        source.set(Self.release("v1.0"))
        clock.now += 25 * 3600
        await center.checkIfDue()
        #expect(center.available == nil)
        #expect(files(work).isEmpty)
        #expect(center.installAtQuit() == .none)
    }

    @Test func aFailedCheckKeepsTheStagedCopy() async {
        let center = await ready()
        source.fail()
        clock.now += 25 * 3600
        await center.checkIfDue()
        #expect(center.stage == .ready)
        #expect(version(staged) == "1.1")
    }

    // MARK: - Installing

    @Test func installAtQuitAfterTheClickRelaunches() async {
        let center = await ready()
        var quits = 0
        center.quitToInstall = { quits += 1 }
        center.requestInstall()
        #expect(center.stage == .installing)
        #expect(quits == 1)
        #expect(version(app) == "1.0", "only once the app quits")
        #expect(center.installAtQuit() == .installed(relaunch: true))
        #expect(version(app) == "1.1")
        #expect(version(staged) == "1.0")
        let updated = relaunched("1.1")
        #expect(updated.available == nil)
        #expect(files(work).isEmpty)
        #expect(files(downloads).isEmpty)
    }

    @Test func requestInstallNeedsAReadyUpdate() async {
        let center = await offered()
        center.quitToInstall = { Issue.record("nothing to install") }
        center.requestInstall()
        #expect(center.stage == .offer)
    }

    @Test func nothingChangesTheStageWhileInstalling() async {
        let center = await ready()
        center.requestInstall()
        center.later()
        center.skip()
        center.cancelDownload()
        center.windowClosed()
        center.confirmDownload()
        source.set(Self.release("v1.2"))
        await center.checkNow()
        #expect(center.stage == .installing)
        #expect(!center.putOff)
        #expect(version(staged) == "1.1")
    }

    @Test func quittingWithoutTheClickInstallsNothing() async {
        let center = await ready()
        #expect(center.installAtQuit() == .none)
        #expect(version(app) == "1.0")
        #expect(relaunched().stage == .ready)
    }

    @Test func installPreflightFailureFallsBackToTheDMG() async throws {
        let center = await ready()
        center.quitToInstall = { Issue.record("must not quit") }
        chmod(app.deletingLastPathComponent().path, 0o555)
        defer { chmod(app.deletingLastPathComponent().path, 0o755) }
        center.requestInstall()
        let dmg = downloads.appending(path: "Stelix-1.1.dmg")
        #expect(center.stage == .manual(dmg))
        #expect(FileManager.default.contents(atPath: dmg.path) == Self.dmgBytes)
        #expect(files(work).isEmpty)
        #expect(center.installAtQuit() == .none)
        center.windowClosed()
        #expect(center.stage == .manual(dmg), "Settings brings it back")
        #expect(!center.putOff)
    }

    @Test func withoutDownloadsTheFallbackSaysSo() async throws {
        let center = await ready()
        try Data().write(to: downloads)
        try FileManager.default.removeItem(at: app)
        center.requestInstall()
        #expect(center.stage == .failed(.write))
    }

    @Test func aFailedSwapReopensTheOldApp() async throws {
        let center = await ready()
        center.requestInstall()
        chmod(app.deletingLastPathComponent().path, 0o555)
        defer { chmod(app.deletingLastPathComponent().path, 0o755) }
        #expect(center.installAtQuit() == .failed(relaunch: true))
        #expect(version(app) == "1.0")
        // The old app says what happened, even offline, and only once.
        source.fail()
        let again = relaunched()
        let presented = watched(again)
        await again.checkIfDue()
        #expect(again.stage == .manual(downloads.appending(path: "Stelix-1.1.dmg")))
        #expect(presented.calls == [.automatic])
        #expect(files(work).isEmpty)
        let third = relaunched()
        #expect(third.available == nil)
        #expect(third.stage == .offer)
    }

    /// Changed on disk after the check: the DMG beside it is not to be trusted either. Everything goes, and
    /// the next launch asks GitHub again at once.
    @Test func aStagedCopyNoLongerValidIsThrownAway() async {
        let center = await ready()
        center.requestInstall()
        verifier.invalid.withLock { $0 = true }
        #expect(center.installAtQuit() == .failed(relaunch: true))
        #expect(version(app) == "1.0")
        #expect(files(work).isEmpty)
        #expect(files(downloads).isEmpty)
        let again = relaunched()
        let presented = watched(again)
        await again.checkIfDue()
        #expect(again.stage == .offer)
        #expect(again.available?.version == AppVersion("1.1"))
        #expect(presented.calls == [.automatic])
    }

    @Test func aFileWithTheSameNameIsKept() async throws {
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: downloads.appending(path: "Stelix-1.1.dmg"))
        try Data("mine too".utf8).write(to: downloads.appending(path: "Stelix-1.1 2.dmg"))
        let center = await ready()
        try FileManager.default.removeItem(at: app)
        center.requestInstall()
        let new = downloads.appending(path: "Stelix-1.1 3.dmg")
        #expect(center.stage == .manual(new))
        #expect(FileManager.default.contents(atPath: new.path) == Self.dmgBytes)
        #expect(FileManager.default.contents(atPath: downloads.appending(path: "Stelix-1.1.dmg").path) == Data("mine".utf8))
    }

    @Test func withoutDigestTheSignatureStillDecides() async {
        let center = await offered(digest: nil)
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .ready)
        #expect(verifier.checked.withLock { $0.count } == 1)
    }

    @Test func aWrongDigestDeletesTheFile() async {
        let center = await offered(digest: String(repeating: "0", count: 64))
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .failed(.checksum))
        #expect(verifier.checked.withLock { $0.isEmpty })
        #expect(files(downloads).isEmpty)
        #expect(files(work).isEmpty)
    }

    @Test func aWrongSizeIsAWrongFile() async {
        fetcher.bytes.withLock { $0 = Data(repeating: 7, count: 100) }
        let center = await offered(digest: nil)
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .failed(.checksum))
        #expect(files(downloads).isEmpty)
    }

    @Test func aFailedSignatureCheckDeletesTheFile() async {
        verifier.failure.withLock { $0 = .signature }
        let center = await offered()
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .failed(.verification))
        #expect(files(downloads).isEmpty)
        #expect(files(work).isEmpty)
    }

    @Test func withoutAVerifierNothingIsKept() async {
        source.set(Self.release("v1.1"))
        let center = UpdateCenter(current: AppVersion("1.0")!, source: source, fetcher: fetcher, verifier: nil, installer: nil,
                                  defaults: defaults, downloads: downloads, work: work, now: { [clock] in clock.now })
        await center.checkNow()
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .failed(.verification))
        #expect(files(downloads).isEmpty)
    }

    @Test func networkErrorsCanBeRetried() async {
        fetcher.failure.withLock { $0 = ModelFetchError.network }
        let center = await offered()
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .failed(.network))
        fetcher.failure.withLock { $0 = ModelFetchError.unavailable(status: 404) }
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .failed(.unavailable))
        fetcher.failure.withLock { $0 = nil }
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .ready)
    }

    @Test func cancelLeavesNothingBehind() async {
        fetcher.hang.withLock { $0 = true }
        let center = await offered()
        center.confirmDownload()
        var started = fetcher.started.stream.makeAsyncIterator()
        _ = await started.next()
        try? await Task.sleep(for: .milliseconds(20))
        center.cancelDownload()
        #expect(center.stage == .offer)
        for _ in 0..<100 where !files(work).isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(files(work).isEmpty)
        #expect(files(downloads).isEmpty)
        #expect(center.stage == .offer)
    }

    /// Cancel while the signature is checked (hdiutil does not stop), then Download again: the old check,
    /// when it returns, must not delete the file of the new download.
    @Test func aCancelledCheckLeavesTheNextDownloadAlone() async {
        verifier.held.withLock { $0 = 1 }
        let center = await offered()
        center.confirmDownload()
        for _ in 0..<400 where center.stage != .verifying { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(center.stage == .verifying)
        center.cancelDownload()
        fetcher.holdAfterWrite.withLock { $0 = true }
        center.confirmDownload()
        var started = fetcher.started.stream.makeAsyncIterator()
        _ = await started.next()
        _ = await started.next()
        try? await Task.sleep(for: .milliseconds(20))
        verifier.released.withLock { $0 = true }
        for _ in 0..<400 where verifier.finished.withLock({ $0 }) == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        try? await Task.sleep(for: .milliseconds(50))
        fetcher.holdAfterWrite.withLock { $0 = false }
        await finish(center)
        #expect(center.stage == .ready)
        #expect(files(work) == ["staged", "update.dmg", "update.json"])
        #expect(version(staged) == "1.1")
    }

    @Test func aCheckDuringTheDownloadDoesNotStopIt() async {
        let center = await offered()
        fetcher.hang.withLock { $0 = true }
        center.confirmDownload()
        source.set(Self.release("v1.2"))
        await center.checkNow()
        if case .downloading = center.stage {} else { Issue.record("\(center.stage)") }
        #expect(center.available?.version == AppVersion("1.1"))
        center.cancelDownload()
    }

    @Test func clearLeftoversEmptiesTheWorkFolder() throws {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try Data([1]).write(to: work.appending(path: "x.partial"))
        make().clearLeftovers()
        #expect(files(work).isEmpty)
    }

    /// The disk filled up while copying: not a bad file.
    @Test func aCopyThatCannotBeWrittenIsNotABadFile() async {
        verifier.failure.withLock { $0 = .copy }
        let center = await offered()
        center.confirmDownload()
        await finish(center)
        #expect(center.stage == .failed(.write))
    }

    @Test func theNameComesFromTheVersionNotFromGitHub() async throws {
        source.set(Self.release("v1.1").replacing(Data("Stelix-v1.1.dmg".utf8), with: Data("../../evil.dmg".utf8)))
        let center = make()
        await center.checkNow()
        center.confirmDownload()
        await finish(center)
        try FileManager.default.removeItem(at: app)
        center.requestInstall()
        #expect(center.stage == .manual(downloads.appending(path: "Stelix-1.1.dmg")))
        #expect(files(root) == ["Applications", "Downloads", "Work"])
    }
}
