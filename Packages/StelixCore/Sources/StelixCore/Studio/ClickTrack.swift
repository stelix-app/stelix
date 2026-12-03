// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AVFoundation
import Foundation

/// The Studio's metronome: a click on each of the track's beats (Apple's, so it follows a track that speeds
/// up), written as one more stem file, `click.wav`, next to the others. Played through the same graph, it
/// stays in time by itself at a seek, at another speed and in the Save.
///
/// The sound is made here, not read from a file: a short decaying sine, like a wood block. The first beat of
/// a bar, when Apple gives the bars, is higher and louder (measured: every bar falls on a beat,
/// one every 4 in 4/4, every 3 in 3/4; in odd meters Apple still counts 4).
///
/// At another speed the player does not stretch this file, which would smear the clicks: it
/// plays `sound(accent:sampleRate:factor:)` on each `Hit` through a varispeed (`StudioGraph`).
public enum ClickTrack {
    /// A pure sine at the note's frequency (a sine pushed towards a square was sour), loud: 0.9 and 1.0 instead of 0.5
    /// and 0.7, and a little longer.
    static let toneFrequency = ClickPitch.beat.frequency
    static let toneAmplitude: Float = 0.9
    static let accentAmplitude: Float = 1.0
    /// The envelope's time constant: about −43 dB at the click's end.
    static let decaySeconds = 0.01
    static let lengthSeconds = 0.05
    /// A lower note decays in this many of its cycles: in fewer its pitch is not heard, only a thump.
    static let decayCycles = 6.0
    /// A bar this close to a beat makes it the first of the bar.
    static let barTolerance = 0.03

    /// A click: its first frame in the file and whether it is the first beat of a bar.
    public struct Hit: Sendable, Equatable {
        public let frame: Int
        public let accent: Bool
    }

    /// The clicks of `beats` at `sampleRate`, in order, from frame 0 on.
    public static func hits(beats: [Double], bars: [Double]?, sampleRate: Double) -> [Hit] {
        let bars = (bars ?? []).sorted()
        var nextBar = 0
        var hits: [Hit] = []
        for beat in beats.sorted() where beat.isFinite && beat >= 0 {
            while nextBar < bars.count, bars[nextBar] < beat - barTolerance { nextBar += 1 }
            let accent = nextBar < bars.count && abs(bars[nextBar] - beat) <= barTolerance
            hits.append(Hit(frame: Int((beat * sampleRate).rounded()), accent: accent))
        }
        return hits
    }

    /// The clicks for `meter` over `duration` seconds. Auto is `hits(beats:bars:sampleRate:)`. Otherwise a
    /// click on every unit of the meter (Apple's found meter if none is typed), the first of every bar accented,
    /// counting from Apple's first bar (or first beat, or 0):
    /// - with Apple's beats, each cut in `Meter.fit`'s `unitsPerBeat` equal parts (so they follow a track that speeds up), or
    ///   one kept out of `1 ÷ unitsPerBeat`;
    /// - with a Manual tempo, a fixed grid at that many of the meter's beats per minute (`Meter.beatUnits`), over
    ///   the whole track.
    /// On Apple's beats with a typed bar that fits Apple's, the count starts again at each of Apple's bars; in 9/8 over
    /// several of them, at the first of each group. In 9/8 the eighth keeps its length where Apple's beat takes another
    /// note for a while (`BeatSubdivision.eighths(beats:usual:)`), and the count goes on through it.
    /// Without the accent, the same clicks all alike. `eighths`: `StemsResult.eighths`.
    public static func hits(beats: [Double], bars: [Double]?, meter: ClickMeter, duration: Double,
                            sampleRate: Double, eighths: Int? = nil) -> [Hit] {
        let found = counted(beats: beats, bars: bars, meter: meter, duration: duration, sampleRate: sampleRate,
                            eighths: eighths)
        return meter.accent ? found : found.map { Hit(frame: $0.frame, accent: false) }
    }

    private static func counted(beats: [Double], bars: [Double]?, meter: ClickMeter, duration: Double,
                                sampleRate: Double, eighths: Int?) -> [Hit] {
        guard meter.meter != nil || meter.bpm != nil else { return hits(beats: beats, bars: bars, sampleRate: sampleRate) }
        let beats = beats.filter { $0.isFinite && $0 >= 0 }.sorted()
        let typed = meter.meter ?? Meter.detected(beats: beats, bars: bars)
        let downbeat = bars?.filter(\.isFinite).min() ?? beats.first ?? 0
        let fit = typed.fit(appleBar: Meter.beatsPerBar(beats: beats, bars: bars), appleBPM: medianBPM(beats),
                            eighths: eighths)
        let perBeat = fit.unitsPerBeat
        var units: [Double] = []
        // The beats (from, to) that are another note than usual: their bars are not the count's.
        var changed: [(from: Double, to: Double)] = []
        if let bpm = meter.bpm {
            // The BPM count the meter's beat, as on any metronome.
            let unit = 60 / bpm / Double(typed.beatUnits)
            let first = downbeat - (downbeat / unit).rounded(.down) * unit
            var index = 0.0
            while first + index * unit < duration {
                units.append(first + index * unit)
                index += 1
            }
        } else if perBeat >= 1 {
            let usual = Int(perBeat.rounded())
            // 9/8 the audio told: where Apple's beat takes another note for a while, as many eighths as it holds there.
            let parts = typed.isNineEight && eighths != nil ? BeatSubdivision.eighths(beats: beats, usual: usual) : nil
            for (index, beat) in beats.enumerated() {
                units.append(beat)
                guard index + 1 < beats.count else { continue }
                let parts = parts?[index] ?? usual
                let step = (beats[index + 1] - beat) / Double(parts)
                if parts != usual { changed.append((beat, beats[index + 1])) }
                for part in 1..<max(1, parts) { units.append(beat + Double(part) * step) }
            }
        } else {
            let every = Int((1 / perBeat).rounded())
            let anchor = nearest(downbeat, in: beats)
            units = beats.enumerated().filter { modulo($0.offset - anchor, every) == 0 }.map(\.element)
        }
        // On Apple's beats, with a bar that is Apple's or divides it, the count starts again at each of its bars, so
        // the accent follows a bar Apple heard shorter or longer; so does 9/8 at the first of as many bars as it is, if
        // it is several. Otherwise it counts from the first one.
        let group = meter.bpm == nil && typed.isNineEight && fit.applesBars > 1 ? fit.applesBars : nil
        let restarts = meter.bpm == nil && (fit.restartsOnApplesBars || group != nil)
        let starts = (bars ?? []).filter(\.isFinite).sorted()
        func isUsual(_ time: Double) -> Bool {
            !changed.contains { time > $0.from - barTolerance && time < $0.to - barTolerance }
        }
        let anchors = restarts
            ? Array(Set(stride(from: 0, to: starts.count, by: group ?? 1).filter { isUsual(starts[$0]) }
                .map { nearest(starts[$0], in: units) })).sorted()
            : [nearest(downbeat, in: units)]
        var next = 0
        return units.enumerated().map { index, time in
            while next + 1 < anchors.count, anchors[next + 1] <= index { next += 1 }
            let anchor = anchors.isEmpty ? 0 : anchors[next]
            var accent = modulo(index - anchor, typed.beats) == 0
            // A group a unit longer than nine has no second accent just before the next one's.
            if group != nil, accent, index != anchor, next + 1 < anchors.count, anchors[next + 1] - index < (typed.beats + 1) / 2 {
                accent = false
            }
            return Hit(frame: Int((time * sampleRate).rounded()), accent: accent)
        }
    }

    /// Apple's tempo counted in the beat of `meter` (Apple's found one if `nil`), as Manual counts it: the field
    /// shows it in Auto, and Manual starts from it, so the clicks do not change when switching. On a track in
    /// 6/8: 74 of Apple's beats, 148 eighths, 49.3 dotted quarters a minute. `nil` without beats.
    public static func autoBPM(beats: [Double], bars: [Double]?, meter: Meter?, eighths: Int? = nil) -> Double? {
        guard let apple = medianBPM(beats) else { return nil }
        let typed = meter ?? Meter.detected(beats: beats, bars: bars)
        let fit = typed.fit(appleBar: Meter.beatsPerBar(beats: beats, bars: bars), appleBPM: apple, eighths: eighths)
        return apple * fit.unitsPerBeat / Double(typed.beatUnits)
    }

    /// The Live's version, from Apple's tempo alone (the Live has no beats in the app): the same count, Apple's beat
    /// a quarter; without a typed meter, Apple's tempo as it is.
    public static func autoBPM(apple: Double, meter: Meter?) -> Double {
        guard let meter else { return apple }
        return apple * meter.fit(appleBar: nil).unitsPerBeat / Double(meter.beatUnits)
    }

    /// The track's tempo by Apple's beats, in BPM: from the median gap between two beats; `nil` with fewer than two.
    public static func medianBPM(_ beats: [Double]) -> Double? {
        let sorted = beats.filter(\.isFinite).sorted()
        let gaps = zip(sorted, sorted.dropFirst()).map { $1 - $0 }.filter { $0 > 0 }.sorted()
        guard !gaps.isEmpty else { return nil }
        return 60 / gaps[gaps.count / 2]
    }

    /// The waveform of the click, without reading a file: in each of `bins` the loudest click there.
    public static func peaks(_ hits: [Hit], frames: Int, bins: Int = 600) -> [Float] {
        var peaks = [Float](repeating: 0, count: max(0, bins))
        guard frames > 0, bins > 0 else { return peaks }
        for hit in hits where hit.frame >= 0 && hit.frame < frames {
            let bin = min(bins - 1, hit.frame * bins / frames)
            peaks[bin] = max(peaks[bin], hit.accent ? accentAmplitude : toneAmplitude)
        }
        return peaks
    }

    /// The index of the time in `sorted` nearest to `time`.
    private static func nearest(_ time: Double, in sorted: [Double]) -> Int {
        guard !sorted.isEmpty else { return 0 }
        var low = 0, high = sorted.count - 1
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle] < time { low = middle + 1 } else { high = middle }
        }
        if low > 0, abs(sorted[low - 1] - time) <= abs(sorted[low] - time) { return low - 1 }
        return low
    }

    private static func modulo(_ value: Int, _ divisor: Int) -> Int {
        ((value % divisor) + divisor) % divisor
    }

    /// One click, mono, to be played at `factor` (a varispeed at that rate): its pitch and length come out
    /// the same at any speed. At 1, the click of the file. Without a `note`, the usual one.
    public static func sound(accent: Bool, sampleRate: Double, factor: Double = 1, note: ClickPitch? = nil) -> [Float] {
        let note = note ?? (accent ? .accent : .beat)
        let frequency = note.frequency / factor
        let amplitude = accent ? accentAmplitude : toneAmplitude
        let longer = max(1, decayCycles / note.frequency / decaySeconds)
        let decay = decaySeconds * longer * factor
        return (0..<Int((lengthSeconds * longer * factor * sampleRate).rounded())).map { i in
            let t = Double(i) / sampleRate
            return amplitude * Float(sin(2 * .pi * frequency * t) * exp(-t / decay))
        }
    }

    public struct Written: Sendable, Equatable {
        public let url: URL
        /// For the waveform, like the stems' (`Peaks`).
        public let peaks: [Float]
    }

    /// Planar stereo, `frames` per channel; beats before 0 or past the end are left out, and a click near the
    /// end is cut there.
    public static func render(beats: [Double], bars: [Double]?, frames: Int, sampleRate: Double) -> [Float] {
        render(hits(beats: beats, bars: bars, sampleRate: sampleRate), frames: frames, sampleRate: sampleRate)
    }

    /// Planar stereo, `frames` per channel, with a click at each of `hits` (in order); each one closes the one before
    /// (`audible`).
    public static func render(_ hits: [Hit], frames: Int, sampleRate: Double, sound: ClickSound = .standard) -> [Float] {
        var planar = [Float](repeating: 0, count: max(0, frames) * 2)
        guard frames > 0 else { return planar }
        let sounds = sound.sounds(sampleRate: sampleRate)
        for (index, hit) in hits.enumerated() where hit.frame >= 0 {
            guard hit.frame < frames else { break }
            let whole = hit.accent ? sounds.accent : sounds.tone
            let gap = index + 1 < hits.count ? hits[index + 1].frame - hit.frame : nil
            let click = closed(whole, at: audible(whole.count, before: gap, sampleRate: sampleRate), sampleRate: sampleRate)
            for i in 0..<min(click.count, frames - hit.frame) {
                planar[hit.frame + i] += click[i]
                planar[frames + hit.frame + i] += click[i]
            }
        }
        return planar
    }

    /// Writes `click.wav` into `folder`, as long as the shortest of the stems in `files` and at their rate,
    /// through a temporary name (`StemFiles.write`). `nil` without beats: no click then.
    public static func write(beats: [Double]?, bars: [Double]?, matching files: [Stem: String],
                             into folder: URL) throws(EngineFailure) -> Written? {
        guard let beats, !beats.isEmpty else { return nil }
        var frames = AVAudioFramePosition.max
        var rate = 44_100.0
        for (stem, path) in files where stem != .click {
            guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)) else { throw StemFiles.writeFailed }
            frames = min(frames, file.length)
            rate = file.processingFormat.sampleRate
        }
        guard frames > 0, frames != .max else { return nil }
        let samples = render(beats: beats, bars: bars, frames: Int(frames), sampleRate: rate)
        let written = try StemFiles.write([(.click, samples)], frames: Int(frames), sampleRate: rate, into: folder) { false }
        guard let url = written[.click] else { throw StemFiles.writeFailed }
        return Written(url: url, peaks: Peaks.compute(planarStereo: samples, frames: Int(frames)))
    }
}
