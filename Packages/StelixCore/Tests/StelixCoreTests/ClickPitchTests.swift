// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

/// The note of Stelix's own click.
struct ClickPitchTests {
    @Test func theFrequencyIsThatOfTheNote() {
        #expect(abs(ClickPitch(midi: 69).frequency - 440) < 1e-9)
        #expect(abs(ClickPitch(midi: 60).frequency - 261.6256) < 0.001)
        #expect(abs(ClickPitch(midi: 81).frequency - 880) < 1e-9)
    }

    /// The middle C is C3, as in Logic.
    @Test func theNameHasTheOctave() {
        #expect(ClickPitch(midi: 60).name == "C3")
        #expect(ClickPitch(midi: 73).name == "C#4")
        #expect(ClickPitch(midi: 48).name == "C2")
        #expect(ClickPitch(midi: 69).name == "A3")
    }

    /// The sound it always had, 1000 and 1600 Hz, to less than a quarter tone.
    @Test func theDefaultsAreTheNotesOfTheSoundItHad() {
        #expect(ClickPitch.beat.name == "B4")
        #expect(ClickPitch.accent.name == "G5")
        #expect(abs(1200 * log2(ClickPitch.beat.frequency / 1000)) < 50)
        #expect(abs(1200 * log2(ClickPitch.accent.frequency / 1600)) < 50)
    }

    @Test(arguments: [("C3", 60), ("c3", 60), (" d3 ", 62), ("C#4", 73), ("c♯4", 73), ("Db4", 73), ("D♭4", 73), ("bb3", 70),
                      ("B3", 71), ("C diesis 4", 73), ("Do3", 60), ("do#3", 61), ("Sol 4", 79), ("Si3", 71), ("Mib3", 63),
                      ("re bemolle 3", 61), ("C sharp 4", 73), ("D flat 4", 73), ("Cb4", 71), ("B#3", 72), ("C7", 108), ("C2", 48)])
    func aTypedNoteIsRead(text: String, midi: Int) {
        #expect(ClickPitch(typed: text)?.midi == midi, "\(text)")
    }

    @Test(arguments: ["", "C", "4", "H4", "C44", "C-1", "C1", "C#7", "B1", "C8", "hello", "C4x", "##4", "C##4"])
    func anythingElseIsRefused(text: String) {
        #expect(ClickPitch(typed: text) == nil, "\(text)")
    }

    @Test func theArrowsStopAtTheEnds() {
        let low = ClickPitch(midi: ClickPitch.range.lowerBound), high = ClickPitch(midi: ClickPitch.range.upperBound)
        #expect(low.name == "C2" && high.name == "C7")
        #expect(!low.canLower && low.canRaise && low.lowered() == low)
        #expect(!high.canRaise && high.canLower && high.raised() == high)
        #expect(ClickPitch(midi: 60).raised().midi == 61 && ClickPitch(midi: 60).lowered().midi == 59)
        #expect(ClickPitch(midi: 0) == low && ClickPitch(midi: 127) == high)
    }

    @Test func everyNameIsReadBack() {
        for midi in ClickPitch.range { #expect(ClickPitch(typed: ClickPitch(midi: midi).name)?.midi == midi) }
    }
}
