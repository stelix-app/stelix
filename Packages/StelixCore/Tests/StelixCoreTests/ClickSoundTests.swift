// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

/// The beat's and the accent's sound, from none, one or two files.
struct ClickSoundTests {
    static let rate = 44_100.0

    /// A steady sine as a sample: its frequency and length can be measured.
    static func sine(_ frequency: Double, seconds: Double = 0.2) -> ClickSample {
        ClickSample(samples: (0..<Int(seconds * rate)).map { Float(sin(2 * .pi * frequency * Double($0) / rate)) })
    }

    static func frequency(_ samples: [Float], rate: Double) -> Double {
        let middle = Array(samples[(samples.count / 5)..<(samples.count * 4 / 5)])
        let crossings = zip(middle, middle.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        return Double(crossings) / (Double(middle.count) / rate)
    }

    static func peak(_ samples: [Float]) -> Float { samples.map(abs).max() ?? 0 }

    @Test func withoutFilesItIsStelixsOwn() {
        let sounds = ClickSound.standard.sounds(sampleRate: 48_000, factor: 0.75)
        #expect(sounds.tone == ClickTrack.sound(accent: false, sampleRate: 48_000, factor: 0.75))
        #expect(sounds.accent == ClickTrack.sound(accent: true, sampleRate: 48_000, factor: 0.75))
    }

    @Test func oneFileGivesAHigherAndShorterAccent() {
        let sounds = ClickSound(beat: Self.sine(500), accent: nil).sounds(sampleRate: Self.rate)
        let ratio = pow(2, 7.0 / 12)
        #expect(abs(Self.frequency(sounds.tone, rate: Self.rate) - 500) < 10)
        #expect(abs(Self.frequency(sounds.accent, rate: Self.rate) - 500 * ratio) < 15)
        #expect(abs(Double(sounds.tone.count) / Double(sounds.accent.count) - ratio) < 0.01)
    }

    /// The accent made from the beat's file, as many semitones away as the user wants.
    @Test(arguments: [-12, -5, 0, 3, 12])
    func theAccentIsMovedByTheSemitones(semitones: Int) {
        let sounds = ClickSound(beat: Self.sine(500), accent: nil, accentSemitones: semitones).sounds(sampleRate: Self.rate)
        let ratio = pow(2, Double(semitones) / 12)
        #expect(abs(Self.frequency(sounds.accent, rate: Self.rate) / (500 * ratio) - 1) < 0.04)
        #expect(abs(Self.frequency(sounds.tone, rate: Self.rate) - 500) < 10)
        #expect(abs(Self.peak(sounds.accent) - 1) < 0.001)
    }

    /// Lower it is longer, but never past what a click lasts, and it fades out there.
    @Test(arguments: [1.0, 0.5, 1.5])
    func aLowerAccentIsNotPastTheLimit(factor: Double) {
        let sound = ClickSound(beat: Self.sine(500, seconds: 0.3), accent: nil, accentSemitones: -12)
        let accent = sound.sounds(sampleRate: Self.rate, factor: factor).accent
        #expect(accent.count == Int((ClickSample.maxSeconds * Self.rate * factor).rounded()))
        #expect(abs(accent.last!) < 0.01)
        #expect(Self.peak(Array(accent.suffix(20))) < 0.1)
    }

    @Test func theUsualSemitonesAreSeven() {
        let sample = Self.sine(500)
        #expect(ClickSound(beat: sample, accent: nil) == ClickSound(beat: sample, accent: nil, accentSemitones: 7))
        #expect(ClickSoundSettings().accentSemitones == 7)
    }

    /// A line from the other process could carry any integer.
    @Test func theSemitonesAreAlwaysInTheRange() {
        let far = ClickSound(settings: ClickSoundSettings(accentSemitones: 500))
        #expect(far.accentSemitones == 12)
        #expect(ClickSound(settings: ClickSoundSettings(accentSemitones: -500)).accentSemitones == -12)
    }

    /// An accent of its own, or Stelix's, is not moved.
    @Test func onlyTheAccentMadeFromTheBeatIsMoved() {
        let beat = Self.sine(500), accent = Self.sine(900)
        #expect(ClickSound(beat: beat, accent: accent, accentSemitones: 2).sounds(sampleRate: Self.rate).accent
            == ClickSound(beat: beat, accent: accent).sounds(sampleRate: Self.rate).accent)
        #expect(ClickSound(beat: nil, accent: nil, accentSemitones: 2).sounds(sampleRate: Self.rate).accent
            == ClickSound.standard.sounds(sampleRate: Self.rate).accent)
    }

    @Test func thePeaksAreThoseOfStelixsOwn() {
        for sound in [ClickSound(beat: Self.sine(500), accent: nil),
                      ClickSound(beat: Self.sine(500), accent: Self.sine(900, seconds: 0.1))] {
            for rate in [44_100.0, 48_000, 96_000] {
                let sounds = sound.sounds(sampleRate: rate, factor: 0.75)
                #expect(abs(Self.peak(sounds.tone) - 0.9) < 0.001)
                #expect(abs(Self.peak(sounds.accent) - 1) < 0.001)
            }
        }
    }

    @Test func twoFilesAreTheBeatAndTheAccentAsTheyAre() {
        let sounds = ClickSound(beat: Self.sine(500), accent: Self.sine(900, seconds: 0.1)).sounds(sampleRate: Self.rate)
        #expect(abs(Self.frequency(sounds.accent, rate: Self.rate) - 900) < 15)
        #expect(sounds.accent.count == Int(0.1 * Self.rate))
        #expect(abs(Self.frequency(sounds.tone, rate: Self.rate) - 500) < 10)
    }

    @Test func anAccentAloneLeavesTheBeatAsItWas() {
        let sounds = ClickSound(beat: nil, accent: Self.sine(900)).sounds(sampleRate: Self.rate)
        #expect(sounds.tone == ClickTrack.sound(accent: false, sampleRate: Self.rate))
        #expect(abs(Self.frequency(sounds.accent, rate: Self.rate) - 900) < 15)
    }

    /// Played by a varispeed at `factor`, it comes out with its pitch and its length.
    @Test(arguments: [0.5, 0.75, 1.5])
    func aSpeedIsCompensated(factor: Double) {
        let sounds = ClickSound(beat: Self.sine(500), accent: nil).sounds(sampleRate: Self.rate, factor: factor)
        #expect(abs(Double(sounds.tone.count) - 0.2 * Self.rate * factor) <= 1)
        // One crossing more or less in the shortest of them is 17 Hz.
        #expect(abs(Self.frequency(sounds.tone, rate: Self.rate) - 500 / factor) < 20)
    }

    @Test func anotherRateKeepsPitchAndLength() {
        let sounds = ClickSound(beat: Self.sine(500), accent: nil).sounds(sampleRate: 48_000)
        #expect(abs(Double(sounds.tone.count) - 0.2 * 48_000) <= 1)
        #expect(abs(Self.frequency(sounds.tone, rate: 48_000) - 500) < 10)
    }

    /// The attack stays at the first samples: a resampling must not smear it later.
    @Test func theAttackStaysAtTheStart() {
        let sample = ClickSample(samples: ClickSampleTests.hit(amplitude: 1))
        for factor in [1.0, 0.5, 1.5] {
            let sounds = ClickSound(beat: sample, accent: nil).sounds(sampleRate: 48_000, factor: factor)
            for sound in [sounds.tone, sounds.accent] {
                #expect((sound.firstIndex { abs($0) >= 0.4 } ?? .max) < 48)
            }
        }
    }

    // MARK: - The notes of Stelix's own

    private static func measured(_ note: ClickPitch) -> Double {
        let sound = ClickSound(beat: nil, accent: nil, notes: ClickNotes(beat: note)).sounds(sampleRate: rate).tone
        // From the first zero crossings: the rest decays.
        var crossings: [Double] = []
        for i in 1..<sound.count where sound[i - 1] < 0 && sound[i] >= 0 {
            crossings.append(Double(i) - Double(sound[i]) / Double(sound[i] - sound[i - 1]))
        }
        return rate * Double(crossings.count - 1) / (crossings.last! - crossings.first!)
    }

    @Test(arguments: [48, 60, 73, 83, 91, 108])
    func theBeatHasItsNote(midi: Int) {
        let note = ClickPitch(midi: midi)
        #expect(abs(1200 * log2(Self.measured(note) / note.frequency)) < 20)
    }

    @Test func beatAndAccentHaveTheirOwnNotes() {
        let sound = ClickSound(beat: nil, accent: nil, notes: ClickNotes(beat: ClickPitch(midi: 60), accent: ClickPitch(midi: 74)))
        let sounds = sound.sounds(sampleRate: Self.rate)
        #expect(sounds.tone == ClickTrack.sound(accent: false, sampleRate: Self.rate, note: ClickPitch(midi: 60)))
        #expect(sounds.accent == ClickTrack.sound(accent: true, sampleRate: Self.rate, note: ClickPitch(midi: 74)))
        #expect(sounds.tone != ClickSound.standard.sounds(sampleRate: Self.rate).tone)
    }

    /// A low note rings long enough for its pitch to be heard; a high one is as short as ever.
    @Test func aLowNoteIsLonger() {
        func length(_ midi: Int) -> Int { ClickTrack.sound(accent: false, sampleRate: Self.rate, note: ClickPitch(midi: midi)).count }
        #expect(length(83) == Int(0.05 * Self.rate) && length(108) == length(83))
        #expect(length(48) > length(60) && length(60) > length(83))
        #expect(length(48) <= Int(ClickSample.maxSeconds * Self.rate))
    }

    @Test func everyNoteEndsInSilence() {
        for midi in ClickPitch.range {
            let sound = ClickTrack.sound(accent: true, sampleRate: 48_000, note: ClickPitch(midi: midi))
            #expect(Self.peak(sound.suffix(50).map { $0 }) < 0.01, "\(midi)")
            #expect(Self.peak(sound) > 0.7 && Self.peak(sound) <= 1, "\(midi)")
        }
    }

    /// Only Stelix's own sound has a note.
    @Test func aFileIgnoresTheNotes() {
        let sample = Self.sine(500)
        let plain = ClickSound(beat: sample, accent: nil).sounds(sampleRate: Self.rate)
        let noted = ClickSound(beat: sample, accent: nil, notes: ClickNotes(beat: ClickPitch(midi: 60), accent: ClickPitch(midi: 60)))
            .sounds(sampleRate: Self.rate)
        #expect(plain.tone == noted.tone && plain.accent == noted.accent)
    }

    // MARK: - The prepared copy

    @Test func thePreparedCopyComesBackTheSame() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "ClickSoundTests-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let sample = ClickSample(samples: ClickSampleTests.hit(amplitude: 1))
        try sample.write(to: url)
        #expect(ClickSample(preparedAt: url) == sample)
    }

    @Test func aDamagedCopyIsNoSound() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "ClickSoundTests-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(ClickSample(preparedAt: url) == nil)
        try Data("not audio".utf8).write(to: url)
        #expect(ClickSample(preparedAt: url) == nil)
        // Not one of ours: too long, or at another rate.
        try StemFiles.writeWAV([Float](repeating: 0.1, count: 2 * 44_100), frames: 44_100, sampleRate: Self.rate, to: url)
        #expect(ClickSample(preparedAt: url) == nil)
        try StemFiles.writeWAV([Float](repeating: 0.1, count: 2 * 4_800), frames: 4_800, sampleRate: 48_000, to: url)
        #expect(ClickSample(preparedAt: url) == nil)
    }

    @Test func filesBecomeASound() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "ClickSoundTests-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let sample = ClickSample(samples: ClickSampleTests.hit(amplitude: 1))
        try sample.write(to: url)
        #expect(ClickSound(settings: ClickSoundSettings(beat: url.path, accent: nil)) == ClickSound(beat: sample, accent: nil))
        // A copy that is gone is Stelix's own sound.
        #expect(ClickSound(settings: ClickSoundSettings(beat: "/nowhere.wav", accent: url.path)) == ClickSound(beat: nil, accent: sample))
        #expect(ClickSound(settings: ClickSoundSettings()) == .standard)
    }

    // MARK: - A click closes the one before

    @Test func aSoundThatFitsIsWhole() {
        #expect(ClickTrack.audible(1000, before: nil, sampleRate: Self.rate) == 1000)
        #expect(ClickTrack.audible(1000, before: 1000, sampleRate: Self.rate) == 1000)
        #expect(ClickTrack.audible(1000, before: 5000, sampleRate: Self.rate) == 1000)
    }

    /// Few lengths for many gaps, never past the next click.
    @Test func aSoundThatDoesNotFitEndsBeforeTheNext() {
        for gap in 2000..<3000 {
            let length = ClickTrack.audible(10_000, before: gap, sampleRate: Self.rate)
            #expect(length <= gap && length > gap - Int(0.005 * Self.rate) - 1)
        }
        #expect(Set((2000..<3000).map { ClickTrack.audible(10_000, before: $0, sampleRate: Self.rate) }).count <= 6)
    }

    @Test func aClosedSoundFadesOutInTwoMilliseconds() {
        let sound = [Float](repeating: 1, count: 1000)
        let closed = ClickTrack.closed(sound, at: 600, sampleRate: Self.rate)
        let fade = Int(0.002 * Self.rate)
        #expect(closed.count == 600)
        #expect(closed[..<(600 - fade)].allSatisfy { $0 == 1 })
        #expect(closed.last! < 0.05)
        #expect(zip(closed, closed.dropFirst()).allSatisfy { abs($0 - $1) < 0.02 })
        #expect(ClickTrack.closed(sound, at: 1000, sampleRate: Self.rate) == sound)
    }

    @Test func theFileHasEveryClickAndNoTailOverTheNext() {
        // 400 BPM, 150 ms apart, with a sound of 300 ms.
        let sound = ClickSound(beat: Self.sine(500, seconds: 0.3), accent: nil)
        let step = Int(0.15 * Self.rate)
        let hits = (0..<8).map { ClickTrack.Hit(frame: $0 * step, accent: false) }
        let frames = step * 10
        let planar = ClickTrack.render(hits, frames: frames, sampleRate: Self.rate, sound: sound)
        let tone = sound.sounds(sampleRate: Self.rate).tone
        for hit in hits {
            #expect(Array(planar[hit.frame..<(hit.frame + 4000)]) == Array(tone[..<4000]))
        }
        #expect(Self.peak(planar) <= 0.91)
        // The last one is whole.
        #expect(planar[(7 * step + tone.count / 2)..<(7 * step + tone.count / 2 + 100)].contains { abs($0) > 0.5 })
    }
}
