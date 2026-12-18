// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

/// A song's tuning as read, the user's offset from it, and the pitch shift the offset makes with the transpose.
struct TuningValueTests {
    /// A song tuned to 432 Hz: 31.8 cents under A = 440.
    static let song432 = Tuning(cents: -31.8)

    private static func near(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= tolerance }

    @Test func wrapsIntoHalfOpenRange() {
        #expect(Tuning(cents: 50).cents == 50)
        #expect(Tuning(cents: -50).cents == 50)
        #expect(Self.near(Tuning(cents: 149).cents, 49, 1e-9))
        #expect(Tuning(cents: -31.8).cents == -31.8)
    }

    /// What the panel shows: the reading to the whole cent, as far as a reading can be trusted.
    @Test func shownToTheCent() {
        #expect(Tuning(cents: -0.4).toTheCent.cents == 0)
        #expect(Tuning(cents: -0.66).toTheCent.cents == -1)
        #expect(Tuning(cents: -31.77).toTheCent.cents == -32)
        #expect(Tuning(cents: 49.7).toTheCent.cents == 50)
    }

    @Test func hertzOfReadings() {
        #expect(Self.near(Self.song432.hertz, 432, 0.05))
        #expect(Self.near(Tuning(cents: 0).heardHertz(PitchOffset(cents: 19.6)), 445, 0.05))
    }

    /// Up to ±100 cents: what brings a song at the edge of a semitone to the other edge.
    @Test func offsetClampsAndRounds() {
        #expect(PitchOffset(cents: 31.84).tenths == 318)
        #expect(PitchOffset(tenths: 1200).tenths == 1000)
        #expect(PitchOffset(cents: -140).tenths == -1000)
        #expect(PitchOffset.zero.isZero && !PitchOffset(tenths: 1).isZero)
    }

    /// The heard tuning: from -50 to +50 cents of A = 440, whatever the song.
    @Test func heardTuningClamps() {
        #expect(HeardTuning(cents: 31.84).tenths == 318)
        #expect(HeardTuning(tenths: 700).tenths == 500)
        #expect(HeardTuning(cents: -70).tenths == -500)
        #expect(Self.near(HeardTuning(cents: -31.8).hertz, 432, 0.05))
        #expect(Self.song432.heard == HeardTuning(tenths: -318))
    }

    /// The offset the engine plays to make a song heard at a tuning.
    @Test func offsetFromTheSong() {
        #expect(HeardTuning.at440.offset(from: Self.song432) == PitchOffset(tenths: 318))
        #expect(HeardTuning.at440.offset(from: Tuning(cents: 47)) == PitchOffset(tenths: -470))
        #expect(HeardTuning(cents: -50).offset(from: Tuning(cents: 47)) == PitchOffset(tenths: -970))
        #expect(Self.song432.heard.offset(from: Self.song432).isZero)
    }

    /// What the user types: a heard tuning, in Hz or in cents from 440.
    @Test(arguments: [("440", 0), ("440 Hz", 0), ("440hz", 0), ("432,5", -298), ("432.5", -298),
                      ("+32 ct", 320), ("+32ct", 320), ("32 cent", 320), ("\u{2212}15 ct", -150), ("452,89", 500)])
    func parsesTypedInHertz(text: String, tenths: Int) {
        #expect(HeardTuning(typed: text, unit: .hertz) == HeardTuning(tenths: tenths))
    }

    @Test func parsesTypedInCents() {
        #expect(HeardTuning(typed: "-15", unit: .cents) == HeardTuning(tenths: -150))
        #expect(HeardTuning(typed: "+0,5", unit: .cents) == HeardTuning(tenths: 5))
        #expect(HeardTuning(typed: "440 Hz", unit: .cents) == .at440)
        // 440 cents is not a tuning: refused, not clamped.
        #expect(HeardTuning(typed: "440", unit: .cents) == nil)
    }

    /// Refused, not clamped: the field keeps its value and the name shows the range.
    @Test(arguments: ["460", "420", "+51 ct", "", "abc", "ct", "4 4", "0 Hz"])
    func refusesTyped(text: String) {
        #expect(HeardTuning(typed: text, unit: .hertz) == nil)
    }

    @Test func centStepsMoveByOne() {
        let heard = HeardTuning(cents: 31.8)
        #expect(heard.raised(unit: .cents) == HeardTuning(cents: 32.8))
        #expect(heard.lowered(unit: .cents) == HeardTuning(cents: 30.8))
        let top = HeardTuning(cents: 49.8)
        #expect(top.canRaise(unit: .cents))
        #expect(top.raised(unit: .cents) == HeardTuning(cents: 50))
        #expect(!HeardTuning(cents: 50).canRaise(unit: .cents))
        #expect(!HeardTuning(cents: -50).canLower(unit: .cents))
        #expect(HeardTuning(cents: -50).lowered(unit: .cents) == HeardTuning(cents: -50))
    }

    /// In Hz the arrows land on whole hertz.
    @Test func hertzStepsLandOnWholeHertz() {
        let heard = Self.song432.heard
        #expect(Self.near(heard.raised(unit: .hertz).hertz, 433, 0.02))
        #expect(Self.near(heard.lowered(unit: .hertz).hertz, 431, 0.02))
        // Between two whole hertz: to the next one up or down.
        let between = HeardTuning(cents: 1200 * log2(432.4 / 440))
        #expect(Self.near(between.raised(unit: .hertz).hertz, 433, 0.02))
        #expect(Self.near(between.lowered(unit: .hertz).hertz, 432, 0.02))
    }

    /// The limits are the same for every song, 427.47 and 452.89 Hz (±50 cents of 440), and the arrows in Hz reach
    /// them: past the last whole hertz, the limit itself, then they stop.
    @Test func hertzStepsReachTheLimits() {
        let at452 = HeardTuning(cents: 1200 * log2(452 / 440))
        let top = at452.raised(unit: .hertz)
        #expect(top == HeardTuning(cents: 50))
        #expect(Self.near(top.hertz, 452.89, 0.01))
        #expect(!top.canRaise(unit: .hertz) && top.raised(unit: .hertz) == top)
        let at428 = HeardTuning(cents: 1200 * log2(428 / 440))
        let bottom = at428.lowered(unit: .hertz)
        #expect(bottom == HeardTuning(cents: -50))
        #expect(Self.near(bottom.hertz, 427.47, 0.01))
        #expect(!bottom.canLower(unit: .hertz))
        // From the limit the arrow back lands on a whole hertz again.
        #expect(Self.near(top.lowered(unit: .hertz).hertz, 452, 0.02))
    }

    @Test func fileTags() {
        #expect(PitchOffset.zero.fileTag == nil)
        #expect(PitchOffset(cents: 31.8).fileTag == "+31.8ct")
        #expect(PitchOffset(cents: 32).fileTag == "+32ct")
        #expect(PitchOffset(cents: -15).fileTag == "-15ct")
        // Whole cents would say 0: one decimal, with a point.
        #expect(PitchOffset(cents: 0.3).fileTag == "+0.3ct")
        #expect(PitchOffset(cents: -0.4).fileTag == "-0.4ct")
    }

    @Test func pitchShiftSums() {
        let both = PitchShift(transpose: Transpose(semitones: 3), offset: PitchOffset(cents: 31.8))
        #expect(both.tenths == 3318)
        #expect(Self.near(both.cents, 331.8, 1e-9))
        #expect(PitchShift(transpose: .off, offset: .zero).isOff && PitchShift.off.isOff)
        #expect(!PitchShift(transpose: .off, offset: PitchOffset(tenths: 1)).isOff)
        #expect(PitchShift(transpose: Transpose(semitones: -2), offset: PitchOffset(cents: -15)).tenths == -2150)
    }
}
