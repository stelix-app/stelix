// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Synchronization
import Testing
@testable import StelixCore

/// Where an app can be replaced, and how it is opened again. The swap itself, with signed apps, is
/// in `DiskImageCheckTests`.
struct UpdateInstallerTests {
    let folder: URL
    let staged: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "UpdateInstallerTests-\(UUID().uuidString)")
        staged = folder.appending(path: "staged")
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
    }

    struct AcceptsAll: DiskImageVerifying {
        func stage(_ dmg: URL, version: AppVersion, to folder: URL) async throws {}
        func validate(_ bundle: URL, version: AppVersion) throws {}
    }

    private func installer(_ path: String, create: Bool = true) throws -> UpdateInstaller {
        let target = folder.appending(path: path)
        if create { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true) }
        return UpdateInstaller(target: target, verifier: AcceptsAll())
    }

    @Test func anAppInAWritableFolderPasses() throws {
        try installer("Apps/Stelix.app").preflight(staged)
    }

    /// macOS runs a quarantined app from a random read-only place: the one the user sees is elsewhere.
    @Test func aTranslocatedAppIsRefused() throws {
        let translocated = try installer("AppTranslocation/0A1B/d/Stelix.app")
        #expect(throws: InstallError.location) { try translocated.preflight(staged) }
    }

    @Test func whatIsNotAnAppIsRefused() throws {
        let bare = try installer("bin")
        #expect(throws: InstallError.location) { try bare.preflight(staged) }
        let missing = try installer("Apps/Gone.app", create: false)
        #expect(throws: InstallError.location) { try missing.preflight(staged) }
    }

    /// `/dev` is a volume of its own on every Mac.
    @Test func aCopyOnAnotherVolumeIsRefused() throws {
        let installer = try installer("Apps/Stelix.app")
        #expect(throws: InstallError.otherVolume) { try installer.preflight(URL(filePath: "/dev/staged")) }
    }

    @Test func aReadOnlyFolderIsRefused() throws {
        let installer = try installer("Apps/Stelix.app")
        let apps = folder.appending(path: "Apps")
        chmod(apps.path, 0o555)
        defer { chmod(apps.path, 0o755) }
        #expect(throws: InstallError.notWritable) { try installer.preflight(staged) }
        #expect(throws: InstallError.notWritable) { try installer.install(staged, version: AppVersion("1.1")!) }
    }

    /// Installed by another user of the Mac: the folder is open to administrators, the app is not.
    @Test func anAppThatCannotBeMovedIsRefused() throws {
        let installer = try installer("Apps/Stelix.app")
        chmod(installer.target.path, 0o555)
        defer { chmod(installer.target.path, 0o755) }
        #expect(throws: InstallError.notWritable) { try installer.preflight(staged) }
    }

    @Test func aFailedSwapLeavesBothInPlace() throws {
        let installer = try installer("Apps/Stelix.app")
        let missing = folder.appending(path: "missing")
        #expect(throws: InstallError.swap) { try installer.install(missing, version: AppVersion("1.1")!) }
        #expect(FileManager.default.fileExists(atPath: installer.target.path))
    }

    private func entry(_ url: URL) -> mode_t {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info.st_mode & S_IFMT : 0
    }

    /// The signature check follows a link, the swap moves the link itself: a genuine app elsewhere would
    /// vouch for a link that can change after.
    @Test func aLinkInPlaceOfTheCopyIsRefused() throws {
        let installer = try installer("Apps/Stelix.app")
        let elsewhere = folder.appending(path: "elsewhere")
        try FileManager.default.moveItem(at: staged, to: elsewhere)
        try FileManager.default.createSymbolicLink(at: staged, withDestinationURL: elsewhere)
        #expect(throws: InstallError.invalid) { try installer.install(staged, version: AppVersion("1.1")!) }
        #expect(entry(installer.target) == S_IFDIR)
    }

    @Test func anAppThatIsALinkIsRefused() throws {
        let real = try installer("Real/Stelix.app").target
        let link = folder.appending(path: "Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(throws: InstallError.location) {
            try UpdateInstaller(target: link, verifier: AcceptsAll()).preflight(staged)
        }
    }

    /// Accepts the copy where it was staged, not where it ended up: as if it had been changed in between.
    final class AcceptsOnce: DiskImageVerifying {
        let checks = Mutex(0)
        func stage(_ dmg: URL, version: AppVersion, to folder: URL) async throws {}
        func validate(_ bundle: URL, version: AppVersion) throws {
            let first = checks.withLock { $0 += 1; return $0 == 1 }
            if !first { throw DiskImageCheckError.signature }
        }
    }

    @Test func aCopyChangedDuringTheSwapIsPutBack() throws {
        let target = try installer("Apps/Stelix.app").target
        try Data("old".utf8).write(to: target.appending(path: "version"))
        try Data("new".utf8).write(to: staged.appending(path: "version"))
        let installer = UpdateInstaller(target: target, verifier: AcceptsOnce())
        #expect(throws: InstallError.invalid) { try installer.install(staged, version: AppVersion("1.1")!) }
        #expect(FileManager.default.contents(atPath: target.appending(path: "version").path) == Data("old".utf8))
        #expect(FileManager.default.contents(atPath: staged.appending(path: "version").path) == Data("new".utf8))
    }

    /// The path is an argument of the script, never part of its text: a quote in a folder's name must
    /// not become a command.
    @Test func relaunchPassesThePathAsAnArgument() {
        let app = URL(fileURLWithPath: "/tmp/a \"b\" 'c' $(touch x)/Stelix.app")
        let command = UpdateInstaller.relaunch(pid: 123, app: app)
        #expect(command.tool.path == "/bin/sh")
        #expect(command.arguments.first == "-c")
        #expect(command.arguments.suffix(2) == ["123", app.path])
        #expect(command.arguments.filter { $0.contains("touch") } == [app.path])
    }

    /// The script waits for the process to be gone before it opens the app: macOS would only bring
    /// the old one to the front.
    @Test func relaunchWaitsForTheExit() throws {
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["0.6"]
        try sleeper.run()
        // An app that is not there: `open` fails at once and opens nothing.
        let command = UpdateInstaller.relaunch(pid: sleeper.processIdentifier, app: folder.appending(path: "None.app"))
        let script = Process()
        script.executableURL = command.tool
        script.arguments = command.arguments
        script.standardError = FileHandle.nullDevice
        let start = ContinuousClock.now
        try script.run()
        script.waitUntilExit()
        #expect(ContinuousClock.now - start >= .milliseconds(500))
        #expect(!sleeper.isRunning)
    }
}
