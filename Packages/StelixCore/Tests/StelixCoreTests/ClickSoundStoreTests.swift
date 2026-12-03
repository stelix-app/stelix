// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

/// The user's sounds as the app keeps them: a prepared copy each, and their names.
struct ClickSoundStoreTests {
    private static func make() -> (store: ClickSoundStore, base: URL) {
        let base = FileManager.default.temporaryDirectory.appending(path: "ClickSoundStoreTests-\(UUID().uuidString)")
        return (ClickSoundStore(folder: base.appending(path: "Click")), base)
    }

    private static func source(_ base: URL, _ name: String = "wood.wav", mono: [Float]? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let url = base.appending(path: name)
        let mono = mono ?? ClickSampleTests.hit()
        try StemFiles.writeWAV(mono + mono, frames: mono.count, sampleRate: ClickSample.sampleRate, to: url)
        return url
    }

    @Test func aLoadedSoundIsKeptWithoutItsFile() throws {
        let (store, base) = Self.make()
        defer { try? FileManager.default.removeItem(at: base) }
        let source = try Self.source(base)
        var choice = ClickSoundChoice()
        choice.beat = try store.load(source)
        try FileManager.default.removeItem(at: source)
        #expect(choice.beat?.name == "wood.wav")
        #expect(choice.beat?.cut == false)
        let sound = ClickSound(settings: store.settings(choice, notes: ClickNotes()))
        #expect(sound.beat != nil && sound.accent == nil)
    }

    @Test func aLongSoundSaysItIsCut() throws {
        let (store, base) = Self.make()
        defer { try? FileManager.default.removeItem(at: base) }
        let long = ClickSampleTests.hit(seconds: 1.5, frequency: 400, decay: 2)
        #expect(try store.load(Self.source(base, mono: long)).cut)
    }

    /// A sound replaced is another file: whoever still reads the old one is not disturbed, and another sound is told apart.
    @Test func everyLoadIsAnotherFile() throws {
        let (store, base) = Self.make()
        defer { try? FileManager.default.removeItem(at: base) }
        let source = try Self.source(base)
        let first = try store.load(source), second = try store.load(source)
        #expect(first.file != second.file)
    }

    @Test func aRefusedFileLeavesNothing() throws {
        let (store, base) = Self.make()
        defer { try? FileManager.default.removeItem(at: base) }
        let silent = try Self.source(base, mono: ClickSampleTests.silence(1))
        #expect(throws: ClickSample.Problem.silent) { try store.load(silent) }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: store.folder.path)) ?? []
        #expect(left.isEmpty)
    }

    @Test func aFolderThatCannotBeWrittenIsAProblem() throws {
        let (store, base) = Self.make()
        defer { try? FileManager.default.removeItem(at: base) }
        let source = try Self.source(base)
        try Data().write(to: store.folder)
        #expect(throws: ClickSample.Problem.notSaved) { try store.load(source) }
    }

    /// At launch: a copy removed by hand is no longer chosen, copies no longer chosen go.
    @Test func onlyWhatIsChosenAndThereStays() throws {
        let (store, base) = Self.make()
        defer { try? FileManager.default.removeItem(at: base) }
        let source = try Self.source(base)
        let old = try store.load(source), beat = try store.load(source)
        let kept = store.tidied(ClickSoundChoice(beat: beat, accent: .init(file: "gone.wav", name: "bell.wav", cut: false)))
        #expect(kept == ClickSoundChoice(beat: beat, accent: nil))
        let left = try FileManager.default.contentsOfDirectory(atPath: store.folder.path)
        #expect(left == [beat.file])
        #expect(!left.contains(old.file))
    }

    /// A stored choice is only names inside the folder.
    @Test func aPathOutsideTheFolderIsNotTaken() throws {
        let (store, base) = Self.make()
        defer { try? FileManager.default.removeItem(at: base) }
        _ = try Self.source(base)
        let choice = ClickSoundChoice(beat: .init(file: "../wood.wav", name: "wood.wav", cut: false), accent: nil)
        #expect(store.tidied(choice) == ClickSoundChoice())
    }

    @Test func theChoiceSurvivesItsEncoding() throws {
        let choice = ClickSoundChoice(beat: .init(file: "a.wav", name: "wood.wav", cut: true), accent: nil)
        #expect(try JSONDecoder().decode(ClickSoundChoice.self, from: JSONEncoder().encode(choice)) == choice)
    }

    /// The notes are the mode's, not the app's: they go with the files to the engine.
    @Test func theNotesGoWithTheSettings() throws {
        let (store, base) = Self.make()
        defer { try? FileManager.default.removeItem(at: base) }
        let choice = ClickSoundChoice(beat: try store.load(Self.source(base)))
        let notes = ClickNotes(beat: ClickPitch(midi: 60), accent: ClickPitch(midi: 72))
        let settings = store.settings(choice, notes: notes)
        #expect(settings.notes == notes && settings.beat != nil && settings.accent == nil)
        let sound = ClickSound(settings: settings)
        #expect(sound.beat != nil && sound.notes == notes)
        #expect(store.settings(ClickSoundChoice(), notes: ClickNotes()) == ClickSoundSettings())
    }

    /// A note out of the range, from the other process, is brought back into it.
    @Test func aReadNoteIsAlwaysInTheRange() throws {
        let decoded = try JSONDecoder().decode(ClickPitch.self, from: JSONEncoder().encode(500))
        #expect(decoded.midi == ClickPitch.range.upperBound)
    }

    /// The semitones are the beat's file's: another file, or none, has the usual ones.
    @Test func theSemitonesGoWithTheBeatsFile() {
        let wood = ClickSoundChoice.Item(file: "a.wav", name: "wood.wav", cut: false)
        let bell = ClickSoundChoice.Item(file: "b.wav", name: "bell.wav", cut: false)
        var choice = ClickSoundChoice(beat: wood)
        choice.accentSemitones = 3
        choice.accent = bell
        #expect(choice.accentSemitones == 3)
        choice.accent = nil
        #expect(choice.accentSemitones == 3)
        var other = choice
        other.beat = bell
        #expect(other.accentSemitones == ClickSound.usualSemitones)
        choice.beat = nil
        #expect(choice.accentSemitones == ClickSound.usualSemitones)
    }

    @Test func theSemitonesAreKept() throws {
        var choice = ClickSoundChoice(beat: .init(file: "a.wav", name: "wood.wav", cut: false))
        choice.accentSemitones = -4
        #expect(try JSONDecoder().decode(ClickSoundChoice.self, from: JSONEncoder().encode(choice)) == choice)
        let (store, _) = Self.make()
        #expect(store.settings(choice, notes: ClickNotes()).accentSemitones == -4)
    }

    /// A stored choice without them has the usual ones; one touched by hand is brought back into the range.
    @Test func storedSemitonesAreAlwaysGood() throws {
        func decoded(_ json: String) throws -> Int {
            try JSONDecoder().decode(ClickSoundChoice.self, from: Data(json.utf8)).accentSemitones
        }
        #expect(try decoded(#"{"beat":{"file":"a.wav","name":"wood.wav","cut":false}}"#) == 7)
        #expect(try decoded(#"{"beat":{"file":"a.wav","name":"wood.wav","cut":false},"accentSemitones":99}"#) == 12)
    }
}
