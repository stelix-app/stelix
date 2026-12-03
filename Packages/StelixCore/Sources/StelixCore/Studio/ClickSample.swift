// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// A sound of the user's made ready to be a click: mono, its attack at the first sample, its peak at 1, no longer
/// than `maxSeconds`. What comes before the hit (silence, noise, a weaker sound) is gone, so the hit falls on the beat.
public struct ClickSample: Sendable, Equatable {
    public static let sampleRate = 44_100.0
    /// A longer file is refused without decoding it: room for a click with silence before it, not for a song.
    public static let maxFileSeconds = 3.0
    /// What is used of the sound, from its attack.
    public static let maxSeconds = 0.3
    static let minSeconds = 0.005
    /// Below this peak the file has no sound.
    static let silentPeak: Float = 0.001
    /// The first sample this close to the file's peak (−12 dB) belongs to the hit; the attack is looked for backwards
    /// from it, at most `lookBack`, where the sound goes under −40 dB of the peak or into the noise before it. A
    /// threshold from the start of the file would take noise for the sound, and a slow sound would be late.
    static let strong: Float = 0.25
    static let floor: Float = 0.01
    static let lookBack = 0.02
    /// The noise before the hit is its loudest samples millisecond by millisecond, their median; the sound is above it by this factor.
    static let aboveNoise: Float = 2
    static let window = Int(sampleRate / 1000)
    static let fadeOutSeconds = 0.01
    /// Only where the attack is cut into a sound that swells.
    static let fadeInSeconds = 0.002
    /// The tail under −60 dB of the peak, or in the noise, is silence.
    static let tail: Float = 0.001

    public enum Problem: Error, Sendable, Equatable {
        case unreadable, tooLong, silent, tooShort, notSaved
    }

    public struct Prepared: Sendable, Equatable {
        public let sample: ClickSample
        /// The sound went on past `maxSeconds`.
        public let cut: Bool
    }

    public let samples: [Float]

    public static func read(_ url: URL) throws(Problem) -> Prepared {
        let planar: [Float]
        do {
            // The encoders pad a compressed file by a few hundredths.
            planar = try AudioFileLoader.load(url, sampleRate: sampleRate, maxSeconds: maxFileSeconds + 0.1).planarStereo
        } catch {
            throw error.message == .tooLong ? .tooLong : .unreadable
        }
        return try prepare(planarStereo: planar)
    }

    static func prepare(planarStereo: [Float]) throws(Problem) -> Prepared {
        guard planarStereo.allSatisfy(\.isFinite) else { throw .silent }
        let mono = mix(planarStereo)
        let peak = loudest(mono[...])
        guard peak >= silentPeak, let hit = mono.firstIndex(where: { abs($0) >= strong * peak }) else { throw .silent }

        let earliest = max(0, hit - Int(lookBack * sampleRate))
        let noise = noiseLevel(mono[..<earliest])
        let quiet = max(floor * peak, aboveNoise * noise)
        // Back, a millisecond at a time, while there is sound; then its first sample there.
        var from = hit
        while from > earliest, loudest(mono[max(earliest, from - window)..<from]) > quiet { from = max(earliest, from - window) }
        let start = from == hit ? hit : mono[from...hit].firstIndex { abs($0) > quiet } ?? hit
        let swells = start <= earliest && start > 0

        let limit = min(mono.count, start + Int(maxSeconds * sampleRate))
        let cut = mono[limit...].contains { abs($0) > quiet }
        let ending = max(tail * peak, aboveNoise * noise)
        let end = (mono[start..<limit].lastIndex { abs($0) > ending } ?? start) + 1
        guard Double(end - start) >= minSeconds * sampleRate else { throw .tooShort }

        var samples = mono[start..<end].map { $0 / peak }
        if swells { fade(&samples, frames: Int(fadeInSeconds * sampleRate), atStart: true) }
        // Not over a short sound's attack.
        fade(&samples, frames: min(Int(fadeOutSeconds * sampleRate), samples.count / 4), atStart: false)
        // The peak of the part used: the file's may be past it.
        let used = loudest(samples[...])
        guard used > 0 else { throw .silent }
        return Prepared(sample: ClickSample(samples: samples.map { $0 / used }), cut: cut)
    }

    /// The sum of the channels; the louder one alone if they cancel out.
    private static func mix(_ planar: [Float]) -> [Float] {
        let frames = planar.count / 2
        let left = planar[..<frames], right = planar[frames..<(frames * 2)]
        let sum = zip(left, right).map { ($0 + $1) / 2 }
        let louder = loudest(left) >= loudest(right) ? left : right
        return loudest(sum[...]) < loudest(louder) / 4 ? Array(louder) : sum
    }

    private static func loudest(_ samples: ArraySlice<Float>) -> Float {
        samples.reduce(0) { max($0, abs($1)) }
    }

    private static func noiseLevel(_ before: ArraySlice<Float>) -> Float {
        let levels = stride(from: before.startIndex, to: before.endIndex - window + 1, by: window)
            .map { loudest(before[$0..<($0 + window)]) }.sorted()
        return levels.isEmpty ? 0 : levels[levels.count / 2]
    }

    private static func fade(_ samples: inout [Float], frames: Int, atStart: Bool) {
        let frames = min(frames, samples.count)
        for i in 0..<frames {
            let gain = Float(i) / Float(frames)
            samples[atStart ? i : samples.count - 1 - i] *= gain
        }
    }
}
