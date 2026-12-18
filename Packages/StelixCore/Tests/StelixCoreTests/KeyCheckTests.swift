// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

/// A song tuned near the edge of a semitone sits between two keys: the key analysis may name the one the tuning reading
/// does not count from, and the panel would show a key a semitone off. `KeyCheck` puts it back on the reading's grid.
struct KeyCheckTests {
    /// Triads of a progression in `tonic` (0 = C), on piano-like notes, tuned `cents` from 440.
    static func song(tonic: Int, mode: MusicalKey.Mode, cents: Double, rate: Double = 44_100, seconds: Double = 12)
        -> [Float] {
        let signals = TuningGenreSignals(rate: rate, seconds: seconds, cents: cents, seed: UInt64(tonic + 1))
        let scale: [Double] = mode == .major ? [0, 2, 4, 5, 7, 9, 11] : [0, 2, 3, 5, 7, 8, 10]
        let degrees = mode == .major ? [0, 4, 5, 3] : [0, 5, 2, 6]
        var out = [Double](repeating: 0, count: signals.frames)
        let chord = Int(rate)
        for (index, start) in stride(from: 0, to: signals.frames, by: chord).enumerated() {
            let degree = degrees[index % degrees.count]
            for step in [0, 2, 4] {
                let position = degree + step
                let midi = 48 + Double(tonic) + scale[position % 7] + 12 * Double(position / 7)
                signals.add(&out, start: start, length: chord, hertz: signals.hertz(midi), partials: TuningGenreSignals.harmonics(8),
                            level: 0.15, decay: 1)
            }
            signals.add(&out, start: start, length: chord, hertz: signals.hertz(36 + Double(tonic) + scale[degree % 7]),
                        partials: TuningGenreSignals.harmonics(6), level: 0.15, decay: 0.8)
        }
        return out.map { Float($0) }
    }

    /// Near the edge, either name the analysis gives comes back on the reading's grid: the key and the tuning shown
    /// together are the song's pitch, whichever side of the edge the reading falls.
    @Test(arguments: [40.0, 48, 49.5, -40, -48, -49.5])
    func nearTheEdgeTheKeyFollowsTheReading(cents: Double) throws {
        for tonic in [4, 9] {
            for mode in [MusicalKey.Mode.major, .minor] {
                let scanner = TuningScanner(rate: 44_100)
                Self.song(tonic: tonic, mode: mode, cents: cents).withUnsafeBufferPointer { scanner.append($0) }
                let reading = scanner.reading
                let tuning = try #require(reading.tuning)
                // The tonic on the reading's grid: a song at +49.5 read as -49.9 counts from the semitone above.
                let grid = tonic + Int(((cents - tuning.cents) / 100).rounded())
                let other = grid + (tuning.cents > 0 ? 1 : -1)
                for named in [grid, other] {
                    let key = KeyCheck.key(MusicalKey(pitchClass: named, mode: mode), tuning: tuning, notes: reading.notes)
                    #expect(key == MusicalKey(pitchClass: grid, mode: mode),
                            "\(cents) ct, tonic \(tonic) \(mode), named \(named): got \(key.pitchClass), tuning \(tuning.cents)")
                }
            }
        }
    }

    /// Away from the edge the analysis is never second-guessed.
    @Test func awayFromTheEdgeTheKeyStays() throws {
        let scanner = TuningScanner(rate: 44_100)
        Self.song(tonic: 4, mode: .major, cents: 20).withUnsafeBufferPointer { scanner.append($0) }
        let reading = scanner.reading
        let tuning = try #require(reading.tuning)
        let named = MusicalKey(pitchClass: 5, mode: .major)
        #expect(KeyCheck.key(named, tuning: tuning, notes: reading.notes) == named)
    }

    /// The Studio shows the checked key: a song in E 48 cents sharp, named F by the analysis, shows E.
    @Test func theStudioShowsTheCheckedKey() throws {
        let scanner = TuningScanner(rate: 44_100)
        Self.song(tonic: 4, mode: .major, cents: 48).withUnsafeBufferPointer { scanner.append($0) }
        let reading = scanner.reading
        let tuning = try #require(reading.tuning)
        let named = MusicalKey(pitchClass: 5, mode: .major)
        let count = KeyScan(duration: 60).windowCount
        let scan = KeyScan(duration: 60, windows: (0..<count).map { KeyWindow(index: $0, key: named) })
        #expect(scan.key(at: 30) == named)
        let result = StemsResult(folder: "/tmp", files: [:], duration: 60, waveforms: [:], keyScan: scan, tuning: tuning,
                                 tuningNotes: reading.notes)
        #expect(result.key(at: 30) == MusicalKey(pitchClass: 4, mode: .major))
        // From an engine without the notes: the key as named.
        let older = StemsResult(folder: "/tmp", files: [:], duration: 60, waveforms: [:], keyScan: scan, tuning: tuning)
        #expect(older.key(at: 30) == named)
    }

    /// Without notes to go by (no profile), the key stays as named.
    @Test func withoutNotesTheKeyStays() {
        let named = MusicalKey(pitchClass: 5, mode: .minor)
        #expect(KeyCheck.key(named, tuning: Tuning(cents: 48), notes: .empty) == named)
    }
}
