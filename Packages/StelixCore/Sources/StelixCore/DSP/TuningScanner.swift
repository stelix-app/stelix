// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Accelerate
import AVFoundation
import Foundation

/// What the spectrum says about the tuning: the offset from A = 440 in (-50, 50] cents, how much of the weight lies
/// near it, how many stable peaks it comes from, how closely all of them agree on the circle of a semitone, and how
/// many notes they belong to.
public struct TuningReading: Sendable, Equatable {
    public let cents: Double
    public let confidence: Double
    public let peaks: Int
    /// The length of the peaks' weighted mean on the circle of a semitone: 1 when every peak sits on the same cent, near
    /// 1/sqrt(notes) for pitches drawn anywhere.
    public let concentration: Double
    /// Notes begun: held peaks that no held peak of the frame before continues (within half a semitone), an octave
    /// of another counted once. The peaks of one note agree by themselves: only notes are independent evidence.
    public let noteCount: Int
    /// The pitch classes of the peaks on the reading's own grid of semitones: what `KeyCheck` weighs a key against.
    public let notes: PitchClassProfile

    public init(cents: Double, confidence: Double, peaks: Int, concentration: Double = 0, noteCount: Int = 0,
                notes: PitchClassProfile = .empty) {
        self.cents = cents
        self.confidence = confidence
        self.peaks = peaks
        self.concentration = concentration
        self.noteCount = noteCount
        self.notes = notes
    }

    public static let none = TuningReading(cents: 0, confidence: 0, peaks: 0)

    /// The Rayleigh statistic of the notes on the circle: for pitches drawn anywhere it passes z with a chance of
    /// about e^-z.
    public var agreement: Double { Double(noteCount) * concentration * concentration }

    /// `nil` under `TuningScanner.minimumPeaks`, `minimumConfidence` or `minimumAgreement`.
    public var tuning: Tuning? {
        guard peaks >= TuningScanner.minimumPeaks, confidence >= TuningScanner.minimumConfidence,
              agreement >= TuningScanner.minimumAgreement else { return nil }
        return Tuning(cents: cents)
    }
}

/// Reads a song's tuning from mono audio, given in blocks of any length. Each frame of `fftSize(rate:)`, every half of
/// it, gives its spectral peaks in `band`, less the partials that are not octaves of a lower peak; a peak that the frame
/// before also had, within `stableCents`, is a held note and counts, at its pitch in the later frame. Each counts by its
/// loudness and by how near it lies to A4 (`registerWeight(hertz:)`). Their cents modulo a semitone go in a histogram
/// smoothed on the circle, and the tuning is the weighted mean near its maximum: notes played together agree on it. Two
/// exceptions. A detuned unison shows two maxima, its outer voices, and the tuning is halfway. A single voice or line,
/// one note at a time, has no notes to agree: the tuning is the mean of all of them. Equal temperament is assumed:
/// every note of a song tuned to A = 432 sits 31.8 cents under 440, whatever its name. Not real-time safe: it
/// allocates as the peaks grow. Not thread-safe.
public final class TuningScanner {
    /// Points of a frame at `rate`: a window of at least 0.34 s whatever the rate (16 384 at 44.1 and 48 kHz, 32 768
    /// at 88.2 and 96 kHz), so a bin stays under 3 Hz, as the thresholds here were set on. Frames overlap by half.
    public static func fftSize(rate: Double) -> Int {
        var points = 16_384
        while Double(points) / rate < 0.34 { points *= 2 }
        return points
    }
    /// Hz: under it the bins are too wide for a cent, over it the partials of real instruments drift from the scale.
    public static let band: ClosedRange<Double> = 80...1_500
    /// Under this many stable peaks there is no tuning. Generated noise and drums give 0-4, a voice alone over 30
    /// in 20 s.
    public static let minimumPeaks = 20
    /// Under this share of the weight near the reading there is no tuning. A voice alone, sung up to 18 cents off,
    /// gives 0.27 at worst.
    public static let minimumConfidence = 0.25
    /// Under this agreement the notes could sit anywhere: pitches drawn at random pass it about once in 8 000 readings
    /// (e^-9). A song in one tuning passes it within a few seconds; a voice alone sung far from the scale only over a
    /// longer stretch, as its notes add up.
    public static let minimumAgreement = 9.0

    static let stableCents = 8.0
    static let sigma = 5.0
    static let nearCents = 12.0
    /// The second maximum of a detuned unison holds at least this share of the first: in generated supersaws it can
    /// be under half. Songs in one tuning have no second maximum 20-40 cents away.
    static let stackShare = 0.35
    /// Frames with sound where every held peak is a partial of the lowest. A voice or a bass alone gives 1, any
    /// accompaniment 0.7 at most.
    static let monophonicShare = 0.9

    private struct Peak {
        var cents: Double
        var weight: Double
        var hertz: Double
    }

    private let rate: Double
    private let fftSize: Int
    private var hop: Int { fftSize / 2 }
    private let setup: vDSP_DFT_Setup
    private var window: [Float]
    private var windowed: [Float]
    private var real: [Float]
    private var imaginary: [Float]
    private var outReal: [Float]
    private var outImaginary: [Float]
    private var power: [Float]
    private let lowBin: Int
    private let highBin: Int
    /// Samples not yet in a frame.
    private var pending: [Float] = []
    private var previous: [Peak] = []
    private var stable: [Peak] = []
    private var soundingFrames = 0
    private var monophonicFrames = 0
    private var previousHeld: [Peak] = []
    private var notes = 0

    public init(rate: Double) {
        self.rate = rate
        fftSize = Self.fftSize(rate: rate)
        let n = fftSize, half = n / 2
        guard let setup = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(n), .FORWARD) else {
            preconditionFailure("vDSP cannot set up a DFT of \(n) points")
        }
        self.setup = setup
        window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_DENORM))
        windowed = [Float](repeating: 0, count: n)
        real = [Float](repeating: 0, count: half)
        imaginary = real
        outReal = real
        outImaginary = real
        power = real
        // The prominence test reaches 12 bins each side.
        lowBin = max(13, Int(Self.band.lowerBound * Double(n) / rate))
        highBin = min(half - 13, Int(Self.band.upperBound * Double(n) / rate))
    }

    deinit {
        vDSP_DFT_DestroySetup(setup)
    }

    public func append(_ mono: UnsafeBufferPointer<Float>) {
        pending.append(contentsOf: mono)
        var start = 0
        while pending.count - start >= fftSize {
            frame(at: start)
            start += hop
        }
        if start > 0 { pending.removeFirst(start) }
    }

    public var reading: TuningReading {
        let monophonic = soundingFrames > 0 && Double(monophonicFrames) >= Self.monophonicShare * Double(soundingFrames)
        let r = Self.estimate(stable, monophonic: monophonic)
        var weights = [Double](repeating: 0, count: 12)
        for peak in stable {
            // Semitones from A on the reading's grid; A is pitch class 9.
            let step = Int(((peak.cents - r.cents) / 100).rounded())
            weights[((step + 9) % 12 + 12) % 12] += peak.weight
        }
        return TuningReading(cents: r.cents, confidence: r.confidence, peaks: r.peaks, concentration: r.concentration,
                             noteCount: notes, notes: stable.isEmpty ? .empty : PitchClassProfile(weights: weights))
    }

    private static func estimate(_ stable: [Peak], monophonic: Bool) -> TuningReading {
        guard !stable.isEmpty else { return .none }
        let all = stable.reduce(0) { $0 + $1.weight }
        var x = 0.0, y = 0.0
        for peak in stable {
            x += peak.weight * cos(2 * .pi * peak.cents / 100)
            y += peak.weight * sin(2 * .pi * peak.cents / 100)
        }
        let concentration = (x * x + y * y).squareRoot() / all
        if monophonic {
            let center = Self.wrap(atan2(y, x) / (2 * .pi) * 100)
            return TuningReading(cents: center, confidence: mean(of: stable, around: center, within: nearCents).weight / all,
                                 peaks: stable.count, concentration: concentration)
        }
        var histogram = [Double](repeating: 0, count: 100)
        for peak in stable {
            histogram[min(99, max(0, Int(Self.wrap(peak.cents) + 50)))] += peak.weight
        }
        let reach = Int(3 * Self.sigma)
        let kernel = (-reach...reach).map { exp(-0.5 * pow(Double($0) / Self.sigma, 2)) }
        let smooth = (0..<100).map { i in
            (-reach...reach).reduce(0.0) { $0 + histogram[(i + $1 + 100) % 100] * kernel[$1 + reach] }
        }
        let best = smooth.indices.max { smooth[$0] < smooth[$1] } ?? 0
        // Bin `i` holds (i - 50, i - 49]: its middle.
        let center = Double(best) - 49.5
        if let other = stackPartner(of: best, in: smooth) {
            let gap = Self.wrap(Double(other - best))
            let half = min(Self.nearCents, abs(gap) / 2)
            let a = mean(of: stable, around: center, within: half)
            let b = mean(of: stable, around: center + gap, within: half)
            return TuningReading(cents: Self.wrap(a.cents + Self.wrap(b.cents - a.cents) / 2),
                                 confidence: (a.weight + b.weight) / all, peaks: stable.count, concentration: concentration)
        }
        let near = mean(of: stable, around: center, within: Self.nearCents)
        return TuningReading(cents: near.cents, confidence: near.weight / all, peaks: stable.count,
                             concentration: concentration)
    }

    /// The weighted mean of the peaks within `within` cents of `center`, on the circle, and their weight.
    private static func mean(of stable: [Peak], around center: Double, within: Double) -> (cents: Double, weight: Double) {
        var sum = 0.0, weight = 0.0
        for peak in stable {
            let distance = Self.wrap(peak.cents - center)
            guard abs(distance) <= within else { continue }
            sum += distance * peak.weight
            weight += peak.weight
        }
        return (Self.wrap(center + sum / max(weight, 1e-12)), weight)
    }

    /// The bin of a second maximum of `smooth` that, with `best`, looks like the outer voices of a detuned unison
    /// (supersaw, chorus, musette): 20-40 cents away, at least `stackShare` of the higher, with a valley under half of
    /// it between them. One song in one tuning has no such pair.
    private static func stackPartner(of best: Int, in smooth: [Double]) -> Int? {
        var other: Int?
        for i in smooth.indices where smooth[i] >= smooth[(i + 99) % 100] && smooth[i] >= smooth[(i + 1) % 100] {
            let gap = abs(Self.wrap(Double(i - best)))
            guard gap >= 20, gap <= 40, smooth[i] >= Self.stackShare * smooth[best] else { continue }
            if other.map({ smooth[i] > smooth[$0] }) ?? true { other = i }
        }
        guard let other else { return nil }
        let steps = Int(Self.wrap(Double(other - best)).rounded())
        let valley = (1..<abs(steps)).map { smooth[(best + $0 * steps.signum() + 200) % 100] }.min() ?? 0
        return valley < 0.5 * smooth[other] ? other : nil
    }

    /// `nil` under `minimumPeaks` or `minimumConfidence`.
    public var tuning: Tuning? { reading.tuning }

    /// A whole file, in pieces of `chunkFrames` at its own rate (the frame follows the rate: no resampling), both
    /// channels averaged: a few seconds in memory whatever the length. Files `AVAudioFile` does not open (video,
    /// mostly) go through `AudioFileLoader`, whole, as the separation reads them. Up to
    /// `AudioFileLoader.defaultMaxSeconds`, as the separation; a cancelled task stops reading and gets what was read.
    public static func reading(file url: URL) throws(EngineFailure) -> TuningReading {
        guard let file = try? AVAudioFile(forReading: url) else { return try readingWithLoader(url) }
        let format = file.processingFormat
        let channels = Int(format.channelCount)
        guard format.sampleRate > 0, channels > 0, file.length > 0,
              let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunkFrames)),
              let data = chunk.floatChannelData else { throw AudioFileLoader.unsupported }
        let scanner = TuningScanner(rate: format.sampleRate)
        let last = min(file.length, AVAudioFramePosition(AudioFileLoader.defaultMaxSeconds * format.sampleRate))
        var mono = [Float](repeating: 0, count: chunkFrames)
        var share = 1 / Float(channels)
        while file.framePosition < last, !Task.isCancelled {
            let wanted = AVAudioFrameCount(min(Int64(chunkFrames), last - file.framePosition))
            guard (try? file.read(into: chunk, frameCount: wanted)) != nil else { throw AudioFileLoader.unsupported }
            let got = Int(chunk.frameLength)
            if got == 0 { break }
            vDSP_vsmul(data[0], 1, &share, &mono, 1, vDSP_Length(got))
            for c in 1..<max(1, channels) {
                vDSP_vsma(data[c], 1, &share, mono, 1, &mono, 1, vDSP_Length(got))
            }
            mono.withUnsafeBufferPointer { scanner.append(UnsafeBufferPointer(rebasing: $0.prefix(got))) }
        }
        return scanner.reading
    }

    /// Frames read at a time from a file: about 1.5 s at 44.1 kHz.
    static let chunkFrames = 65_536

    private static func readingWithLoader(_ url: URL) throws(EngineFailure) -> TuningReading {
        let rate = 44_100.0
        let (planar, frames) = try AudioFileLoader.load(url, sampleRate: rate)
        let scanner = TuningScanner(rate: rate)
        var mono = [Float](repeating: 0, count: chunkFrames)
        var half: Float = 0.5
        planar.withUnsafeBufferPointer { both in
            var start = 0
            while start < frames {
                let count = min(chunkFrames, frames - start)
                vDSP_vasm(both.baseAddress! + start, 1, both.baseAddress! + frames + start, 1, &half, &mono, 1,
                          vDSP_Length(count))
                mono.withUnsafeBufferPointer { scanner.append(UnsafeBufferPointer(rebasing: $0.prefix(count))) }
                start += count
            }
        }
        return scanner.reading
    }

    public static func reading(mono: [Float], rate: Double) -> TuningReading {
        let scanner = TuningScanner(rate: rate)
        mono.withUnsafeBufferPointer { scanner.append($0) }
        return scanner.reading
    }

    public static func tuning(mono: [Float], rate: Double) -> Tuning? { reading(mono: mono, rate: rate).tuning }

    // MARK: - Frames

    private func frame(at start: Int) {
        let n = fftSize, half = n / 2
        pending.withUnsafeBufferPointer { samples in
            vDSP_vmul(samples.baseAddress! + start, 1, window, 1, &windowed, 1, vDSP_Length(n))
        }
        windowed.withUnsafeBufferPointer { input in
            input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { complex in
                real.withUnsafeMutableBufferPointer { re in
                    imaginary.withUnsafeMutableBufferPointer { im in
                        var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                        vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(half))
                    }
                }
            }
        }
        vDSP_DFT_Execute(setup, real, imaginary, &outReal, &outImaginary)
        outReal.withUnsafeMutableBufferPointer { re in
            outImaginary.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }
        let peaks = framePeaks()
        var held: [Peak] = []
        for peak in peaks {
            // Held from the frame before: the note, not an onset or a glide.
            guard let match = previous.min(by: { abs($0.cents - peak.cents) < abs($1.cents - peak.cents) }),
                  abs(match.cents - peak.cents) < Self.stableCents else { continue }
            // At the later frame's pitch: plucked and struck strings start off their pitch and settle within a few
            // tenths of a second, and the earlier frame holds more of that start.
            held.append(Peak(cents: peak.cents, weight: min(peak.weight, match.weight), hertz: peak.hertz))
        }
        previous = peaks
        var counted: [Double] = []
        for peak in held.sorted(by: { $0.hertz < $1.hertz })
        where !previousHeld.contains(where: { abs($0.cents - peak.cents) < 50 }) {
            let octave = counted.contains { lower in
                let distance = peak.cents - lower
                return abs(distance - 1_200 * (distance / 1_200).rounded()) < 10
            }
            if !octave { counted.append(peak.cents) }
        }
        notes += counted.count
        previousHeld = held
        guard let lowest = held.min(by: { $0.hertz < $1.hertz }) else { return }
        soundingFrames += 1
        let monophonic = held.allSatisfy { peak in
            let ratio = peak.hertz / lowest.hertz
            return abs(1_200 * log2(ratio / max(1, ratio.rounded()))) < 20
        }
        if monophonic { monophonicFrames += 1 }
        stable.append(contentsOf: held)
    }

    /// Local maxima in `band` that stand 12 dB over the bins around them, placed by a parabola on the log power and
    /// weighed by the fourth root of their power against the frame's loudest, times `registerWeight(hertz:)`. A peak at an odd multiple of a lower one,
    /// or at 6, 10, 12 or 14 times it, is that note's partial: it is dropped, because those partials are not on the
    /// equal-tempered scale (the third sits 1.96 cents over its fifth) and would pull every reading. Octaves stay.
    private func framePeaks() -> [Peak] {
        guard lowBin < highBin else { return [] }
        var loudest: Float = 0
        for k in lowBin...highBin { loudest = max(loudest, power[k]) }
        guard loudest > 1e-3 else { return [] }
        var peaks: [Peak] = []
        for k in lowBin...highBin where power[k] > power[k - 1] && power[k] >= power[k + 1] && power[k] > loudest * 1e-3 {
            var around: Float = 0
            for d in 4...12 { around += power[k - d] + power[k + d] }
            guard power[k] >= around / 18 * 16 else { continue }
            let a = log(Double(power[k - 1]) + 1e-20), b = log(Double(power[k]) + 1e-20)
            let c = log(Double(power[k + 1]) + 1e-20)
            let denominator = a - 2 * b + c
            let shift = denominator == 0 ? 0 : 0.5 * (a - c) / denominator
            let hertz = (Double(k) + shift) * rate / Double(fftSize)
            peaks.append(Peak(cents: Tuning.cents(hertz: hertz),
                              weight: pow(Double(power[k] / loudest), 0.25) * Self.registerWeight(hertz: hertz), hertz: hertz))
        }
        return peaks.filter { peak in
            !peaks.contains { lower in
                let ratio = peak.hertz / lower.hertz
                let multiple = ratio.rounded()
                guard multiple >= 3, multiple <= 16, ![4, 8, 16].contains(multiple) else { return false }
                return abs(1_200 * log2(ratio / multiple)) < 5
            }
        }
    }

    /// How much a peak counts by where it lies: 1 at A4, 0.61 an octave away, 0.14 two octaves away (a Gaussian in
    /// octaves). A tuning is set around A4; away from it the notes of real instruments drift on purpose (pianos are
    /// tuned flat in the bass and sharp in the treble, a few cents two octaves out), and low in the band a bin spans
    /// tens of cents. Every peak still counts: a bass line alone reads.
    static func registerWeight(hertz: Double) -> Double {
        let octaves = log2(hertz / 440)
        return exp(-0.5 * octaves * octaves)
    }

    /// On the circle of a semitone, into (-50, 50].
    static func wrap(_ cents: Double) -> Double { Tuning(cents: cents).cents }
}
