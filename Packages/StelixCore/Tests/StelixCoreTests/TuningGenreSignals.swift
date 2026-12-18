// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Accelerate
import Foundation
import Testing

/// Generated songs of many kinds for the tuning bench: each is a short arrangement in a key, every pitch moved by
/// `cents` from A = 440 Hz. Deterministic; nothing recorded.
enum TuningGenre: String, CaseIterable, Sendable, CustomTestStringConvertible {
    /// Struck strings: partials stretched by inharmonicity, as on a real piano.
    case piano
    /// The same piano tuned as pianos are, stretched: bass notes flat and treble notes sharp of the scale, the more the
    /// farther from A4 (a cent at A3, four at A2, two at A5, eight at A6).
    case stretchedPiano
    /// Chords whose notes start 10 cents flat and settle within a few tenths of a second, as plucked and struck strings
    /// often do.
    case settlingChords
    /// A section of bowed strings: three players per note a few cents apart, with vibrato.
    case strings
    /// Power chords through a hard clipper: rich partials and their intermodulation.
    case distortedGuitar
    /// Seven sawtooths per note spread ±15 cents, a common synth sound.
    case supersaw
    /// A synth bass and a kick that sweeps in pitch, little in the middle.
    case electronic
    /// A choir in just intonation: thirds 13.7 cents low, fifths 2 cents high.
    case justChoir
    /// A voice alone, notes up to 18 cents off.
    case aCappella
    /// Chords under loud drums.
    case loudDrums
    /// Chords low-passed, under hiss, with a slow wobble of ±5 cents.
    case loFi
    /// A bass line alone.
    case bassOnly
    /// Chords, but only 5 s of them.
    case shortClip

    var testDescription: String { rawValue }

    /// Cents the reading may be off.
    var tolerance: Double {
        switch self {
        case .aCappella: 10
        case .justChoir, .loudDrums, .loFi, .electronic, .distortedGuitar: 3
        case .stretchedPiano: 0.5
        case .settlingChords: 1.25
        default: 2
        }
    }

    /// A cappella, sung up to 18 cents off the scale, needs more notes than 20 s give to stand out from chance.
    var seconds: Double {
        switch self {
        case .shortClip: 5
        case .aCappella: 60
        default: 20
        }
    }

    func signal(rate: Double, cents: Double, seed: UInt64) -> [Float] {
        let s = TuningGenreSignals(rate: rate, seconds: seconds, cents: cents, seed: seed)
        switch self {
        case .piano: return s.piano()
        case .stretchedPiano: return s.piano(stretched: true)
        case .settlingChords: return s.settlingChords()
        case .strings: return s.strings()
        case .distortedGuitar: return s.distortedGuitar()
        case .supersaw: return s.supersaw()
        case .electronic: return s.electronic()
        case .justChoir: return s.justChoir()
        case .aCappella:
            return TuningTestSignals.detunedVoice(seconds: seconds, rate: rate, cents: cents, spread: 18, seed: seed)
        case .loudDrums: return s.loudDrums()
        case .loFi: return s.loFi()
        case .bassOnly: return s.bassOnly()
        case .shortClip: return TuningTestSignals.chords(seconds: seconds, rate: rate, cents: cents, seed: seed)
        }
    }
}

/// The synthesis behind `TuningGenre`, with Accelerate so the bench stays quick in a debug build.
struct TuningGenreSignals {
    let rate: Double
    let frames: Int
    let cents: Double
    private var random: TuningTestSignals.Random

    init(rate: Double, seconds: Double, cents: Double, seed: UInt64) {
        self.rate = rate
        frames = Int(seconds * rate)
        self.cents = cents
        random = TuningTestSignals.Random(seed: seed &+ 101)
    }

    typealias Partial = (ratio: Double, amplitude: Double)

    static func harmonics(_ count: Int, rolloff: Double = 1) -> [Partial] {
        (1...count).map { (Double($0), 1 / pow(Double($0), rolloff)) }
    }

    func hertz(_ midi: Double, detune: Double = 0) -> Double { TuningTestSignals.hertz(midi: midi, cents: cents + detune) }

    /// Adds a note: `partials` of the pitch `hertz`, with vibrato (`vibrato` cents at `vibratoHertz`), a start `glide`
    /// cents away that fades with the time constant `glideSeconds`, an attack and an exponential decay. Partials above 4 kHz are left out: the reader looks under 1.5 kHz.
    func add(_ out: inout [Double], start: Int, length: Int, hertz: Double, partials: [Partial], level: Double,
             vibrato: Double = 0, vibratoHertz: Double = 5.5, attack: Double = 0.005, decay: Double = 1.5,
             continuousVibrato: Bool = false, glide: Double = 0, glideSeconds: Double = 0.15) {
        let end = min(out.count, start + length)
        guard start < end else { return }
        let n = end - start
        var cycles = [Double](repeating: 0, count: n)
        var envelope = [Double](repeating: 0, count: n)
        var phase = 0.0
        for i in 0..<n {
            let t = Double(i) / rate
            // A continuous wobble (a worn tape) runs on the song's clock, not restarting with each note.
            let clock = continuousVibrato ? Double(start + i) / rate : t
            let f = hertz * pow(2, (vibrato * sin(2 * .pi * vibratoHertz * clock) + glide * exp(-t / glideSeconds)) / 1200)
            phase += f / rate
            cycles[i] = phase
            envelope[i] = min(1, t / attack) * exp(-t * decay) * min(1, Double(n - i) / (0.01 * rate))
        }
        var argument = [Double](repeating: 0, count: n)
        var wave = [Double](repeating: 0, count: n)
        var count = Int32(n)
        for partial in partials where hertz * partial.ratio < 4_000 {
            var scale = 2 * Double.pi * partial.ratio
            vDSP_vsmulD(cycles, 1, &scale, &argument, 1, vDSP_Length(n))
            vvsin(&wave, argument, &count)
            var amplitude = level * partial.amplitude
            vDSP_vsmulD(wave, 1, &amplitude, &wave, 1, vDSP_Length(n))
            vDSP_vmulD(wave, 1, envelope, 1, &wave, 1, vDSP_Length(n))
            out.withUnsafeMutableBufferPointer { buffer in
                vDSP_vaddD(buffer.baseAddress! + start, 1, wave, 1, buffer.baseAddress! + start, 1, vDSP_Length(n))
            }
        }
    }

    private func float(_ samples: [Double]) -> [Float] { samples.map { Float($0) } }

    /// A key and a progression: chord roots as scale degrees, one per `seconds`.
    private mutating func progression(every seconds: Double) -> (tonic: Double, scale: [Double], degrees: [Int]) {
        let tonic = Double(Int(random.next() * 12))
        let scale: [Double] = random.next() < 0.5 ? [0, 2, 4, 5, 7, 9, 11] : [0, 2, 3, 5, 7, 8, 10]
        let count = Int((Double(frames) / rate / seconds).rounded(.up))
        let degrees = (0..<count).map { _ in random.pick([0, 3, 4, 5, 1, 2]) }
        return (tonic, scale, degrees)
    }

    private func midi(_ base: Double, _ p: (tonic: Double, scale: [Double], degrees: [Int]), degree: Int) -> Double {
        base + p.tonic + p.scale[((degree % 7) + 7) % 7] + 12 * Double(Int(floor(Double(degree) / 7)))
    }

    func piano(stretched: Bool = false) -> [Float] {
        var me = self
        let p = me.progression(every: 1)
        var out = [Double](repeating: 0, count: frames)
        let b = 0.0004
        let partials: [Partial] = (1...12).map { n in
            let n = Double(n)
            return (n * sqrt(1 + b * n * n), 1 / n)
        }
        let step = Int(rate / 4)
        for (bar, degree) in p.degrees.enumerated() {
            let start = bar * Int(rate)
            // Left hand: root and fifth; right hand: an arpeggio of the triad.
            for k in [0, 4] {
                let tone = midi(36, p, degree: degree + k)
                add(&out, start: start, length: Int(rate), hertz: hertz(tone, detune: stretched ? Self.stretch(tone) : 0),
                    partials: partials, level: 0.12, decay: 2)
            }
            for i in 0..<4 {
                let tone = midi(60, p, degree: degree + [0, 2, 4, 7][i])
                add(&out, start: start + i * step, length: Int(rate),
                    hertz: hertz(tone, detune: stretched ? Self.stretch(tone) : 0), partials: partials, level: 0.1, decay: 3)
            }
        }
        return float(out)
    }

    /// Cents off the scale of a stretched piano at `midi`: 0 at A4, -1 an octave under, about -4 two octaves under,
    /// +2 an octave over, +8 two over.
    static func stretch(_ midi: Double) -> Double {
        let octaves = (midi - 69) / 12
        return octaves < 0 ? -pow(-octaves, 2.1) : 2 * octaves * octaves
    }

    func settlingChords() -> [Float] {
        var me = self
        let p = me.progression(every: 1)
        var out = [Double](repeating: 0, count: frames)
        let partials = Self.harmonics(8, rolloff: 1.2)
        for (bar, degree) in p.degrees.enumerated() {
            let start = bar * Int(rate)
            add(&out, start: start, length: Int(rate), hertz: hertz(midi(40, p, degree: degree)), partials: partials,
                level: 0.2, decay: 2, glide: -10)
            for k in [0, 2, 4] {
                add(&out, start: start, length: Int(rate), hertz: hertz(midi(60, p, degree: degree + k)),
                    partials: partials, level: 0.1, decay: 2, glide: -10)
            }
        }
        return float(out)
    }

    func strings() -> [Float] {
        var me = self
        let p = me.progression(every: 2)
        var out = [Double](repeating: 0, count: frames)
        let partials = Self.harmonics(10)
        for (bar, degree) in p.degrees.enumerated() {
            for k in [0, 2, 4] {
                for _ in 0..<3 {
                    let detune = (me.random.next() - 0.5) * 12
                    add(&out, start: bar * Int(2 * rate), length: Int(2 * rate),
                        hertz: hertz(midi(48, p, degree: degree + k), detune: detune), partials: partials,
                        level: 0.04, vibrato: 10 + me.random.next() * 10, vibratoHertz: 5 + me.random.next(),
                        attack: 0.15, decay: 0.1)
                }
            }
        }
        return float(out)
    }

    func distortedGuitar() -> [Float] {
        var me = self
        let p = me.progression(every: 0.5)
        var out = [Double](repeating: 0, count: frames)
        let partials = Self.harmonics(6)
        for (bar, degree) in p.degrees.enumerated() {
            let root = midi(40, p, degree: degree)
            for interval in [0.0, 7, 12] {
                add(&out, start: bar * Int(rate / 2), length: Int(rate / 2), hertz: hertz(root + interval),
                    partials: partials, level: 0.3, decay: 0.5)
            }
        }
        // A hard clipper, then back to a sane level.
        return out.map { Float(tanh($0 * 6) * 0.3) }
    }

    func supersaw() -> [Float] {
        var me = self
        let p = me.progression(every: 1)
        var out = [Double](repeating: 0, count: frames)
        let partials = Self.harmonics(16)
        for (bar, degree) in p.degrees.enumerated() {
            for k in [0, 2, 4] {
                for detune in [-15.0, -10, -5, 0, 5, 10, 15] {
                    add(&out, start: bar * Int(rate), length: Int(rate),
                        hertz: hertz(midi(57, p, degree: degree + k), detune: detune), partials: partials,
                        level: 0.015, attack: 0.02, decay: 0.3)
                }
            }
        }
        return float(out)
    }

    func electronic() -> [Float] {
        var me = self
        let p = me.progression(every: 2)
        var out = [Double](repeating: 0, count: frames)
        let bass = Self.harmonics(12)
        let eighth = Int(rate / 4)
        for i in 0..<(frames / eighth) {
            let degree = p.degrees[min(p.degrees.count - 1, i * eighth / Int(2 * rate))]
            add(&out, start: i * eighth, length: eighth, hertz: hertz(midi(33, p, degree: degree)), partials: bass,
                level: 0.25, attack: 0.003, decay: 4)
        }
        // A kick on every beat: a sine sweeping from 150 to 45 Hz in 120 ms.
        for start in stride(from: 0, to: frames, by: Int(rate / 2)) {
            var phase = 0.0
            for i in start..<min(frames, start + Int(0.25 * rate)) {
                let t = Double(i - start) / rate
                phase += (45 + 105 * exp(-t / 0.04)) / rate
                out[i] += 0.6 * sin(2 * .pi * phase) * exp(-t * 18)
            }
        }
        return float(out)
    }

    func justChoir() -> [Float] {
        var me = self
        let p = me.progression(every: 2)
        var out = [Double](repeating: 0, count: frames)
        let partials = Self.harmonics(8, rolloff: 1.5)
        for (bar, degree) in p.degrees.enumerated() {
            let root = hertz(midi(48, p, degree: degree))
            // Major or minor third by the scale, in just ratios.
            let third = p.scale[(degree + 2) % 7] - p.scale[degree % 7]
            let thirdRatio = (third + 12).truncatingRemainder(dividingBy: 12) == 4 ? 5.0 / 4 : 6.0 / 5
            for ratio in [1, thirdRatio, 3.0 / 2, 2] {
                add(&out, start: bar * Int(2 * rate), length: Int(2 * rate), hertz: root * ratio, partials: partials,
                    level: 0.07, vibrato: 8, vibratoHertz: 5 + me.random.next(), attack: 0.1, decay: 0.2)
            }
        }
        return float(out)
    }

    func loudDrums() -> [Float] {
        let music = TuningTestSignals.chords(seconds: Double(frames) / rate, rate: rate, cents: cents, seed: 31)
        let drums = TuningTestSignals.clicks(seconds: Double(frames) / rate, rate: rate)
        var me = self
        let kick = me.electronicKicks()
        return (0..<frames).map { music[$0] + 2.5 * drums[$0] + kick[$0] }
    }

    private mutating func electronicKicks() -> [Float] {
        var out = [Float](repeating: 0, count: frames)
        for start in stride(from: 0, to: frames, by: Int(rate / 2)) {
            var phase = 0.0
            for i in start..<min(frames, start + Int(0.25 * rate)) {
                let t = Double(i - start) / rate
                phase += (45 + 105 * exp(-t / 0.04)) / rate
                out[i] = Float(0.8 * sin(2 * .pi * phase) * exp(-t * 18))
            }
        }
        return out
    }

    func loFi() -> [Float] {
        var me = self
        let p = me.progression(every: 1)
        var out = [Double](repeating: 0, count: frames)
        let partials = Self.harmonics(8)
        for (bar, degree) in p.degrees.enumerated() {
            for k in [0, 2, 4] {
                // The wobble of a worn tape or record: ±5 cents at 0.5 Hz, the same on every note.
                add(&out, start: bar * Int(rate), length: Int(rate), hertz: hertz(midi(55, p, degree: degree + k)),
                    partials: partials, level: 0.12, vibrato: 5, vibratoHertz: 0.5, decay: 1, continuousVibrato: true)
            }
        }
        // One-pole low-pass at about 2.5 kHz, then hiss at about -20 dB.
        let a = exp(-2 * Double.pi * 2_500 / rate)
        var state = 0.0
        return out.map { sample in
            state = (1 - a) * sample + a * state
            return Float(state + (me.random.next() - 0.5) * 0.06)
        }
    }

    func bassOnly() -> [Float] {
        var me = self
        let p = me.progression(every: 1)
        var out = [Double](repeating: 0, count: frames)
        let partials = Self.harmonics(10, rolloff: 1.2)
        let quarter = Int(rate / 2)
        for i in 0..<(frames / quarter) {
            let degree = p.degrees[min(p.degrees.count - 1, i * quarter / Int(rate))] + me.random.pick([0, 0, 4, 2])
            add(&out, start: i * quarter, length: quarter, hertz: hertz(midi(40, p, degree: degree)),
                partials: partials, level: 0.3, attack: 0.01, decay: 2)
        }
        return float(out)
    }
}

/// Generated audio with no tuning at all: what the reader must refuse.
extension TuningGenreSignals {
    /// `voices` lines of harmonic notes at pitches drawn anywhere, off any scale, 0.3-1.2 s each.
    func offScale(voices: Int) -> [Float] {
        var me = self
        var out = [Double](repeating: 0, count: frames)
        for _ in 0..<voices {
            var start = 0
            while start < frames {
                let length = Int((0.3 + 0.9 * me.random.next()) * rate)
                let midi = 45 + 30 * me.random.next()
                add(&out, start: start, length: length, hertz: 440 * pow(2, (midi - 69) / 12),
                    partials: Self.harmonics(8), level: 0.2 / Double(voices), decay: 0.8)
                start += length
            }
        }
        return out.map { Float($0) }
    }

    /// Speech-like syllables: a voice whose pitch glides 1-4 semitones up or down over 0.15-0.4 s, with short gaps.
    func syllables() -> [Float] {
        var me = self
        var out = [Double](repeating: 0, count: frames)
        var start = 0
        while start < frames {
            let length = min(frames - start, Int((0.15 + 0.25 * me.random.next()) * rate))
            let from = 110 * pow(2, me.random.next())
            let span = (1 + 3 * me.random.next()) * (me.random.next() < 0.5 ? -1 : 1)
            var phase = 0.0
            for i in 0..<length {
                let t = Double(i) / Double(length)
                phase += from * pow(2, span * t / 12) / rate
                let envelope = sin(.pi * t)
                for h in 1...8 { out[start + i] += 0.1 / Double(h) * envelope * sin(2 * .pi * Double(h) * phase) }
            }
            start += length + Int((0.05 + 0.2 * me.random.next()) * rate)
        }
        return out.map { Float($0) }
    }
}
