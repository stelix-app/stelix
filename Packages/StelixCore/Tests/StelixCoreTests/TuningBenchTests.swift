// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

/// The tuning reader against generated songs of many kinds, each moved to offsets across the whole range.
struct TuningBenchTests {
    static let offsets: [Double] = [-47, -23, 0, 19, 46]

    @Test(arguments: TuningGenre.allCases)
    func readsEveryGenre(genre: TuningGenre) {
        let rate = 44_100.0
        var errors: [Double] = []
        for (index, cents) in Self.offsets.enumerated() {
            let found = TuningScanner.tuning(mono: genre.signal(rate: rate, cents: cents, seed: UInt64(index + 1)),
                                             rate: rate)
            errors.append(found.map { TuningTestSignals.error($0.cents, cents) } ?? .infinity)
        }
        let shown = errors.map { $0.isFinite ? String(format: "%.1f", $0) : "none" }.joined(separator: " ")
        #expect(errors.allSatisfy { $0 <= genre.tolerance }, "\(genre.rawValue): \(shown)")
    }

    /// The third and sixth partials sit 1.96 cents over the equal-tempered fifth above them: counted as notes, they
    /// pull every reading of a song with chords the same way.
    @Test(arguments: [TuningGenre.piano, .stretchedPiano, .strings, .loudDrums, .loFi, .shortClip])
    func chordsHaveNoFixedBias(genre: TuningGenre) {
        let rate = 44_100.0
        var signed: [Double] = []
        for (index, cents) in Self.offsets.enumerated() {
            let reading = TuningScanner(rate: rate)
            genre.signal(rate: rate, cents: cents, seed: UInt64(index + 1)).withUnsafeBufferPointer { reading.append($0) }
            signed.append(Tuning(cents: reading.reading.cents - cents).cents)
        }
        let mean = signed.reduce(0, +) / Double(signed.count)
        #expect(abs(mean) <= 0.3, "\(genre.rawValue): mean \(String(format: "%+.2f", mean))")
    }

    /// Notes at pitches drawn anywhere, off any scale, in one to four voices: no tuning. Their peaks still gather near
    /// some cent by chance, the more the fewer the notes, so a share of the weight near the best cent says nothing alone.
    @Test(arguments: 1...4)
    func randomPitchesDoNotRead(voices: Int) {
        let rate = 44_100.0
        for seed in 1...6 {
            for seconds in [10.0, 20.0] {
                let signals = TuningGenreSignals(rate: rate, seconds: seconds, cents: 0, seed: UInt64(seed * 7 + voices))
                let reading = TuningScanner(rate: rate)
                signals.offScale(voices: voices).withUnsafeBufferPointer { reading.append($0) }
                #expect(reading.tuning == nil, "seed \(seed), \(seconds) s: \(reading.reading)")
            }
        }
    }

    /// Speech: syllables that glide, no held note.
    @Test func syllablesDoNotRead() {
        let rate = 44_100.0
        for seed in 1...6 {
            let speech = TuningGenreSignals(rate: rate, seconds: 20, cents: 0, seed: UInt64(seed)).syllables()
            #expect(TuningScanner.tuning(mono: speech, rate: rate) == nil, "seed \(seed)")
        }
    }

    /// A device at 96 kHz: the same window in time, so a detuned stack reads as at 44.1 kHz.
    @Test(arguments: [96_000.0, 192_000.0])
    func readsAStackAtHighRates(rate: Double) {
        var errors: [Double] = []
        for (index, cents) in Self.offsets.enumerated() {
            let found = TuningScanner.tuning(mono: TuningGenre.supersaw.signal(rate: rate, cents: cents, seed: UInt64(index + 1)),
                                             rate: rate)
            errors.append(found.map { TuningTestSignals.error($0.cents, cents) } ?? .infinity)
        }
        #expect(errors.allSatisfy { $0 <= TuningGenre.supersaw.tolerance }, "\(errors)")
    }
}
