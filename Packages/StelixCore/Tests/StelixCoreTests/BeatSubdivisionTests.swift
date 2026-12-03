// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Accelerate
import Foundation
import Testing
@testable import StelixCore

/// One at a time, and short: they count in debug, where the sums are slow, next to tests that time themselves.
@Suite(.serialized)
struct BeatSubdivisionTests {
    static let rate = 22_050.0

    /// Short noise bursts on every eighth of a 9/8 track from `start`: the first of the bar loudest, then the first of
    /// each group of three, then the others (`weak`: 0 leaves them out).
    static func nineEight(eighth: Double, seconds: Double = 16, rate: Double = rate, start: Double = 0.3,
                          weak: Float = 0.35, sixteenths: Float = 0) -> [Float] {
        var out = [Float](repeating: 0, count: Int(seconds * rate))
        var seed: UInt32 = 7
        func burst(at time: Double, _ gain: Float) {
            let first = Int(time * rate)
            let length = Int(0.03 * rate)
            for i in 0..<length where first + i < out.count {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Float(seed >> 8) / Float(1 << 24) * 2 - 1
                out[first + i] += gain * noise * exp(-Float(i) / Float(0.006 * rate))
            }
        }
        var index = 0
        while start + Double(index) * eighth < seconds - 0.1 {
            let time = start + Double(index) * eighth
            burst(at: time, index % 9 == 0 ? 0.9 : index % 3 == 0 ? 0.6 : weak)
            if sixteenths > 0 { burst(at: time + eighth / 2, sixteenths) }
            index += 1
        }
        return out
    }

    /// Apple's beats on it: one every `eighths` eighths.
    static func beats(every eighths: Int, eighth: Double, seconds: Double = 16, start: Double = 0.3) -> [Double] {
        stride(from: start, to: seconds - 0.2, by: eighth * Double(eighths)).map { $0 }
    }

    @Test(arguments: [(1, 0.45), (1, 0.5), (2, 0.3), (2, 0.4), (3, 0.2), (3, 0.3)])
    func tellsHowManyEighthsABeatIs(_ eighths: Int, _ eighth: Double) {
        let audio = Self.nineEight(eighth: eighth, seconds: 24)
        let beats = Self.beats(every: eighths, eighth: eighth, seconds: 24)
        #expect(BeatSubdivision.eighths(mono: audio, rate: Self.rate, beats: beats) == eighths)
    }

    /// The same at the rates the Mac's outputs run at.
    @Test(arguments: [44_100.0, 48_000, 96_000])
    func doesNotDependOnTheRate(_ rate: Double) {
        let audio = Self.nineEight(eighth: 0.25, seconds: 10, rate: rate)
        #expect(BeatSubdivision.eighths(mono: audio, rate: rate, beats: Self.beats(every: 3, eighth: 0.25, seconds: 10)) == 3)
    }

    @Test func doesNotDependOnTheLevel() {
        let audio = Self.nineEight(eighth: 0.25)
        let soft = vDSP.multiply(0.02, audio)
        #expect(BeatSubdivision.eighths(mono: soft, rate: Self.rate, beats: Self.beats(every: 3, eighth: 0.25)) == 3)
    }

    /// Beats in seconds from the first sample; the ones outside the samples do not count.
    @Test func theBeatsOutsideTheAudioAreLeftOut() {
        let audio = Self.nineEight(eighth: 0.25)
        let beats = Self.beats(every: 3, eighth: 0.25) + [20, 21, 22, 23, 24]
        #expect(BeatSubdivision.eighths(mono: audio, rate: Self.rate, beats: beats) == 3)
    }

    @Test func nothingToReadGivesNothing() {
        let beats = Self.beats(every: 3, eighth: 0.25)
        #expect(BeatSubdivision.eighths(mono: [], rate: Self.rate, beats: beats) == nil)
        #expect(BeatSubdivision.eighths(mono: [Float](repeating: 0, count: Int(Self.rate) * 12), rate: Self.rate, beats: beats) == nil)
        #expect(BeatSubdivision.eighths(mono: Self.nineEight(eighth: 0.25), rate: Self.rate, beats: []) == nil)
        #expect(BeatSubdivision.eighths(mono: Self.nineEight(eighth: 0.25), rate: Self.rate, beats: Array(beats.prefix(5))) == nil)
    }

    /// A steady tone has no onsets to go by: not enough to choose.
    @Test func withoutOnsetsItIsUnsure() {
        let tone = (0..<(Int(Self.rate) * 12)).map { 0.2 * sin(2 * Float.pi * 220 * Float($0) / Float(Self.rate)) }
        #expect(BeatSubdivision.eighths(mono: tone, rate: Self.rate, beats: Self.beats(every: 3, eighth: 0.25, seconds: 12)) == nil)
    }

    /// Noise has onsets, but none where the beat puts them.
    @Test(arguments: [0.3, 0.45, 0.6, 0.8, 1.0])
    func onsetsThatFollowNoBeatAreNotAnAnswer(_ beat: Double) {
        var seed: UInt32 = 3
        let noise = (0..<(Int(Self.rate) * 12)).map { _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return 0.1 * (Float(seed >> 8) / Float(1 << 24) * 2 - 1)
        }
        let beats = stride(from: 0.3, to: 11.8, by: beat).map { $0 }
        #expect(BeatSubdivision.eighths(mono: noise, rate: Self.rate, beats: beats) == nil)
    }

    /// No reading with an eighth shorter than a tenth of a second or a dotted quarter longer than two: with beats this
    /// fast the thirds cannot be eighths, with beats this slow the beat cannot be one.
    @Test func readingsNobodyCouldCountAreLeftOut() {
        #expect(BeatSubdivision.readings(beatSeconds: 60.0 / 220) == [1, 2])
        #expect(BeatSubdivision.readings(beatSeconds: 60.0 / 100) == [1, 2, 3])
        #expect(BeatSubdivision.readings(beatSeconds: 60.0 / 50) == [2, 3])
        #expect(BeatSubdivision.readings(beatSeconds: 60.0 / 40) == [3])
    }

    /// The onsets between two beats: thirds where the beat is cut in three, halves where it is cut in two.
    @Test func theEvidenceSeparatesHalvesFromThirds() throws {
        let thirds = try #require(BeatSubdivision.evidence(mono: Self.nineEight(eighth: 0.25), rate: Self.rate,
                                                            beats: Self.beats(every: 3, eighth: 0.25)))
        #expect(thirds.third > thirds.half + 0.5)
        let halves = try #require(BeatSubdivision.evidence(mono: Self.nineEight(eighth: 0.3), rate: Self.rate,
                                                            beats: Self.beats(every: 2, eighth: 0.3)))
        #expect(halves.half > halves.third + 0.5)
    }
}
