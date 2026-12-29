// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Darwin
import Foundation

public enum InstallError: Error, Equatable, Sendable {
    /// The running app is not an app in a normal place: it runs from the disk image, or macOS moved it
    /// to a random read-only folder (translocation).
    case location
    /// This user can't change the app or the folder it is in.
    case notWritable
    /// The staged copy is on another volume: there is no atomic swap across volumes.
    case otherVolume
    /// The staged copy is no longer the app that was checked.
    case invalid
    /// The app in place is already that version, or a later one: it was replaced while this one ran.
    case notNewer
    case swap
}

/// Puts a staged update in the place of the app, `target`, while the app quits.
///
/// The two folders trade places in one step (`renamex_np` with `RENAME_SWAP`): at every moment there is
/// a whole app at `target`, whatever fails. macOS lets an app replace itself like this, without asking
/// for the App Management permission, even with a self-signed certificate. After the swap nothing must be
/// read from the bundle: what is there is the new version.
public struct UpdateInstaller: Sendable {
    public let target: URL
    private let verifier: any DiskImageVerifying

    public init(target: URL, verifier: any DiskImageVerifying) {
        self.target = target
        self.verifier = verifier
    }

    /// Whether the app can be replaced from `staged`, which may not exist yet. Changes nothing.
    public func preflight(_ staged: URL) throws {
        let folder = target.deletingLastPathComponent()
        var volume = statfs()
        guard target.pathExtension == "app", !target.path.contains("/AppTranslocation/"), Self.isFolder(target),
              statfs(target.path, &volume) == 0, volume.f_flags & UInt32(MNT_RDONLY) == 0
        else { throw InstallError.location }
        // The app too: moving a folder changes its "..", so it takes the right to write in it.
        guard access(folder.path, W_OK) == 0, access(target.path, W_OK) == 0 else { throw InstallError.notWritable }
        guard let here = Self.device(target),
              let there = Self.device(staged) ?? Self.device(staged.deletingLastPathComponent()), here == there
        else { throw InstallError.otherVolume }
    }

    /// Checks the staged copy again and swaps it with the app: afterwards `target` is the new one and
    /// `staged` holds the old one. The new one is checked once more in its place, where other apps can't
    /// change it: the work folder is open to anything this user runs. If it isn't right the old app goes back.
    public func install(_ staged: URL, version: AppVersion) throws {
        try preflight(staged)
        guard Self.device(staged) != nil else { throw InstallError.swap }
        if let there = Self.version(of: target), there >= version { throw InstallError.notNewer }
        // Not a link: the signature check would follow it, the swap would move the link itself.
        guard Self.isFolder(staged), (try? verifier.validate(staged, version: version)) != nil else {
            throw InstallError.invalid
        }
        guard swap(staged) else { throw InstallError.swap }
        guard Self.isFolder(target), (try? verifier.validate(target, version: version)) != nil else {
            throw swap(staged) ? InstallError.invalid : InstallError.swap
        }
    }

    private func swap(_ staged: URL) -> Bool {
        renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) == 0
    }

    /// A real folder, not a link to one.
    private static func isFolder(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    /// Read from the file: `Bundle` would answer with what the running app had at launch.
    private static func version(of app: URL) -> AppVersion? {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return (info["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)
    }

    private static func device(_ url: URL) -> dev_t? {
        var info = stat()
        return stat(url.path, &info) == 0 ? info.st_dev : nil
    }

    /// The command that opens `app` once the process `pid` is gone (at most 30 s later), for an app that is
    /// quitting. The path is an argument of the script, never part of its text.
    public static func relaunch(pid: pid_t, app: URL) -> (tool: URL, arguments: [String]) {
        let script = """
            n=0; while /bin/kill -0 "$1" 2>/dev/null && [ $n -lt 300 ]; do /bin/sleep 0.1; n=$((n+1)); done; \
            /usr/bin/open "$2"
            """
        return (URL(fileURLWithPath: "/bin/sh"), ["-c", script, "sh", String(pid), app.path])
    }
}
