// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Accelerate
import Foundation

/// How many eighths one of Apple's beats is, in a track the user says is in 9/8: Apple gives the beats, not the note
/// they are, so its beat may be an eighth, a quarter or a dotted quarter, at any tempo. The audio tells: where the
/// onsets fall between two beats (halves or thirds), and whether they come back every three and every nine eighths
/// rather than one more or one less.
///
/// The evidence is measured on the beats themselves, so it follows a track that speeds up. `evidence` is what is
/// measured, `eighths` the answer.
public enum BeatSubdivision {
    /// Each beat is read at this many points: a multiple of 2 and of 3.
    static let parts = 12
    /// Fewer beats than this say nothing.
    static let minimumBeats = 8
    /// The shortest eighth and the longest dotted quarter anyone counts, in seconds.
    static let eighthRange = 0.1...(2.0 / 3)

    /// What the onsets say, for one, two and three eighths to the beat.
    struct Evidence: Equatable {
        /// The onsets at each of the beat's `parts`, against the average of them.
        var fold: [Double]
        /// For 1, 2 and 3 eighths to the beat: how much more the onsets come back after three eighths than after two
        /// or four, and after nine than after eight or ten.
        var threes: [Double]
        var nines: [Double]
        var beatSeconds: Double

        var half: Double { fold[parts / 2] }
        var third: Double { (fold[parts / 3] + fold[2 * parts / 3]) / 2 }

        /// What `weights` weigh: the half, the stronger and the weaker of the two thirds (a dotted figure has only
        /// one), the quarters less the sixths, then the periods.
        var measures: [Double] {
            let thirds = [fold[parts / 3], fold[2 * parts / 3]]
            return [half, thirds.max()!, thirds.min()!, fold[3] + fold[9] - fold[2] - fold[10]] + threes + nines
        }
    }

    // MARK: - Evidence

    /// `beats`: seconds from the first of `mono`. `nil` without sound or with too few beats in it.
    static func evidence(mono: [Float], rate: Double, beats: [Double]) -> Evidence? {
        guard let flux = OnsetFlux(mono: mono, rate: rate) else { return nil }
        let duration = Double(mono.count) / rate
        let beats = beats.filter { $0.isFinite && $0 >= 0 && $0 <= duration }.sorted()
        guard beats.count >= minimumBeats else { return nil }
        let gaps = zip(beats, beats.dropFirst()).map { $1 - $0 }
        let beat = gaps.sorted()[gaps.count / 2]
        guard beat > 0 else { return nil }
        // The onsets at each of the points, with some room for the beats not being exactly on them.
        let room = min(0.03, beat / Double(parts) / 2)
        let points = zip(beats, beats.dropFirst()).flatMap { a, b in
            (0..<parts).map { flux.peak(around: a + (b - a) * Double($0) / Double(parts), within: room) }
        }
        let mean = points.reduce(0, +) / Double(points.count)
        guard mean > 0 else { return nil }
        var fold = [Double](repeating: 0, count: parts)
        for (index, value) in points.enumerated() { fold[index % parts] += value }
        let average = fold.reduce(0, +) / Double(parts)
        fold = fold.map { $0 / average }
        let centred = points.map { $0 - mean }
        let variance = centred.reduce(0) { $0 + $1 * $1 } / Double(centred.count) + 1e-9
        func back(_ lag: Int) -> Double {
            let count = centred.count - lag
            guard count > 3 * parts else { return 0 }
            var sum = 0.0
            for index in 0..<count { sum += centred[index] * centred[index + lag] }
            return sum / Double(count) / variance
        }
        let eighth = [1, 2, 3].map { parts / $0 }
        return Evidence(fold: fold,
                        threes: eighth.map { back(3 * $0) - (back(2 * $0) + back(4 * $0)) / 2 },
                        nines: eighth.map { back(9 * $0) - (back(8 * $0) + back(10 * $0)) / 2 },
                        beatSeconds: beat)
    }

    /// Which of 1, 2 and 3 eighths to a beat of this length can be counted (`eighthRange`).
    static func readings(beatSeconds: Double) -> [Int] {
        [1, 2, 3].filter { eighthRange.contains(beatSeconds / Double($0)) }
    }

    // MARK: - The answer

    /// Below this nothing is likelier than all the rest together: no answer.
    static let minimumProbability = 0.5

    /// Between the strongest and the weakest point of the beat, less than this is no rhythm to read: noise alone gives
    /// up to 0.6, a track with onsets to hear more than this.
    static let minimumContrast = 1.25

    /// How much each of `Evidence.measures` speaks for 1, 2 and 3 eighths, and where it starts: a logistic regression
    /// learnt on 9/8 tracks made with General MIDI instruments (ten styles, each judged by what the other nine teach),
    /// every reading of Apple's beat weighing the same. No tempo among them.
    static let weights: [(measures: [Double], start: Double)] = [
        ([-0.5345, -3.6648, -3.5776, -1.1596, 1.7698, -0.0858, 0.8868, 2.2376, -2.6370, -1.6249], 6.0432),
        ([1.8358, 1.0332, 2.6026, 0.4286, -3.0628, 2.6436, -1.8396, -0.5198, 6.2429, 0.0434], -2.3342),
        ([-1.3013, 2.6316, 0.9750, 0.7310, 1.2931, -2.5577, 0.9528, -1.7178, -3.6058, 1.5815], -3.7090)
    ]

    /// How many eighths a beat is in a track in 9/8: 1, 2 or 3; `nil` where the audio does not say. `beats`: seconds
    /// from the first of `mono`.
    public static func eighths(mono: [Float], rate: Double, beats: [Double]) -> Int? {
        evidence(mono: mono, rate: rate, beats: beats).flatMap(eighths)
    }

    static func eighths(_ evidence: Evidence) -> Int? {
        let readings = readings(beatSeconds: evidence.beatSeconds)
        guard !readings.isEmpty, evidence.fold.max()! - evidence.fold.min()! >= minimumContrast else { return nil }
        let scores = readings.map { reading in
            let weight = weights[reading - 1]
            return zip(weight.measures, evidence.measures).reduce(weight.start) { $0 + $1.0 * $1.1 }
        }
        let top = scores.max()!
        let total = scores.reduce(0) { $0 + exp($1 - top) }
        guard 1 / total >= minimumProbability else { return nil }
        return readings[scores.firstIndex(of: top)!]
    }

    // MARK: - Where the beat changes note

    /// A stretch of fewer beats than this is no change of note.
    static let shortestStretch = 12
    /// The beats around one whose median length is taken for its own.
    static let beatsAround = 3
    static let noteRatios = [1.0 / 3, 1.0 / 2, 2.0 / 3, 1, 3.0 / 2, 2, 3]
    static let noteTolerance = 0.06

    /// How many eighths each beat is, one value for each gap of `beats` (sorted, in seconds), in a track where the usual
    /// one is `usual`: the eighth keeps its length, so where Apple's beat is two thirds, half as long again, double…
    /// the usual one for a while (it took another note for it), that many times the eighths are in it. `usual` where that
    /// is no whole number of 1 to 3.
    static func eighths(beats: [Double], usual: Int) -> [Int] {
        let gaps = zip(beats, beats.dropFirst()).map { $1 - $0 }
        guard !gaps.isEmpty else { return [] }
        func median(_ values: some Collection<Double>) -> Double { values.sorted()[values.count / 2] }
        let period = median(gaps)
        guard period > 0 else { return gaps.map { _ in usual } }
        var ratios: [Double] = []
        for index in gaps.indices {
            let around = gaps[max(0, index - beatsAround)..<min(gaps.count, index + beatsAround + 1)]
            let ratio = median(around) / period
            ratios.append(noteRatios.first { abs(ratio / $0 - 1) < noteTolerance } ?? ratios.last ?? 1)
        }
        var start = 0
        while start < ratios.count {
            let end = ratios[start...].firstIndex { $0 != ratios[start] } ?? ratios.count
            if end - start < shortestStretch {
                for index in start..<end { ratios[index] = 1 }
            }
            start = end
        }
        return ratios.map { ratio in
            let eighths = Double(usual) * ratio
            return abs(eighths - eighths.rounded()) < 1e-6 && (1...3).contains(eighths.rounded()) ? Int(eighths.rounded()) : usual
        }
    }
}

/// The onsets of some audio: how much the spectrum grows, band by band, every few milliseconds, against what it does
/// around there.
struct OnsetFlux {
    static let hopSeconds = 0.005
    static let windowSeconds = 0.046
    static let bands = 24
    static let bandRange = 40.0...9_000
    /// How many hops back the growth is measured from.
    static let growthHops = 3
    static let aroundSeconds = 2.0
    /// The sound of an average passage, below which the growth is noise.
    static let level = 0.1
    static let floor: Float = 4e-11
    static let ceiling = 6.0

    private let values: [Double]
    private let hop: Double
    /// Seconds of the first value.
    private let origin: Double

    /// `nil` for silence or less than a second.
    init?(mono: [Float], rate: Double) {
        guard rate > 0, Double(mono.count) >= rate else { return nil }
        var power: Float = 0
        vDSP_measqv(mono, 1, &power, vDSP_Length(mono.count))
        guard power > 1e-12 else { return nil }
        let gain = Float(Self.level) / power.squareRoot()
        let order = Int(log2(Self.windowSeconds * rate).rounded())
        let size = 1 << order
        let half = size / 2
        let step = max(1, Int((Self.hopSeconds * rate).rounded()))
        guard mono.count > size, let setup = vDSP_create_fftsetup(vDSP_Length(order), FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        // vDSP's real transform comes out doubled.
        let scale = 1 / (2 * window.reduce(0, +))
        let edges = (0...Self.bands).map {
            Self.bandRange.lowerBound * pow(Self.bandRange.upperBound / Self.bandRange.lowerBound, Double($0) / Double(Self.bands))
        }
        let ranges = zip(edges, edges.dropFirst()).map { low, high -> Range<Int> in
            let first = Int((low * Double(size) / rate).rounded(.up))
            let last = Int((high * Double(size) / rate).rounded(.up))
            return min(first, half)..<min(max(first, last), half)
        }.filter { !$0.isEmpty }
        let frames = (mono.count - size) / step
        guard frames > Self.growthHops, !ranges.isEmpty else { return nil }
        var levels = [Float](repeating: 0, count: frames * ranges.count)
        var segment = [Float](repeating: 0, count: size)
        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        var powers = [Float](repeating: 0, count: half)
        for frame in 0..<frames {
            mono.withUnsafeBufferPointer { source in
                vDSP_vmul(source.baseAddress! + frame * step, 1, window, 1, &segment, 1, vDSP_Length(size))
            }
            var factor = gain * scale
            vDSP_vsmul(segment, 1, &factor, &segment, 1, vDSP_Length(size))
            real.withUnsafeMutableBufferPointer { re in
                imaginary.withUnsafeMutableBufferPointer { im in
                    var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                    segment.withUnsafeBytes {
                        vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                    }
                    vDSP_fft_zrip(setup, &split, 1, vDSP_Length(order), FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &powers, 1, vDSP_Length(half))
                }
            }
            for (band, range) in ranges.enumerated() {
                var mean: Float = 0
                powers.withUnsafeBufferPointer {
                    vDSP_meanv($0.baseAddress! + range.lowerBound, 1, &mean, vDSP_Length(range.count))
                }
                levels[frame * ranges.count + band] = log(mean + Self.floor)
            }
        }
        var growth = [Double](repeating: 0, count: frames)
        for frame in Self.growthHops..<frames {
            var sum: Float = 0
            let now = frame * ranges.count
            let before = (frame - Self.growthHops) * ranges.count
            for band in 0..<ranges.count { sum += max(0, levels[now + band] - levels[before + band]) }
            growth[frame] = Double(sum) / Double(ranges.count)
        }
        let average = growth.reduce(0, +) / Double(frames)
        guard average > 0 else { return nil }
        // Against the growth around it, so a soft passage counts as a loud one.
        var total = [0.0]
        for value in growth { total.append(total.last! + value) }
        let reach = max(1, Int((Self.aroundSeconds / 2 / Self.hopSeconds).rounded()))
        values = growth.indices.map { index in
            let low = max(0, index - reach), high = min(frames, index + reach)
            let around = (total[high] - total[low]) / Double(2 * reach)
            return min(Self.ceiling, max(0, growth[index] - around) / (around + 0.05 * average))
        }
        hop = Double(step) / rate
        origin = (Double(size) / 2 + Double(Self.growthHops) / 2 * Double(step)) / rate
    }

    /// The strongest onset within `room` seconds of `time`; 0 outside the audio.
    func peak(around time: Double, within room: Double) -> Double {
        let centre = Int(((time - origin) / hop).rounded())
        guard centre >= 0, centre < values.count else { return 0 }
        let reach = max(2, Int(room / hop))
        return values[max(0, centre - reach)...min(values.count - 1, centre + reach)].max() ?? 0
    }
}
