// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

/// The tuning read from the spectrum, on generated music only.
struct TuningScannerTests {
    private typealias Signals = TuningTestSignals

    @Test(arguments: [0.0, -32, 17, 45, -48, 49.5], [44_100.0, 48_000.0, 96_000.0, 192_000.0])
    func readsGeneratedChords(cents: Double, rate: Double) throws {
        let found = try #require(TuningScanner.tuning(mono: Signals.chords(seconds: 20, rate: rate, cents: cents),
                                                      rate: rate))
        #expect(Signals.error(found.cents, cents) <= 1, "\(found.cents) for \(cents)")
    }

    /// Next to the edge of the semitone the reading stays on the circle: never a semitone away.
    @Test(arguments: [49.5, -49.5])
    func readsNearTheWrap(cents: Double) throws {
        let found = try #require(TuningScanner.tuning(mono: Signals.chords(seconds: 20, rate: 44_100, cents: cents, seed: 7),
                                                      rate: 44_100))
        #expect(Signals.error(found.cents, cents) <= 1, "\(found.cents) for \(cents)")
    }

    @Test(arguments: [0.0, -32, 17])
    func readsADetunedVoiceOverChords(cents: Double) throws {
        let rate = 44_100.0
        let chords = Signals.chords(seconds: 20, rate: rate, cents: cents, seed: 11)
        let voice = Signals.detunedVoice(seconds: 20, rate: rate, cents: cents, spread: 18, seed: 12)
        let found = try #require(TuningScanner.tuning(mono: zip(chords, voice).map { $0 + $1 }, rate: rate))
        #expect(Signals.error(found.cents, cents) <= 3, "\(found.cents) for \(cents)")
    }

    /// A voice alone still reads, more roughly: each note is up to 18 cents off and nothing holds the pitch.
    /// Each note sung up to 18 cents off: a minute of them agrees enough to read.
    @Test func aVoiceAloneStillReads() throws {
        let rate = 44_100.0
        let found = try #require(TuningScanner.tuning(mono: Signals.detunedVoice(seconds: 60, rate: rate, cents: 17,
                                                                                 spread: 18), rate: rate))
        #expect(Signals.error(found.cents, 17) <= 10, "\(found.cents)")
    }

    /// Sung within 8 cents, 20 s are enough: what the Live reads at once.
    @Test(arguments: 1...5)
    func aVoiceInTuneReadsInTwentySeconds(seed: Int) throws {
        let rate = 44_100.0
        let found = try #require(TuningScanner.tuning(mono: Signals.detunedVoice(seconds: 20, rate: rate, cents: -23,
                                                                                 spread: 8, seed: UInt64(seed)), rate: rate))
        #expect(Signals.error(found.cents, -23) <= 5, "\(found.cents)")
    }

    @Test func noiseSilenceAndDrumsDoNotRead() {
        let rate = 44_100.0
        #expect(TuningScanner.tuning(mono: Signals.noise(seconds: 20, rate: rate), rate: rate) == nil)
        #expect(TuningScanner.tuning(mono: [Float](repeating: 0, count: Int(20 * rate)), rate: rate) == nil)
        #expect(TuningScanner.tuning(mono: Signals.clicks(seconds: 20, rate: rate), rate: rate) == nil)
        #expect(TuningScanner.tuning(mono: [], rate: rate) == nil)
    }

    @Test func streamingMatchesOneShot() {
        let rate = 48_000.0
        let music = Signals.chords(seconds: 12, rate: rate, cents: -20, seed: 5)
        let whole = TuningScanner(rate: rate)
        music.withUnsafeBufferPointer { whole.append($0) }
        let blocks = TuningScanner(rate: rate)
        for start in stride(from: 0, to: music.count, by: 4096) {
            music[start..<min(music.count, start + 4096)].withUnsafeBufferPointer { blocks.append($0) }
        }
        #expect(whole.reading == blocks.reading)
        #expect(whole.reading.peaks > 0)
    }

    /// Read modulo a semitone: a song at A = 415 Hz (about 100.7 cents under 440) reads as about -0.7.
    @Test func aBaroqueSongReadsAsASemitoneBelow() throws {
        let cents = 1200 * log2(415.0 / 440)
        let found = try #require(TuningScanner.tuning(mono: Signals.chords(seconds: 20, rate: 44_100, cents: cents),
                                                      rate: 44_100))
        #expect(Signals.error(found.cents, -0.7) <= 1, "\(found.cents)")
    }
}

/// The Live's reading: shown after two that agree, kept through small moves and unsure readings.
struct TuningFollowerTests {
    private static func near(_ tuning: Tuning?, _ cents: Double) -> Bool {
        guard let tuning else { return false }
        return TuningTestSignals.error(tuning.cents, cents) <= 0.01
    }

    @Test func showsAfterTwoAgreeingReadings() {
        var follower = TuningFollower()
        #expect(follower.observe(Tuning(cents: 10)) == nil)
        #expect(Self.near(follower.observe(Tuning(cents: 11)), 10.5))
    }

    @Test func doesNotShowTwoThatDisagree() {
        var follower = TuningFollower()
        _ = follower.observe(Tuning(cents: 10))
        #expect(follower.observe(Tuning(cents: 20)) == nil)
    }

    /// A reading near the shown tuning refines it: the shown value is the mean of the readings that agree with it.
    @Test func agreeingReadingsRefineIt() {
        var follower = TuningFollower()
        _ = follower.observe(Tuning(cents: 10))
        _ = follower.observe(Tuning(cents: 11))
        #expect(Self.near(follower.observe(Tuning(cents: 12)), 11))
    }

    /// Readings of 20 s scatter by a cent or two around the song's tuning. The first two agreeing ones, both 2 cents
    /// low, must not stay on screen for the whole song: the mean of what follows pulls the number to the truth.
    @Test func aLowStartConvergesToTheTruth() throws {
        var follower = TuningFollower()
        _ = follower.observe(Tuning(cents: -2.3))
        _ = follower.observe(Tuning(cents: -2.0))
        for index in 0..<40 { _ = follower.observe(Tuning(cents: index % 2 == 0 ? 0.6 : 0.0)) }
        let shown = try #require(follower.shown)
        #expect(abs(shown.cents - 0.3) <= 0.1, "\(shown.cents)")
    }

    /// The mean remembers `TuningFollower.memory` readings: a slow drift (a live recording) is followed.
    @Test func theMeanForgetsOldReadings() throws {
        var follower = TuningFollower()
        var cents = 0.0
        for _ in 0..<120 {
            _ = follower.observe(Tuning(cents: cents))
            cents += 0.1
        }
        let shown = try #require(follower.shown)
        #expect(abs(shown.cents - (cents - 0.1 * Double(TuningFollower.memory) / 2)) <= 1, "\(shown.cents)")
    }

    /// Another song without a pause between (a gapless album, a crossfade): as for the key, two of the last three
    /// readings away from the shown tuning hide it, and the new one shows after two that agree.
    @Test func aNewTuningGoesThroughNothing() {
        var follower = TuningFollower()
        _ = follower.observe(Tuning(cents: 10))
        _ = follower.observe(Tuning(cents: 11))
        #expect(Self.near(follower.observe(Tuning(cents: -20)), 10.5))
        #expect(follower.observe(Tuning(cents: -21)) == nil)
        #expect(Self.near(follower.observe(Tuning(cents: -20)), -20.5))
    }

    @Test func oneReadingAwayKeepsIt() {
        var follower = TuningFollower()
        _ = follower.observe(Tuning(cents: 10))
        _ = follower.observe(Tuning(cents: 11))
        #expect(Self.near(follower.observe(Tuning(cents: 30)), 10.5))
        #expect(Self.near(follower.observe(Tuning(cents: 10.5)), 10.5))
        #expect(Self.near(follower.observe(Tuning(cents: 10.5)), 10.5))
        #expect(Self.near(follower.observe(Tuning(cents: 30)), 10.5))
    }

    /// A reading a little off, under `TuningFollower.away`, is not counted against the shown tuning.
    @Test func aReadingALittleOffIsNotAway() {
        var follower = TuningFollower()
        _ = follower.observe(Tuning(cents: 10))
        _ = follower.observe(Tuning(cents: 11))
        _ = follower.observe(Tuning(cents: 14.5))
        #expect(follower.observe(Tuning(cents: 6.5)) != nil)
    }

    /// As for the key, an unsure reading counts as away: a song that no longer reads does not keep the last one's.
    @Test func unsureReadingsCountAsAway() {
        var follower = TuningFollower()
        _ = follower.observe(Tuning(cents: 10))
        _ = follower.observe(Tuning(cents: 11))
        #expect(Self.near(follower.observe(nil), 10.5))
        #expect(follower.observe(nil) == nil)
    }

    @Test func followerAgreesAcrossTheWrap() {
        var follower = TuningFollower()
        _ = follower.observe(Tuning(cents: 49))
        #expect(Self.near(follower.observe(Tuning(cents: -49)), 50))
    }

    @Test func resetClears() {
        var follower = TuningFollower()
        _ = follower.observe(Tuning(cents: 10))
        _ = follower.observe(Tuning(cents: 11))
        follower.reset()
        #expect(follower.shown == nil)
        #expect(follower.observe(Tuning(cents: 30)) == nil)
    }

    /// From 6 s of music, as the key, every 2 s.
    @Test func liveWindowReadsTheMusicSinceThePause() {
        #expect(LiveTuningWindow.music(available: 25, sincePause: nil, delay: 0) == 20)
        #expect(LiveTuningWindow.music(available: 25, sincePause: 12, delay: 0) == 12)
        #expect(LiveTuningWindow.music(available: 25, sincePause: 6, delay: 0) == 6)
        #expect(LiveTuningWindow.music(available: 25, sincePause: 5, delay: 0) == nil)
        #expect(LiveTuningWindow.music(available: 5, sincePause: nil, delay: 0) == nil)
        #expect(LiveTuningWindow.hop == 2)
    }

    /// The window ends at what is heard, `delay` before the newest input: what is not out yet does not count toward
    /// the minimum.
    @Test func liveWindowEndsAtWhatIsHeard() {
        #expect(LiveTuningWindow.music(available: 25, sincePause: nil, delay: 2) == 20)
        #expect(LiveTuningWindow.music(available: 21, sincePause: nil, delay: 2) == 19)
        #expect(LiveTuningWindow.music(available: 25, sincePause: 8, delay: 2) == 6)
        #expect(LiveTuningWindow.music(available: 25, sincePause: 7, delay: 2) == nil)
    }

    /// The panel reopened with no pause since it closed: the tuning stays, as the key, and the readings from now on
    /// judge it as any other; one away from before the close does not count.
    @Test func aResumedTuningStays() {
        var follower = TuningFollower()
        _ = follower.observe(Tuning(cents: 10))
        _ = follower.observe(Tuning(cents: 11))
        _ = follower.observe(Tuning(cents: 30))
        follower.resume()
        #expect(Self.near(follower.shown, 10.5))
        #expect(Self.near(follower.observe(Tuning(cents: 30)), 10.5))
        #expect(Self.near(follower.observe(Tuning(cents: 10.5)), 10.5))
    }

    /// Another song meanwhile, without a pause: two of the first readings away and it goes.
    @Test func aResumedTuningGoesIfTheMusicChanged() {
        var follower = TuningFollower()
        _ = follower.observe(Tuning(cents: 10))
        _ = follower.observe(Tuning(cents: 11))
        follower.resume()
        _ = follower.observe(Tuning(cents: -20))
        #expect(follower.observe(Tuning(cents: -20)) == nil)
    }
}

/// The clip's tuning, read from its file as the separation reads it.
struct TuningFileTests {
    /// Chords at A = 432 Hz in a stereo file at `rate`.
    private static func file(rate: Double) throws -> URL {
        let mono = TuningTestSignals.chords(seconds: 20, rate: rate, cents: Tuning.cents(hertz: 432))
        let url = FileManager.default.temporaryDirectory.appending(path: "TuningFileTests-\(UUID().uuidString).wav")
        try StemFiles.writeWAV(mono + mono, frames: mono.count, sampleRate: rate, to: url)
        return url
    }

    @Test(arguments: [44_100.0, 96_000.0])
    func readsAFileAtAnyRate(rate: Double) throws {
        let url = try Self.file(rate: rate)
        defer { try? FileManager.default.removeItem(at: url) }
        let found = try #require(try TuningScanner.reading(file: url).tuning)
        #expect(abs(found.cents - -31.77) <= 1, "\(found.cents)")
    }

    /// Chords on the left only, silence on the right: averaged, the chords still read.
    @Test func readsAFileWhoseChannelsDiffer() throws {
        let rate = 48_000.0
        let mono = TuningTestSignals.chords(seconds: 20, rate: rate, cents: Tuning.cents(hertz: 432))
        let url = FileManager.default.temporaryDirectory.appending(path: "TuningFileTests-\(UUID().uuidString).wav")
        try StemFiles.writeWAV(mono + [Float](repeating: 0, count: mono.count), frames: mono.count, sampleRate: rate, to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let found = try #require(try TuningScanner.reading(file: url).tuning)
        #expect(abs(found.cents - -31.77) <= 1, "\(found.cents)")
    }

    @Test func anUnreadableFileThrows() {
        let url = FileManager.default.temporaryDirectory.appending(path: "TuningFileTests-missing.wav")
        #expect(throws: EngineFailure.self) { try TuningScanner.reading(file: url) }
    }

    @Test func noiseIsNotSure() throws {
        let rate = 44_100.0
        let mono = TuningTestSignals.noise(seconds: 10, rate: rate)
        let url = FileManager.default.temporaryDirectory.appending(path: "TuningFileTests-\(UUID().uuidString).wav")
        try StemFiles.writeWAV(mono + mono, frames: mono.count, sampleRate: rate, to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try TuningScanner.reading(file: url).tuning == nil)
    }
}
