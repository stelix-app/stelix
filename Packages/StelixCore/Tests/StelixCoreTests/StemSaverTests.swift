// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

struct StemSaverTests {
    private static func date() -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 15, minute: 30))!
    }

    /// A test folder with the 6 stems (and a recording), plus the root where to save.
    private static func fixture() throws -> (base: URL, result: StemsResult, recording: URL, root: URL) {
        let base = FileManager.default.temporaryDirectory.appending(path: "StemSaverTests-\(UUID().uuidString)")
        let source = base.appending(path: "scratch")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        var files: [Stem: String] = [:]
        for stem in Stem.studio {
            let url = source.appending(path: stem.fileName)
            try Data(stem.rawValue.utf8).write(to: url)
            files[stem] = url.path
        }
        let recording = source.appending(path: "recording.wav")
        try Data("rec".utf8).write(to: recording)
        let result = StemsResult(folder: source.path, files: files, duration: 10, waveforms: [:])
        return (base, result, recording, base.appending(path: "Stelix"))
    }

    private static let english: @Sendable (Stem) -> String = { "\($0.rawValue).wav" }

    @Test func savesSixStemsInANewFolder() throws {
        let f = try Self.fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let folder = try StemSaver.save(f.result, recording: nil, sourceName: "a.mp3", root: f.root, date: Self.date(),
                                        names: Self.english, recordingName: "recording.wav")
        #expect(folder.lastPathComponent == "a")
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        #expect(names == ["vocals.wav", "drums.wav", "bass.wav", "other.wav", "piano.wav", "guitar.wav"])
        #expect(try Data(contentsOf: folder.appending(path: Stem.vocals.fileName)) == Data(Stem.vocals.rawValue.utf8))
        // The temporary stems remain: the player still has them open.
        #expect(FileManager.default.fileExists(atPath: f.result.files[.vocals]!))
    }

    @Test func savesTheRecordingToo() throws {
        let f = try Self.fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let folder = try StemSaver.save(f.result, recording: f.recording, sourceName: nil, root: f.root, date: Self.date(),
                                        names: Self.english, recordingName: "recording.wav")
        #expect(folder.lastPathComponent == "2026-11-08 15.30")
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "recording.wav").path))
    }

    /// The names are chosen by the app, in the language of whoever uses Stelix: inside, the stems are named in English.
    @Test func saverUsesGivenNames() throws {
        let f = try Self.fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let italian: [Stem: String] = [.vocals: "voce.wav", .drums: "batteria.wav", .bass: "basso.wav",
                                       .other: "altro.wav", .piano: "piano.wav", .guitar: "chitarra.wav"]
        let folder = try StemSaver.save(f.result, recording: f.recording, sourceName: nil, root: f.root, date: Self.date(),
                                        names: { italian[$0]! }, recordingName: "registrazione.wav")
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        #expect(names == Set(italian.values).union(["registrazione.wav"]))
        #expect(try Data(contentsOf: folder.appending(path: "chitarra.wav")) == Data("guitar".utf8))
    }

    // MARK: - Provenance (the AI mark in the saved files)

    /// As `fixture`, with real WAV stems.
    private static func wavFixture() throws -> (base: URL, result: StemsResult, recording: URL, root: URL) {
        let f = try fixture()
        for stem in Stem.studio { try WavFixture.writeStem(URL(fileURLWithPath: f.result.files[stem]!)) }
        try WavFixture.writeStem(f.recording)
        return f
    }

    private static let provenance = StemProvenance(software: "Stelix 1.0", comment: "Stem separated by an AI model (htdemucs_6s)")

    @Test func savedStemsSayTheyWereSeparatedByAModel() throws {
        let f = try Self.wavFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let folder = try StemSaver.save(f.result, recording: f.recording, sourceName: nil, root: f.root, date: Self.date(),
                                        names: Self.english, recordingName: "recording.wav", provenance: Self.provenance)
        for stem in Stem.studio {
            let info = WavFixture.coreAudioInfo(folder.appending(path: "\(stem.rawValue).wav"))
            #expect(info["encoding application"] == "Stelix 1.0", "\(stem.rawValue)")
            #expect(info["comments"] == "Stem separated by an AI model (htdemucs_6s)", "\(stem.rawValue)")
        }
    }

    /// The recording is the audio as it was captured: no model touched it, so it carries no mark.
    @Test func savedRecordingIsNotMarked() throws {
        let f = try Self.wavFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let folder = try StemSaver.save(f.result, recording: f.recording, sourceName: nil, root: f.root, date: Self.date(),
                                        names: Self.english, recordingName: "recording.wav", provenance: Self.provenance)
        #expect(try Data(contentsOf: folder.appending(path: "recording.wav")) == Data(contentsOf: f.recording))
    }

    /// Only the copies are marked: the player has the temporary stems open.
    @Test func temporaryStemsAreNotChanged() throws {
        let f = try Self.wavFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let before = try Stem.studio.map { try Data(contentsOf: URL(fileURLWithPath: f.result.files[$0]!)) }
        _ = try StemSaver.save(f.result, recording: nil, sourceName: nil, root: f.root, date: Self.date(),
                               names: Self.english, recordingName: "recording.wav", provenance: Self.provenance)
        let after = try Stem.studio.map { try Data(contentsOf: URL(fileURLWithPath: f.result.files[$0]!)) }
        #expect(after == before)
    }

    /// A stem that cannot carry the mark is not saved without it: the save fails and leaves nothing.
    @Test func stemThatCannotBeMarkedFailsTheSave() throws {
        let f = try Self.fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        #expect(throws: (any Error).self) {
            try StemSaver.save(f.result, recording: nil, sourceName: nil, root: f.root, date: Self.date(),
                               names: Self.english, recordingName: "recording.wav", provenance: Self.provenance)
        }
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: f.root.path)) ?? []).isEmpty)
    }

    @Test func failureLeavesNoFolder() throws {
        let f = try Self.fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        try FileManager.default.removeItem(atPath: f.result.files[.drums]!)
        #expect(throws: (any Error).self) {
            try StemSaver.save(f.result, recording: nil, sourceName: "a.mp3", root: f.root, date: Self.date(),
                                        names: Self.english, recordingName: "recording.wav")
        }
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: f.root.path)) ?? []).isEmpty)
    }

    // MARK: - One folder for the stems

    /// Another save of the same stems, at other values, adds its files to the folder of the first.
    @Test func savingAgainAddsToTheSameFolder() throws {
        let f = try Self.fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let first = try StemSaver.save(f.result, recording: f.recording, sourceName: "a.mp3", root: f.root,
                                       date: Self.date(), names: Self.english, recordingName: "recording.wav")
        let second = try StemSaver.save(f.result, recording: f.recording, sourceName: "a.mp3", root: f.root,
                                        date: Self.date(), names: { "\($0.rawValue)(80%).wav" },
                                        recordingName: "recording.wav", into: first)
        #expect(second == first)
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: first.path))
        let expected = Set(Stem.studio.flatMap { ["\($0.rawValue).wav", "\($0.rawValue)(80%).wav"] })
        #expect(names == expected.union(["recording.wav"]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.root.path) == ["a"])
    }

    /// A file already there with the same name is the same save: it is left as it is.
    @Test func filesAlreadyThereAreKept() throws {
        let f = try Self.fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let folder = f.root.appending(path: "a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: folder.appending(path: "vocals.wav"))
        _ = try StemSaver.save(f.result, recording: nil, sourceName: "a.mp3", root: f.root, date: Self.date(),
                               names: Self.english, recordingName: "recording.wav", into: folder)
        #expect(try Data(contentsOf: folder.appending(path: "vocals.wav")) == Data("mine".utf8))
        #expect(try Data(contentsOf: folder.appending(path: "bass.wav")) == Data("bass".utf8))
    }

    /// A failure in a folder saved before takes away only what this save wrote.
    @Test func failureInAnExistingFolderRemovesOnlyItsOwnFiles() throws {
        let f = try Self.fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let folder = f.root.appending(path: "a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: folder.appending(path: "keep.wav"))
        try FileManager.default.removeItem(atPath: f.result.files[.drums]!)
        #expect(throws: (any Error).self) {
            try StemSaver.save(f.result, recording: nil, sourceName: "a.mp3", root: f.root, date: Self.date(),
                               names: Self.english, recordingName: "recording.wav", into: folder)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["keep.wav"])
    }

    /// The folder of the first save was removed by hand: it is made again, with the same name.
    @Test func aRemovedFolderIsMadeAgain() throws {
        let f = try Self.fixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let folder = f.root.appending(path: "a")
        let saved = try StemSaver.save(f.result, recording: nil, sourceName: "a.mp3", root: f.root, date: Self.date(),
                                       names: Self.english, recordingName: "recording.wav", into: folder)
        #expect(saved.lastPathComponent == "a")
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "vocals.wav").path))
    }

    /// A full disk is told apart from other errors: copyItem throws `fileWriteOutOfSpace` with `ENOSPC`
    /// underneath (seen on a full 10 MB APFS image), a raw write throws `ENOSPC`.
    @Test func outOfSpaceIsRecognized() {
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        #expect(StemSaver.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError,
                                               userInfo: [NSUnderlyingErrorKey: posix])))
        #expect(StemSaver.isOutOfSpace(posix))
        #expect(StemSaver.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                                               userInfo: [NSUnderlyingErrorKey: posix])))
        #expect(!StemSaver.isOutOfSpace(CocoaError(.fileNoSuchFile)))
        #expect(!StemSaver.isOutOfSpace(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))))
    }

    // MARK: The click's sound

    /// The fixture with a click of 2 s, a beat every half second.
    private static func clickFixture() throws -> (base: URL, result: StemsResult, root: URL) {
        let f = try fixture()
        let url = URL(fileURLWithPath: f.result.folder).appending(path: Stem.click.fileName)
        try StemFiles.writeWAV([Float](repeating: 0, count: 2 * 88_200), frames: 88_200, sampleRate: 44_100, to: url)
        var files = f.result.files
        files[.click] = url.path
        let result = StemsResult(folder: f.result.folder, files: files, duration: 2, waveforms: [:],
                                 beats: [0, 0.5, 1, 1.5], bars: [0])
        return (f.base, result, f.root)
    }

    private static func wood(_ frequency: Double = 700) -> ClickSound {
        ClickSound(beat: ClickSample(samples: ClickSampleTests.hit(seconds: 0.2, frequency: frequency, decay: 0.05, amplitude: 1)),
                   accent: nil)
    }

    private static func left(_ url: URL) throws -> [Float] {
        let audio = try AudioFileLoader.load(url)
        return Array(audio.planarStereo[..<audio.frames])
    }

    @Test(arguments: [100, 50])
    func theSavedClickHasTheUsersSound(percent: Int) throws {
        let f = try Self.clickFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        // The other stems are not audio: at another speed they would fail, and only the click is looked at.
        var only = f.result
        if percent != 100 { only = StemsResult(folder: f.result.folder, files: try Self.audible(f.result), duration: 2, waveforms: [:],
                                               beats: f.result.beats, bars: f.result.bars) }
        let folder = try StemSaver.save(only, recording: nil, sourceName: "a.mp3", root: f.root, date: Self.date(),
                                        names: Self.english, recordingName: "recording.wav",
                                        speed: Speed(percent: percent), clickSound: Self.wood())
        let saved = try Self.left(folder.appending(path: "click.wav"))
        let sounds = Self.wood().sounds(sampleRate: 44_100)
        let step = Int(22_050 / Speed(percent: percent).factor)
        #expect(saved.count == 4 * step)
        #expect(Array(saved[..<sounds.accent.count]) == sounds.accent)
        #expect(Array(saved[step..<(step + sounds.tone.count)]) == sounds.tone)
    }

    /// The stems of `result` as short audio files.
    private static func audible(_ result: StemsResult) throws -> [Stem: String] {
        for (stem, path) in result.files where stem != .click {
            try StemFiles.writeWAV([Float](repeating: 0, count: 2 * 88_200), frames: 88_200, sampleRate: 44_100,
                                   to: URL(fileURLWithPath: path))
        }
        return result.files
    }

    private static func save(_ f: (base: URL, result: StemsResult, root: URL), _ sound: ClickSound, into folder: URL?) throws -> URL {
        try StemSaver.save(f.result, recording: nil, sourceName: "a.mp3", root: f.root, date: date(),
                           names: { $0 == .click ? "click(wood).wav" : "\($0.rawValue).wav" }, recordingName: "recording.wav",
                           clickSound: sound, into: folder)
    }

    /// Two sounds of the user's can have the same name: the second save is another file, and the first one stays.
    @Test func anotherSoundOfTheSameNameIsAnotherFile() throws {
        let f = try Self.clickFixture()
        defer { try? FileManager.default.removeItem(at: f.base) }
        let folder = try Self.save(f, Self.wood(), into: nil)
        let first = try Data(contentsOf: folder.appending(path: "click(wood).wav"))
        _ = try Self.save(f, Self.wood(1200), into: folder)
        #expect(try Data(contentsOf: folder.appending(path: "click(wood).wav")) == first)
        let second = try Data(contentsOf: folder.appending(path: "click(wood) 2.wav"))
        #expect(second != first)
        // Either one saved again adds nothing.
        _ = try Self.save(f, Self.wood(), into: folder)
        _ = try Self.save(f, Self.wood(1200), into: folder)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains("click") }
        #expect(Set(names) == ["click(wood).wav", "click(wood) 2.wav"])
    }
}
