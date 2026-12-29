// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Observation

/// Where the latest release comes from. Lives only in the app (`URLSessionReleaseSource`).
public protocol ReleaseSource: Sendable {
    /// The JSON of the latest release, or nil when the repository has none yet (404).
    func latest() async throws -> Data?
}

/// "Update available": at most one look a day at the repository's latest release (or now, with
/// Check Now), the update window while there's a newer version, and its download. The window opens
/// by itself once for each version found (`present`), and again when Later's two days are over;
/// Later, Skip This Version or its close button put it off. "Stelix 1.1 available" in Settings
/// opens it whatever was put off. The DMG arrives in a
/// work folder, must match GitHub's digest when there is one and pass `DiskImageVerifying` (same
/// certificate, same version), which leaves a checked copy of the app there (`UpdateRecord`). Install
/// and Restart quits Stelix, and `installAtQuit`, once nothing of the app runs any more, puts the copy in
/// its place (`UpdateInstaller`). With "Install automatically" the daily check downloads without a window
/// and the copy is installed at any quit; the window opens only if Stelix hasn't quit for three days, or
/// if something needs the user. When a swap can't be done the DMG moves to Downloads, where the user
/// opens it and drags the app to Applications.
///
/// No network here: the source and the fetcher come from the app.
@MainActor @Observable public final class UpdateCenter {
    public enum Failure: Equatable, Sendable {
        /// The connection dropped or there is none.
        case network
        /// GitHub no longer serves the file.
        case unavailable
        /// The bytes aren't the ones GitHub announced: deleted.
        case checksum
        /// The app inside isn't signed like this one, or isn't the announced version: deleted.
        case verification
        /// Can't write the file, or the copy of the app.
        case write
    }

    public enum Stage: Equatable, Sendable {
        /// Nothing under way: the notes, Skip This Version, Later and Download.
        case offer
        case downloading(fraction: Double)
        /// Digest and signature.
        case verifying
        /// The checked copy waits in the work folder.
        case ready
        /// Install and Restart was pressed: Stelix is quitting.
        case installing
        /// The app can't be replaced: the verified DMG, in Downloads.
        case manual(URL)
        case failed(Failure)
    }

    /// The outcome of Check Now, for the line in Settings. Automatic checks leave it alone.
    public enum Check: Equatable, Sendable {
        case idle, checking, upToDate, failed
    }

    /// What `installAtQuit` did. `relaunch`: the user asked for a restart, so Stelix opens again.
    public enum QuitInstall: Equatable, Sendable {
        case none, installed(relaunch: Bool), failed(relaunch: Bool)
    }

    /// How the window opens: by itself without taking the keyboard from the app in use, or after a
    /// click in Settings (or Check Now), in front and active.
    public enum Presentation: Equatable, Sendable {
        case automatic, requested
    }

    public static let interval: TimeInterval = 24 * 3600
    /// How long Later hides a version: two days from each press.
    public static let laterInterval: TimeInterval = 2 * 24 * 3600
    /// How long an update downloaded by itself waits for Stelix to quit before the window opens.
    static let pendingInterval: TimeInterval = 3 * 24 * 3600
    static let lastCheckKey = "updates.lastCheck"
    static let skippedKey = "updates.skippedVersion"
    static let laterVersionKey = "updates.laterVersion"
    static let laterUntilKey = "updates.laterUntil"
    /// The version whose swap failed: the next launch says so.
    static let failedInstallKey = "updates.failedInstall"
    static let needsClickKey = "updates.needsClick"

    public let current: AppVersion
    public private(set) var available: AvailableUpdate?
    public private(set) var stage: Stage = .offer
    public private(set) var check: Check = .idle
    /// Later (for two days), Skip This Version or the close button on the available version: the
    /// window does not open by itself and the menu bar icon has no dot.
    public private(set) var putOff = false
    /// With "Install automatically": the update has been ready for three days and Stelix never quit.
    public private(set) var isPending = false
    /// The app can't be replaced where it is (the disk image, a read-only folder).
    private var cannotReplace = false
    /// A version whose file was bad, or that couldn't be installed: not downloaded without a click again, or it
    /// would be every day. For it "Install automatically" works as "Notify me". Kept here too, not only in
    /// `defaults`, so that who shows the dot sees it change.
    private var needsClick: AppVersion? {
        didSet { defaults.set(needsClick?.description, forKey: Self.needsClickKey) }
    }

    /// Opens the update window. Set by the app.
    @ObservationIgnored public var present: ((Presentation) -> Void)?
    /// Quits Stelix, which then calls `installAtQuit`. Set by the app.
    @ObservationIgnored public var quitToInstall: (() -> Void)?

    /// The menu in Settings.
    public var policy: UpdatePolicy {
        didSet {
            defaults.set(policy.rawValue, forKey: UpdatePolicy.key)
            switch policy {
            // The window offering the restart after three days is still to come.
            case .install: announced = nil
            case .notify: break
            // "Don't check" must not be answered with a window about the version already found.
            case .off: announced = available?.version
            }
            // Nobody clicked it, and now nobody wants it.
            if policy != .install, isQuiet { cancelDownload() }
            refreshPending()
        }
    }

    /// The dot on the menu bar icon: a newer version the user hasn't put off, unless Stelix is taking care
    /// of it by itself.
    public var showsDot: Bool {
        guard let available, !putOff else { return false }
        return !installsByItself(available.version) || isPending
    }

    /// Whether `version` is downloaded and installed without a click and without a window.
    private func installsByItself(_ version: AppVersion) -> Bool {
        policy == .install && installer != nil && verifier != nil && !cannotReplace
            && needsClick != version
    }

    @ObservationIgnored private let source: any ReleaseSource
    @ObservationIgnored private let fetcher: any ModelFetcher
    /// For the downloads nobody clicked: it stays off a phone's hotspot and Low Data Mode.
    @ObservationIgnored private let quietFetcher: any ModelFetcher
    @ObservationIgnored private let verifier: (any DiskImageVerifying)?
    @ObservationIgnored private let installer: UpdateInstaller?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let downloads: URL
    @ObservationIgnored private let work: URL
    @ObservationIgnored private let allowLoopback: Bool
    /// The first part of the DMG's name in Downloads ("Stelix-1.1.dmg").
    @ObservationIgnored private let appName: String
    @ObservationIgnored private let now: () -> Date
    /// The request to GitHub under way: a second check waits for its answer instead of asking again.
    @ObservationIgnored private var inFlight: Task<Bool, Never>?
    /// Check Now was pressed during this request: Settings shows how it went.
    @ObservationIgnored private var reportOutcome = false
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Bumped by every download and every Cancel: what an older one reports is ignored.
    @ObservationIgnored private var generation = 0
    /// The download under way started by itself.
    @ObservationIgnored private var isQuiet = false
    /// The version the window last opened for by itself: the daily check finding it again leaves
    /// the window alone. Putting it off forgets it, so it opens again when Later is over.
    @ObservationIgnored private var announced: AppVersion?
    /// The copy waiting in the work folder: always of the version in `available`.
    @ObservationIgnored private var staged: UpdateRecord?

    public init(current: AppVersion, source: any ReleaseSource, fetcher: any ModelFetcher,
                quietFetcher: (any ModelFetcher)? = nil,
                verifier: (any DiskImageVerifying)?, installer: UpdateInstaller?, defaults: UserDefaults, downloads: URL, work: URL,
                appName: String = "Stelix", allowLoopback: Bool = false, now: @escaping () -> Date = Date.init) {
        self.appName = appName
        self.current = current
        self.source = source
        self.fetcher = fetcher
        self.quietFetcher = quietFetcher ?? fetcher
        self.verifier = verifier
        self.installer = installer
        self.defaults = defaults
        self.downloads = downloads
        self.work = work
        self.allowLoopback = allowLoopback
        self.now = now
        policy = UpdatePolicy.stored(in: defaults)
        needsClick = defaults.string(forKey: Self.needsClickKey).flatMap(AppVersion.init)
    }

    /// At launch: finds the update that was waiting, and removes the rest (a download cut short by a crash
    /// or a quit, the old app after an update).
    public func clearLeftovers() {
        guard task == nil else { return }
        // Said once, and only of the copy that failed.
        defer { defaults.removeObject(forKey: Self.failedInstallKey) }
        guard let record = UpdateRecord.read(in: work), let update = record.update, update.version > current,
              FileManager.default.fileExists(atPath: stagedCopy.path)
        else {
            try? FileManager.default.removeItem(at: work)
            return
        }
        let kept = [UpdateRecord.recordName, UpdateRecord.stagedName, UpdateRecord.dmgName]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? []
        for name in names where !kept.contains(name) {
            try? FileManager.default.removeItem(at: work.appending(path: name))
        }
        staged = record
        available = update
        putOff = isPutOff(update.version)
        if defaults.string(forKey: Self.failedInstallKey).flatMap(AppVersion.init) == update.version {
            // The user asked for it, or left it to Stelix: Later no longer counts.
            defaults.removeObject(forKey: Self.laterVersionKey)
            putOff = isPutOff(update.version)
            moveToDownloads()
        } else {
            stage = .ready
            if policy == .off { announced = update.version }
        }
        refreshPending()
    }

    private var stagedCopy: URL { work.appending(path: UpdateRecord.stagedName) }
    private var stagedDMG: URL { work.appending(path: UpdateRecord.dmgName) }

    private func refreshPending() {
        // Downloaded with the clock ahead: the wait starts now, or it would last until that date.
        if var record = staged, record.staged > now() {
            record.staged = now()
            staged = record
            try? record.write(in: work)
        }
        isPending = policy == .install && staged.map { now().timeIntervalSince($0.staged) >= Self.pendingInterval } ?? false
    }

    /// The record first: a copy without it doesn't count, whatever stops this halfway.
    private func discardStaged() {
        staged = nil
        refreshPending()
        for name in [UpdateRecord.recordName, UpdateRecord.stagedName, UpdateRecord.dmgName] {
            try? FileManager.default.removeItem(at: work.appending(path: name))
        }
    }

    // MARK: - Checking

    /// The automatic check: not with `.off`, and only if a day has passed since the last
    /// one that got an answer. A failure is silent and retried at the next call. Called every
    /// hour, it also brings back a version whose two days of Later are over. With `.install` a new version
    /// is downloaded here, once per check.
    public func checkIfDue() async {
        if let available { putOff = isPutOff(available.version) }
        refreshPending()
        defer { announce(manual: false) }
        guard policy != .off else { return }
        // A last check in the future (a clock that was ahead) is due: it would stop the checks until then.
        if let last = defaults.object(forKey: Self.lastCheckKey) as? Date,
           case let elapsed = now().timeIntervalSince(last), elapsed >= 0, elapsed < Self.interval {
            return
        }
        if await run(manual: false) { downloadByItself() }
    }

    /// Check Now in Settings: asks at once and says how it went, and opens the window on a newer
    /// version. A version put off stays so: Settings shows it on its line.
    public func checkNow() async {
        _ = await run(manual: true)
        announce(manual: true)
    }

    /// Opens the window on a newer version nobody put off and nothing is downloading: always after
    /// Check Now, otherwise once per version, and not for one Stelix is taking care of.
    private func announce(manual: Bool) {
        guard let available, !putOff, !busy else { return }
        if manual {
            present?(.requested)
        } else if !showsDot {
            return
        } else if announced != available.version {
            present?(.automatic)
        }
        announced = available.version
    }

    /// Settings opened again: the line goes back to Check Now.
    public func clearCheckOutcome() {
        if check != .checking { check = .idle }
    }

    /// Check Now during the automatic check shows Checking… at once and the outcome of that same answer.
    /// True if GitHub answered and nobody pressed Check Now meanwhile.
    private func run(manual: Bool) async -> Bool {
        if manual {
            reportOutcome = true
            check = .checking
        }
        if let inFlight {
            return await inFlight.value
        }
        let request = Task { await ask() }
        inFlight = request
        let answered = await request.value
        inFlight = nil
        return answered
    }

    private func ask() async -> Bool {
        defer { reportOutcome = false }
        do {
            let data = try await source.latest()
            let update = try data.flatMap { try GitHubRelease.parse($0, allowLoopback: allowLoopback) }
            defaults.set(now(), forKey: Self.lastCheckKey)
            apply(update)
            if reportOutcome {
                check = available == nil ? .upToDate : .idle
            }
            return !reportOutcome
        } catch {
            if reportOutcome { check = .failed }
            return false
        }
    }

    private func apply(_ update: AvailableUpdate?) {
        // A download already under way finishes with the version it started.
        if busy { return }
        guard let update, update.version > current else {
            // Also a release that was withdrawn: its copy must not be installed.
            discardStaged()
            available = nil
            stage = .offer
            return
        }
        if update.version != available?.version {
            discardStaged()
            stage = .offer
        }
        available = update
        putOff = isPutOff(update.version)
    }

    var busy: Bool {
        switch stage {
        case .downloading, .verifying, .installing: true
        default: false
        }
    }

    /// Skipped, or put off with Later less than two days ago. Both bind to that version only.
    func isPutOff(_ version: AppVersion) -> Bool {
        if isSkipped(version) { return true }
        guard defaults.string(forKey: Self.laterVersionKey).flatMap(AppVersion.init) == version,
              let until = defaults.object(forKey: Self.laterUntilKey) as? Date
        else { return false }
        return now() < until
    }

    private func isSkipped(_ version: AppVersion) -> Bool {
        defaults.string(forKey: Self.skippedKey).flatMap(AppVersion.init) == version
    }

    // MARK: - Window

    /// Later: put off for two days from now, each time. A newer version opens the window at once.
    public func later() {
        guard let available, !busy else { return }
        defaults.set(available.version.description, forKey: Self.laterVersionKey)
        defaults.set(now().addingTimeInterval(Self.laterInterval), forKey: Self.laterUntilKey)
        markPutOff()
    }

    /// Skip This Version: put off until a newer version.
    public func skip() {
        guard let available, !busy else { return }
        defaults.set(available.version.description, forKey: Self.skippedKey)
        discardStaged()
        markPutOff()
    }

    private func markPutOff() {
        putOff = true
        announced = nil
        stage = staged == nil ? .offer : .ready
    }

    /// "Stelix 1.1 available" in Settings: the window, in front, even for a version put off.
    public func openWindow() {
        guard available != nil else { return }
        present?(.requested)
    }

    /// The window is on screen: the notes it has are not shown again after the update (`WhatsNew`).
    public func notesShown() {
        guard let available, available.notes != nil else { return }
        defaults.set(available.version.description, forKey: WhatsNew.seenKey)
    }

    /// The window's close button: Later, and a failure is forgotten. A download under way, or a DMG
    /// in Downloads, stays as it is: Settings brings the window back.
    public func windowClosed() {
        switch stage {
        case .offer, .ready, .failed: later()
        case .downloading, .verifying, .installing, .manual: break
        }
    }

    // MARK: - Download

    /// Download in the details, or Try Again after a failure.
    public func confirmDownload() {
        guard let update = available, !busy else { return }
        // Skipped before: the click says otherwise.
        if isSkipped(update.version) {
            defaults.removeObject(forKey: Self.skippedKey)
            putOff = isPutOff(update.version)
        }
        start(update, with: fetcher, quietly: false)
    }

    /// With `.install`, after the daily check: the same download without a window. Later doesn't stop it, Skip
    /// This Version does.
    private func downloadByItself() {
        cannotReplace = false
        guard let update = available, stage == .offer, !isSkipped(update.version),
              installsByItself(update.version) else { return }
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try installer?.preflight(stagedCopy)
        } catch {
            cannotReplace = true
            return
        }
        start(update, with: quietFetcher, quietly: true)
    }

    private func start(_ update: AvailableUpdate, with fetcher: any ModelFetcher, quietly: Bool) {
        generation += 1
        let generation = generation
        isQuiet = quietly
        stage = .downloading(fraction: 0)
        task = Task { [weak self] in
            await self?.download(update, with: fetcher, quietly: quietly, generation: generation)
        }
    }

    public func cancelDownload() {
        guard busy, stage != .installing else { return }
        generation += 1
        task?.cancel()
        task = nil
        stage = .offer
    }

    private func download(_ update: AvailableUpdate, with fetcher: any ModelFetcher, quietly: Bool,
                          generation: Int) async {
        let fm = FileManager.default
        // One file per download: a cancelled one whose check still runs (hdiutil does not stop) deletes
        // its own file when it returns, not the one the next download is writing.
        let partial = work.appending(path: "update-\(generation).dmg.partial")
        let copy = work.appending(path: "staged-\(generation)")
        defer {
            try? fm.removeItem(at: partial)
            try? fm.removeItem(at: copy)
        }
        let outcome: Stage
        do {
            do {
                try fm.createDirectory(at: work, withIntermediateDirectories: true)
            } catch {
                throw Failure.write
            }
            let size = update.dmg.size
            try await fetcher.fetch(update.dmg.url, expectedSize: size, to: partial) { [weak self] bytes in
                Task { @MainActor in
                    guard let self, self.generation == generation, case .downloading = self.stage else { return }
                    self.stage = .downloading(fraction: min(Double(bytes) / Double(max(size, 1)), 1))
                }
            }
            try Task.checkCancellation()
            guard self.generation == generation else { return }
            stage = .verifying
            try await Self.checkBytes(partial, size: size, sha256: update.dmg.sha256)
            guard let verifier else { throw Failure.verification }
            do {
                try await verifier.stage(partial, version: update.version, to: copy)
            } catch DiskImageCheckError.copy {
                throw Failure.write
            } catch {
                throw Failure.verification
            }
            try Task.checkCancellation()
            guard self.generation == generation else { return }
            do {
                try keep(update, copy: copy, dmg: partial)
            } catch {
                discardStaged()
                throw Failure.write
            }
            outcome = .ready
        } catch is CancellationError {
            return
        } catch let failure as Failure {
            outcome = .failed(failure)
        } catch ModelFetchError.unavailable {
            outcome = .failed(.unavailable)
        } catch ModelFetchError.tooLarge {
            outcome = .failed(.checksum)
        } catch ModelStoreError.write {
            outcome = .failed(.write)
        } catch {
            outcome = .failed(.network)
        }
        guard self.generation == generation else { return }
        task = nil
        switch outcome {
        case .failed(.checksum), .failed(.verification):
            needsClick = update.version
            stage = outcome
            if quietly { announce(manual: false) }
        case .failed(.write) where quietly:
            // No space, most likely: without a word it would be the whole download again every day.
            needsClick = update.version
            stage = outcome
            announce(manual: false)
        case .failed where quietly:
            // No connection: silent, and the next day's check tries again.
            stage = .offer
        default:
            stage = outcome
        }
    }

    /// The checked copy and its DMG take their final names, then the record makes them count.
    private func keep(_ update: AvailableUpdate, copy: URL, dmg: URL) throws {
        discardStaged()
        let record = UpdateRecord(update, staged: now())
        try FileManager.default.moveItem(at: copy, to: stagedCopy)
        try FileManager.default.moveItem(at: dmg, to: stagedDMG)
        try record.write(in: work)
        staged = record
        refreshPending()
    }

    // MARK: - Install

    /// Install and Restart: Stelix quits, and `installAtQuit` does the rest. If it is clear already that the
    /// app can't be replaced, the DMG goes to Downloads and Stelix stays open.
    public func requestInstall() {
        guard stage == .ready, staged != nil else { return }
        do {
            guard let installer else { throw InstallError.location }
            try installer.preflight(stagedCopy)
        } catch {
            moveToDownloads()
            return
        }
        stage = .installing
        quitToInstall?()
    }

    /// Called once as Stelix quits, when the engine and the sidecar are gone: swaps the app with the staged
    /// copy if Install and Restart was pressed, or with "Install automatically". After `.installed` nothing
    /// must be read from the bundle.
    public func installAtQuit() -> QuitInstall {
        let clicked = stage == .installing
        guard let staged, let version = AppVersion(staged.version), version > current, let installer,
              clicked || policy == .install && stage == .ready && !isSkipped(version)
        else { return .none }
        do {
            try installer.install(stagedCopy, version: version)
            return .installed(relaunch: clicked)
        } catch InstallError.notNewer {
            // The app was replaced by hand meanwhile: nothing failed, and the copy is of no use.
            discardStaged()
            return .failed(relaunch: clicked)
        } catch InstallError.invalid {
            // The DMG was beside it: no more to be trusted. The next launch asks GitHub again.
            discardStaged()
            defaults.removeObject(forKey: Self.lastCheckKey)
        } catch {
            defaults.set(staged.version, forKey: Self.failedInstallKey)
        }
        needsClick = version
        return .failed(relaunch: clicked)
    }

    /// The way without a swap: the verified DMG in Downloads, to be dragged by hand.
    private func moveToDownloads() {
        guard let staged else { return }
        needsClick = AppVersion(staged.version)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
            let destination = Self.freeName("\(appName)-\(staged.version).dmg", in: downloads)
            try fm.moveItem(at: stagedDMG, to: destination)
            stage = .manual(destination)
        } catch {
            stage = .failed(.write)
        }
        discardStaged()
    }

    /// The size GitHub announced and, when it gives one, the SHA-256. Hashed off the main actor.
    private static func checkBytes(_ file: URL, size: Int64, sha256: String?) async throws {
        let ok = await Task.detached(priority: .utility) { () -> Bool in
            let actual = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            guard actual == size else { return false }
            guard let sha256 else { return true }
            return (try? FileDigest.sha256(of: file)) == sha256
        }.value
        guard ok else { throw Failure.checksum }
    }

    /// `name` in `folder`, or "Stelix-1.1 2.dmg", "Stelix-1.1 3.dmg"… as Finder does: a file already
    /// in Downloads is never replaced. The name comes from the verified version, not from GitHub.
    static func freeName(_ name: String, in folder: URL) -> URL {
        let fm = FileManager.default
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appending(path: name)
        var number = 2
        while fm.fileExists(atPath: candidate.path) || (try? fm.destinationOfSymbolicLink(atPath: candidate.path)) != nil {
            candidate = folder.appending(path: "\(stem) \(number).\(ext)")
            number += 1
        }
        return candidate
    }
}

extension UpdateCenter.Failure: Error {}
