// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AVFoundation
import Foundation

/// The click's sound as it goes to the engine: the prepared copies of the user's sounds (`ClickSample.write`), by path
/// (`nil`: none), and the notes of Stelix's own.
public struct ClickSoundSettings: Codable, Sendable, Equatable, Hashable {
    public var beat: String?
    public var accent: String?
    public var notes: ClickNotes

    /// Of the accent made from the beat's file.
    public var accentSemitones: Int

    public init(beat: String? = nil, accent: String? = nil, notes: ClickNotes = ClickNotes(),
                accentSemitones: Int = ClickSound.usualSemitones) {
        self.beat = beat
        self.accent = accent
        self.notes = notes
        self.accentSemitones = accentSemitones
    }
}

/// What the click sounds like, in the Live, the Studio and the saved file. Without a sound of the user's, Stelix's own
/// (`ClickTrack.sound`) at its note; without one for the accent alone, the beat's, moved by `accentSemitones`.
public struct ClickSound: Sendable, Equatable {
    public static let standard = ClickSound(beat: nil, accent: nil)
    /// How much higher the accent is than the user's beat, until they choose. Stelix's own is 8 semitones higher (G5
    /// over B4).
    public static let usualSemitones = 7

    public let beat: ClickSample?
    public let accent: ClickSample?
    public let notes: ClickNotes

    public let accentSemitones: Int

    /// Semitones outside the transpose's range, an octave down to an octave up, are clamped to it.
    public init(beat: ClickSample?, accent: ClickSample?, notes: ClickNotes = ClickNotes(),
                accentSemitones: Int = ClickSound.usualSemitones) {
        self.beat = beat
        self.accent = accent
        self.notes = notes
        self.accentSemitones = Transpose(semitones: accentSemitones).semitones
    }

    /// A copy that cannot be read counts as none.
    public init(settings: ClickSoundSettings) {
        func sample(_ path: String?) -> ClickSample? {
            path.flatMap { ClickSample(preparedAt: URL(fileURLWithPath: $0)) }
        }
        self.init(beat: sample(settings.beat), accent: sample(settings.accent), notes: settings.notes,
                  accentSemitones: settings.accentSemitones)
    }

    /// One click of each kind, mono, to be played at `factor` (a varispeed at that rate): its pitch and length come
    /// out the same at any speed.
    public func sounds(sampleRate: Double, factor: Double = 1) -> (tone: [Float], accent: [Float]) {
        func own(_ accent: Bool) -> [Float] {
            ClickTrack.sound(accent: accent, sampleRate: sampleRate, factor: factor, note: accent ? notes.accent : notes.beat)
        }
        func made(_ sample: ClickSample, _ peak: Float, semitones: Int = 0) -> [Float] {
            let sound = sample.resampled(to: sampleRate * factor / pow(2, Double(semitones) / 12), peak: peak)
            // Lower it is longer: no longer than any other click.
            let limit = Int((ClickSample.maxSeconds * sampleRate * factor).rounded())
            return ClickTrack.closed(sound, at: min(sound.count, limit), sampleRate: sampleRate,
                                     fade: ClickSample.fadeOutSeconds * factor)
        }
        let tone = beat.map { made($0, ClickTrack.toneAmplitude) } ?? own(false)
        if let accent { return (tone, made(accent, ClickTrack.accentAmplitude)) }
        guard let beat else { return (tone, own(true)) }
        return (tone, made(beat, ClickTrack.accentAmplitude, semitones: accentSemitones))
    }
}

extension ClickSample {
    /// The same samples spread over `rate`: played at another rate they are higher or lower, and shorter or longer.
    func resampled(to rate: Double, peak: Float) -> [Float] {
        let planar = AVResampler().convert(planarStereo: samples + samples, from: Self.sampleRate, to: rate)
        let mono = planar[..<(planar.count / 2)]
        let loudest = mono.reduce(Float(0)) { max($0, abs($1)) }
        guard loudest > 0 else { return Array(mono) }
        return mono.map { $0 * peak / loudest }
    }

    /// The prepared copy: the user's file can be moved or deleted.
    public func write(to url: URL) throws {
        try StemFiles.writeWAV(samples + samples, frames: samples.count, sampleRate: Self.sampleRate, to: url)
    }

    /// A prepared copy; `nil` if it is missing, damaged or not one.
    public init?(preparedAt url: URL) {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate == Self.sampleRate,
              file.length > 0, file.length <= AVAudioFramePosition(Self.maxSeconds * Self.sampleRate),
              let (planar, frames) = try? AudioFileLoader.load(url, sampleRate: Self.sampleRate), frames > 0,
              planar.allSatisfy(\.isFinite) else { return nil }
        self.init(samples: Array(planar[..<frames]))
    }
}

extension ClickTrack {
    /// A click closes the one before it, in the Studio, in the Live and in the saved file: of a sound of `length`
    /// frames, how many are heard when the next click starts `gap` frames later. In steps of 5 ms, so that the many
    /// slightly different gaps of a track need few different buffers.
    static func audible(_ length: Int, before gap: Int?, sampleRate: Double) -> Int {
        guard let gap, gap < length else { return length }
        let step = max(1, Int(0.005 * sampleRate))
        return max(0, gap) / step * step
    }

    static let closingSeconds = 0.002

    /// The first `length` frames of `sound`, faded out at their end if the sound goes on.
    static func closed(_ sound: [Float], at length: Int, sampleRate: Double, fade seconds: Double = closingSeconds) -> [Float] {
        guard length < sound.count else { return sound }
        var out = Array(sound[..<max(0, length)])
        let fade = min(Int(seconds * sampleRate), out.count)
        for i in 0..<fade { out[out.count - 1 - i] *= Float(i) / Float(fade) }
        return out
    }
}
