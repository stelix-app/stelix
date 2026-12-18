// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
@testable import StelixCore

/// Generated mono music for the tuning reader: deterministic, nothing recorded. Every pitch is moved by `cents`
/// from A = 440 Hz.
enum TuningTestSignals {
    /// A small linear congruential generator: the same signal at every run.
    struct Random {
        private var state: UInt64
        init(seed: UInt64) {
            state = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        }
        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 40) / Double(1 << 24)
        }
        mutating func pick<T>(_ values: [T]) -> T { values[min(values.count - 1, Int(next() * Double(values.count)))] }
        /// Standard normal, Box-Muller.
        mutating func gauss() -> Double { sqrt(-2 * log(max(1e-9, next()))) * cos(2 * .pi * next()) }
    }

    static func hertz(midi: Double, cents: Double) -> Double { 440 * pow(2, (midi - 69 + cents / 100) / 12) }

    /// Adds a harmonic tone (`harmonics` partials at 1/h) with a short attack and an exponential decay.
    private static func addTone(_ out: inout [Float], from start: Int, frames: Int, hertz: Double, rate: Double,
                                level: Double, harmonics: Int = 6) {
        let end = min(out.count, start + frames)
        guard start < end else { return }
        let step = 2 * Double.pi * hertz / rate
        for h in 1...harmonics where hertz * Double(h) < rate / 2 {
            let amplitude = level / Double(h)
            let hStep = step * Double(h)
            for i in start..<end {
                let t = Double(i - start) / rate
                let envelope = min(1, t * 200) * exp(-t * 1.5)
                out[i] += Float(amplitude * envelope * sin(hStep * Double(i - start)))
            }
        }
    }

    /// Triads and a bass note from a major or minor scale, a new chord every half second.
    static func chords(seconds: Double, rate: Double, cents: Double, seed: UInt64 = 1) -> [Float] {
        var random = Random(seed: seed)
        let frames = Int(seconds * rate)
        var out = [Float](repeating: 0, count: frames)
        let tonic = Double(Int(random.next() * 12))
        let scale: [Double] = random.next() < 0.5 ? [0, 2, 4, 5, 7, 9, 11] : [0, 2, 3, 5, 7, 8, 10]
        let chordFrames = Int(0.5 * rate)
        var start = 0
        while start < frames {
            let degree = Int(random.next() * 7)
            for k in [0, 2, 4] {
                let index = degree + k
                let midi = 48 + tonic + scale[index % 7] + 12 * Double(index / 7)
                addTone(&out, from: start, frames: chordFrames, hertz: hertz(midi: midi, cents: cents), rate: rate,
                        level: 0.12)
            }
            addTone(&out, from: start, frames: chordFrames, hertz: hertz(midi: 36 + tonic + scale[degree], cents: cents),
                    rate: rate, level: 0.15)
            start += chordFrames
        }
        return out
    }

    /// A sung line over no accompaniment: notes of 0.15-0.65 s, glides, vibrato up to 45 cents, and each note off by a
    /// normal error of `spread` cents.
    static func detunedVoice(seconds: Double, rate: Double, cents: Double, spread: Double, seed: UInt64 = 2,
                             level: Double = 0.2) -> [Float] {
        var random = Random(seed: seed)
        let frames = Int(seconds * rate)
        var out = [Float](repeating: 0, count: frames)
        var phase = 0.0
        var current = 220.0
        var i = 0
        while i < frames {
            let length = Int(rate * (0.15 + random.next() * 0.5))
            let midi = 57 + Double(Int(random.next() * 14))
            let target = hertz(midi: midi + random.gauss() * spread / 100, cents: cents)
            let depth = random.next() * 45, speed = 5 + random.next()
            for k in 0..<length where i + k < frames {
                current += (target - current) * 0.0006
                let t = Double(k) / rate
                let f = current * pow(2, depth * min(1, t * 4) * sin(2 * .pi * speed * t) / 1200)
                phase += f / rate
                if phase > 1 { phase -= 1 }
                var value = 0.0
                for h in 1...10 { value += sin(2 * .pi * phase * Double(h)) / Double(h) }
                let envelope = min(1, t * 30) * min(1, Double(length - k) / 2000)
                out[i + k] += Float(value * level * envelope)
            }
            i += length + Int(random.next() * 4000)
        }
        return out
    }

    static func noise(seconds: Double, rate: Double, seed: UInt64 = 3) -> [Float] {
        var random = Random(seed: seed)
        return (0..<Int(seconds * rate)).map { _ in Float(random.next() - 0.5) * 0.3 }
    }

    /// Drum-like hits every quarter second: short bursts of noise that die in 30 ms.
    static func clicks(seconds: Double, rate: Double, seed: UInt64 = 4) -> [Float] {
        var random = Random(seed: seed)
        let frames = Int(seconds * rate)
        var out = [Float](repeating: 0, count: frames)
        let every = Int(0.25 * rate)
        for start in stride(from: 0, to: frames, by: every) {
            for i in start..<min(frames, start + Int(0.03 * rate)) {
                let t = Double(i - start) / rate
                out[i] = Float((random.next() - 0.5) * exp(-t * 120))
            }
        }
        return out
    }

    /// Distance on the circle of 100 cents.
    static func error(_ found: Double, _ expected: Double) -> Double {
        abs(Tuning(cents: found - expected).cents)
    }
}
