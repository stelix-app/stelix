// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AVFoundation
import Foundation
import Testing
@testable import StelixCore

struct ClickTrackTests {
    static let rate = 44_100.0

    /// The first frame of each click: where the left channel stops being 0 after a silence.
    private static func starts(_ planar: [Float], frames: Int) -> [Int] {
        var starts: [Int] = []
        var lastSound = -10_000
        for f in 0..<frames where abs(planar[f]) > 1e-6 || (f + 1 < frames && abs(planar[f + 1]) > 1e-6) {
            if f - lastSound > 1000 { starts.append(f) }
            lastSound = f
        }
        return starts
    }

    @Test func oneClickOnEveryBeatAndSilenceBetween() {
        let frames = Int(Self.rate) * 3
        let beats = [0.5, 1.0, 1.5, 2.0]
        let planar = ClickTrack.render(beats: beats, bars: nil, frames: frames, sampleRate: Self.rate)
        #expect(planar.count == frames * 2)
        #expect(Self.starts(planar, frames: frames) == beats.map { Int($0 * Self.rate) })
        // Stereo, the same in both channels; nothing past the click's length.
        #expect(planar[Int(0.5 * Self.rate) + 10] == planar[frames + Int(0.5 * Self.rate) + 10])
        let gap = planar[Int(0.6 * Self.rate)..<Int(0.99 * Self.rate)]
        #expect(gap.allSatisfy { $0 == 0 })
        #expect(planar.prefix(Int(0.5 * Self.rate)).allSatisfy { $0 == 0 })
    }

    /// The first beat of a bar is higher and louder; without bars, all the same.
    @Test func barsAreAccented() {
        let frames = Int(Self.rate) * 3
        let beats = [0.5, 1.0, 1.5, 2.0]
        let planar = ClickTrack.render(beats: beats, bars: [1.005], frames: frames, sampleRate: Self.rate)
        func peak(_ beat: Double) -> Float {
            let start = Int(beat * Self.rate)
            return planar[start..<start + 400].map(abs).max()!
        }
        #expect(peak(1.0) > peak(0.5) * 1.05)
        #expect(abs(peak(0.5) - peak(1.5)) < 0.01)
        #expect(peak(1.0) <= ClickTrack.accentAmplitude)
        let plain = ClickTrack.render(beats: beats, bars: nil, frames: frames, sampleRate: Self.rate)
        let start = Int(1.0 * Self.rate)
        #expect(abs(plain[start..<start + 400].map(abs).max()! - peak(0.5)) < 0.01)
    }

    /// Beats before 0 or past the end are left out; a click near the end is cut at the end.
    @Test func beatsOutsideTheFileAreLeftOut() {
        let frames = Int(Self.rate)
        let planar = ClickTrack.render(beats: [-0.2, 0.3, 0.99, 1.5], bars: [], frames: frames, sampleRate: Self.rate)
        #expect(planar.count == frames * 2)
        #expect(Self.starts(planar, frames: frames) == [Int(0.3 * Self.rate), Int(0.99 * Self.rate)])
        #expect(ClickTrack.render(beats: [], bars: nil, frames: 100, sampleRate: Self.rate).allSatisfy { $0 == 0 })
    }

    @Test func writesAFileAsLongAsTheStems() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ClickTrackTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var files: [Stem: String] = [:]
        for (stem, frames) in [(Stem.vocals, 44_100), (.drums, 44_000)] {
            let url = folder.appending(path: stem.fileName)
            try StemFiles.writeWAV([Float](repeating: 0, count: frames * 2), frames: frames, sampleRate: Self.rate, to: url)
            files[stem] = url.path
        }
        let written = try #require(try ClickTrack.write(beats: [0.25, 0.5], bars: nil, matching: files, into: folder))
        #expect(written.url == folder.appending(path: Stem.click.fileName))
        #expect(written.peaks.count == 600)
        let file = try AVAudioFile(forReading: written.url)
        #expect(file.length == 44_000)
        #expect(file.processingFormat.channelCount == 2)
        #expect(file.processingFormat.sampleRate == Self.rate)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: ".click.wav.partial").path))
        // No beats, no click.
        #expect(try ClickTrack.write(beats: nil, bars: nil, matching: files, into: folder) == nil)
        #expect(try ClickTrack.write(beats: [], bars: nil, matching: files, into: folder) == nil)
    }

    /// Played at `factor` by a varispeed, the click comes out as at 100%: `factor` times the frequency, the
    /// length divided by `factor`.
    @Test(arguments: [0.5, 0.75, 1.5])
    func soundForASpeedIsTheSameOnceStretched(factor: Double) {
        let plain = ClickTrack.sound(accent: false, sampleRate: Self.rate)
        let slow = ClickTrack.sound(accent: false, sampleRate: Self.rate, factor: factor)
        #expect(abs(Double(slow.count) / factor - Double(plain.count)) <= 1)
        // Sample i / factor of the varispeed's output is sample i of the source.
        for i in stride(from: 0, to: slow.count, by: 7) {
            let heard = Double(i) / factor
            let expected = plain[min(plain.count - 1, Int(heard.rounded()))]
            #expect(abs(slow[i] - expected) < 0.25, "\(i)")
        }
    }

    @Test func hitsMarkTheBars() {
        let hits = ClickTrack.hits(beats: [1.0, 0.5, -1], bars: [1.01], sampleRate: Self.rate)
        #expect(hits == [ClickTrack.Hit(frame: 22_050, accent: false), ClickTrack.Hit(frame: 44_100, accent: true)])
    }

    // MARK: Meter and tempo

    private static func seconds(_ hits: [ClickTrack.Hit]) -> [Double] { hits.map { Double($0.frame) / rate } }
    private static func accents(_ hits: [ClickTrack.Hit]) -> [Int] { hits.indices.filter { hits[$0].accent } }
    private static let everyHalfSecond = stride(from: 0.0, through: 10, by: 0.5).map { $0 }
    private static func meter(_ beats: Int, _ unit: Int, bpm: Double? = nil) -> ClickMeter {
        ClickMeter(meter: Meter(beats: beats, unit: unit), bpm: bpm)
    }
    private static func hits(_ beats: [Double], bars: [Double]?, _ meter: ClickMeter, duration: Double = 10,
                             eighths: Int? = nil) -> [ClickTrack.Hit] {
        ClickTrack.hits(beats: beats, bars: bars, meter: meter, duration: duration, sampleRate: rate, eighths: eighths)
    }

    @Test func autoIsApplesBeatsAndBars() {
        let beats = Self.everyHalfSecond
        #expect(Self.hits(beats, bars: [1, 3], .auto) == ClickTrack.hits(beats: beats, bars: [1, 3], sampleRate: Self.rate))
    }

    /// 11/16 on quarter-note beats: a click every sixteenth, between Apple's beats too, the first of every 11
    /// accented, counting from Apple's first bar.
    @Test func elevenSixteenthsSubdividesTheBeats() {
        let hits = Self.hits(Self.everyHalfSecond, bars: [1.0], Self.meter(11, 16))
        let times = Self.seconds(hits)
        #expect(times.count == 81)
        #expect(zip(times, times.dropFirst()).allSatisfy { abs($1 - $0 - 0.125) < 0.001 })
        let accents = Self.accents(hits)
        #expect(accents.first == 8)
        #expect(zip(accents, accents.dropFirst()).allSatisfy { $1 - $0 == 11 })
    }

    /// The units follow a track that speeds up: each beat is cut in its own parts.
    @Test func unitsFollowTheBeats() {
        #expect(Self.seconds(Self.hits([0, 1, 1.5], bars: nil, Self.meter(4, 8))) == [0, 0.5, 1, 1.25, 1.5])
    }

    /// The unit is the bottom number's note, Apple's beat a quarter: 6/8 has two eighths in each beat, 6/4 one
    /// quarter, each with the accent every 6.
    @Test func theBottomNumberIsTheUnit() {
        let beats = [0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5]
        let eighths = Self.hits(beats, bars: [0], Self.meter(6, 8))
        #expect(Self.seconds(eighths).count == 15)
        #expect(Self.accents(eighths) == [0, 6, 12])
        let quarters = Self.hits(beats, bars: [0], Self.meter(6, 4))
        #expect(Self.seconds(quarters) == beats)
        #expect(Self.accents(quarters) == [0, 6])
        // On Apple's 4-beat bars too: 6/4 never turns into eighths.
        let fours = Self.hits(beats, bars: [0, 2], Self.meter(6, 4))
        #expect(Self.seconds(fours) == beats)
    }

    /// A 6/8 track Apple hears in 3 (measured: 74 BPM, every bar 3 beats): 6/8 fills Apple's bar with
    /// 6 clicks, two in each of its beats, the accent on its bars: 6 clicks in a bar, one accent.
    @Test func theTypedBarFillsApplesBar() {
        let beats = stride(from: 0.0, to: 7.2, by: 0.8).map { $0 }
        let bars = [0.0, 2.4, 4.8]
        let hits = Self.hits(beats, bars: bars, Self.meter(6, 8))
        let times = Self.seconds(hits)
        #expect(zip(times, times.dropFirst()).allSatisfy { abs($1 - $0 - 0.4) < 0.001 })
        #expect(Self.accents(hits).map { times[$0] } == bars)
        // 3/4 on the same bars: Apple's beats, accent on its bars.
        let threes = Self.hits(beats, bars: bars, Self.meter(3, 4))
        #expect(Self.seconds(threes).count == beats.count
                && zip(Self.seconds(threes), beats).allSatisfy { abs($0 - $1) < 0.001 })
        #expect(Self.accents(threes).map { Self.seconds(threes)[$0] } == bars)
    }

    /// When the typed bar fits Apple's, the accent starts again at each of Apple's bars: after a 2/4 bar Apple
    /// heard, the accent is on the 1 again.
    @Test func theAccentFollowsApplesBars() {
        let beats = stride(from: 0.0, to: 10, by: 0.5).map { $0 }
        // 4 beats, then 2, then 4 and 4.
        let bars = [0.0, 2.0, 3.0, 5.0, 7.0]
        let hits = Self.hits(beats, bars: bars, Self.meter(8, 8))
        let times = Self.seconds(hits)
        #expect(Self.accents(hits).map { times[$0] } == [0, 2, 3, 5, 7, 9])
    }

    /// The accent off: the same clicks, all alike; in Auto too.
    @Test func noAccent() {
        let beats = Self.everyHalfSecond
        let plain = Self.hits(beats, bars: [0, 2], ClickMeter(accent: false))
        #expect(plain.map(\.frame) == Self.hits(beats, bars: [0, 2], .auto).map(\.frame))
        #expect(plain.allSatisfy { !$0.accent })
        #expect(Self.hits(beats, bars: [0, 2], ClickMeter(meter: Meter(beats: 3, unit: 4), accent: false)).allSatisfy { !$0.accent })
        #expect(!ClickMeter(accent: false).isAuto)
    }

    /// The unit counts too (8/8 and 8/4 are not the same): on 4/4 bars 8/8 is one of Apple's bars
    /// in eighths, 8/4 two of them in quarters, the accent every other one of Apple's bars.
    @Test func theUnitSetsHowLongTheBarIs() {
        let beats = stride(from: 0.0, to: 8, by: 0.5).map { $0 }
        let bars = [0.0, 2, 4, 6]
        let eighths = Self.hits(beats, bars: bars, Self.meter(8, 8))
        #expect(eighths.count == 31)
        #expect(Self.accents(eighths).map { Self.seconds(eighths)[$0] } == bars)
        let quarters = Self.hits(beats, bars: bars, Self.meter(8, 4))
        #expect(quarters.count == beats.count)
        #expect(Self.accents(quarters).map { Self.seconds(quarters)[$0] } == [0, 4])
    }

    /// A typed bar shorter than Apple's: 2/4 on 4/4 bars, a click on each beat, an accent every 2.
    @Test func aShorterBarSplitsApplesBar() {
        let beats = stride(from: 0.0, to: 8, by: 0.5).map { $0 }
        let hits = Self.hits(beats, bars: [0, 2, 4, 6], Self.meter(2, 4))
        #expect(Self.seconds(hits) == beats)
        #expect(Self.accents(hits).count == 8)
    }

    /// 2/2: one click every two of Apple's beats, the ones in step with the first bar.
    @Test func halfNotesSkipEveryOtherBeat() {
        let hits = Self.hits([0, 0.5, 1, 1.5, 2, 2.5, 3], bars: [0.5], Self.meter(2, 2))
        #expect(Self.seconds(hits) == [0.5, 1.5, 2.5])
        #expect(Self.accents(hits) == [0, 2])
    }

    /// Manual: a fixed grid over the whole track, whatever Apple's beats do, in step with its first bar. The BPM
    /// count the meter's beat, as on any metronome: the quarter in 4/4, the eighth in 3/8, the dotted quarter in
    /// 6/8 (three eighths).
    @Test func manualTempoIsAFixedGrid() {
        let wobbly = [0.3, 0.8, 1.45, 1.8, 2.3, 2.8]
        let hits = Self.hits(wobbly, bars: [0.8], ClickMeter(bpm: 120), duration: 4)
        #expect(Self.seconds(hits) == [0.3, 0.8, 1.3, 1.8, 2.3, 2.8, 3.3, 3.8])
        // Apple's meter: 4 beats between the bars it gives (none here: 4/4), the accent on its first bar.
        #expect(Self.accents(hits) == [1, 5])
        // 3/8 at 120: 120 eighths a minute, accent every 3.
        let eighths = Self.hits(wobbly, bars: [0.8], Self.meter(3, 8, bpm: 120), duration: 2)
        #expect(Self.seconds(eighths) == [0.3, 0.8, 1.3, 1.8])
        #expect(Self.accents(eighths) == [1])
        // 6/8 at 60: a dotted quarter a second, an eighth every third of it, 6 a bar.
        let compound = Self.hits(wobbly, bars: [0.8], Self.meter(6, 8, bpm: 60), duration: 3)
        let times = Self.seconds(compound)
        #expect(zip(times, times.dropFirst()).allSatisfy { abs($1 - $0 - 1.0 / 3) < 0.001 })
        let accents = Self.accents(compound).map { times[$0] }
        #expect(accents.count == 2 && abs(accents[0] - 0.8) < 0.001 && abs(accents[1] - 2.8) < 0.001)
    }

    /// What the field shows in Auto, and where Manual starts: Apple's tempo counted in the meter's beat, so the
    /// clicks do not change when switching.
    @Test func autoTempoInTheMetersBeat() {
        let beats = stride(from: 0.0, to: 30, by: 60.0 / 74).map { $0 }
        let threes = stride(from: 0, to: beats.count, by: 3).map { beats[$0] }
        func bpm(_ meter: Meter?) -> Double {
            ClickTrack.autoBPM(beats: beats, bars: threes, meter: meter) ?? 0
        }
        #expect(abs(bpm(nil) - 74) < 0.01)
        // 6/8 on Apple's 3-beat bars: two eighths a beat, 148 a minute, a dotted quarter every three.
        #expect(abs(bpm(Meter(beats: 6, unit: 8)) - 148.0 / 3) < 0.01)
        #expect(abs(bpm(Meter(beats: 3, unit: 4)) - 74) < 0.01)
        let fours = stride(from: 0, to: beats.count, by: 4).map { beats[$0] }
        #expect(abs((ClickTrack.autoBPM(beats: beats, bars: fours, meter: Meter(beats: 8, unit: 8)) ?? 0) - 148) < 0.01)
        // Manual at that tempo makes the same clicks as Auto.
        let meter = Meter(beats: 6, unit: 8)
        let auto = Self.hits(beats, bars: threes, ClickMeter(meter: meter), duration: 30)
        let manual = Self.hits(beats, bars: threes, ClickMeter(meter: meter, bpm: bpm(meter)), duration: 30)
        #expect(zip(Self.seconds(auto).prefix(30), Self.seconds(manual).prefix(30)).allSatisfy { abs($0 - $1) < 0.002 })
    }

    @Test func detectedMeterIsTheCommonBar() {
        let beats = stride(from: 0.0, to: 30, by: 0.5).map { $0 }
        #expect(Meter.detected(beats: beats, bars: stride(from: 0.0, to: 30, by: 1.5).map { $0 }) == Meter(beats: 3, unit: 4))
        #expect(Meter.detected(beats: beats, bars: nil) == Meter(beats: 4, unit: 4))
        #expect(abs((ClickTrack.medianBPM(beats) ?? 0) - 120) < 0.001)
        #expect(ClickTrack.medianBPM([1]) == nil)
    }

    @Test func meterFieldsAndRanges() {
        #expect(Meter.number(typed: " 11 ") == 11)
        for bad in ["", "a", "1.5", "-3", "123", "1 2"] { #expect(Meter.number(typed: bad) == nil, "\(bad)") }
        #expect(Meter(beats: 0, unit: 4) == nil && Meter(beats: 33, unit: 4) == nil && Meter(beats: 4, unit: 3) == nil)
        #expect(Meter(beats: 12, unit: 8)?.isCompound == true)
        #expect(Meter(beats: 6, unit: 4)?.isCompound == true)
        #expect(Meter(beats: 9, unit: 16)?.isCompound == true)
        #expect(Meter(beats: 3, unit: 8)?.isCompound == false)
        #expect(Meter(beats: 6, unit: 8)?.beatUnits == 3 && Meter(beats: 8, unit: 8)?.beatUnits == 1)
        #expect(Meter(beats: 3, unit: 8)?.fit(appleBar: nil).unitsPerBeat == 2)
        #expect(Meter(beats: 6, unit: 8)?.fit(appleBar: nil).unitsPerBeat == 2)
        #expect(Meter(beats: 6, unit: 8)?.fit(appleBar: 3).unitsPerBeat == 2)
        #expect(Meter(beats: 6, unit: 4)?.fit(appleBar: 4).unitsPerBeat == 1)
        #expect(Meter(beats: 6, unit: 4)?.fit(appleBar: 2).unitsPerBeat == 1)
        #expect(Meter(beats: 12, unit: 16)?.fit(appleBar: 4).unitsPerBeat == 4)
        #expect(Meter(beats: 8, unit: 8)?.fit(appleBar: 4).unitsPerBeat == 2)
        #expect(Meter(beats: 8, unit: 4)?.fit(appleBar: 4)
            == Meter.Fit(unitsPerBeat: 1, restartsOnApplesBars: false, fits: true, applesBars: 2))
        #expect(Meter(beats: 2, unit: 4)?.fit(appleBar: 4) == Meter.Fit(unitsPerBeat: 1, restartsOnApplesBars: true, fits: true))
        #expect(Meter(beats: 5, unit: 4)?.fit(appleBar: 4).fits == false)
        #expect(Meter(beats: 3, unit: 8)?.fit(appleBar: 3).fits == false)
        #expect(Meter(beats: 11, unit: 16)?.fit(appleBar: 4).unitsPerBeat == 4)
        #expect(ClickMeter(bpm: 1000).bpm == 400)
        #expect(ClickMeter(meter: Meter(beats: 4, unit: 4)).isAuto == false)
    }

    /// How many eighths Apple's beat is in 3/8, 6/8 and 12/8: three when its bar is not a multiple of 3 (a dotted
    /// quarter); on bars of 3 or 6, one when it is fast (an eighth), otherwise two (a quarter).
    @Test(arguments: [(4, 63.0, 3.0), (4, 95, 3), (4, 120, 3), (2, 70, 3), (3, 74, 2), (3, 94, 2), (3, 110, 2), (6, 74, 2),
                      (3, 130, 2), (3, 131, 1), (3, 154, 1), (3, 190, 1), (6, 154, 1)])
    func compoundEighthsInApplesBeat(_ appleBar: Int, _ appleBPM: Double, _ eighths: Double) throws {
        for beats in [3, 6, 12] {
            let meter = try #require(Meter(beats: beats, unit: 8))
            let fit = meter.fit(appleBar: appleBar, appleBPM: appleBPM)
            #expect(fit.unitsPerBeat == eighths, "\(meter.text)")
            // A 3/8 bar is a beat and a half where the beat is a quarter.
            #expect(fit.fits == (beats != 3 || eighths != 2), "\(meter.text)")
        }
    }

    /// Every other meter takes Apple's beat as a quarter, whatever its bar and tempo; 3/8, 6/8, 9/8 and 12/8 too without bars.
    @Test(arguments: [(7, 8, 2.0), (8, 8, 2), (6, 4, 1), (4, 4, 1), (12, 16, 4)])
    func theOtherMetersTakeApplesBeatAsAQuarter(_ beats: Int, _ unit: Int, _ perBeat: Double) throws {
        let meter = try #require(Meter(beats: beats, unit: unit))
        for bar in [3, 4, 6] {
            for bpm in [60.0, 190] { #expect(meter.fit(appleBar: bar, appleBPM: bpm).unitsPerBeat == perBeat) }
        }
        for beats in [3, 6, 12] { #expect(Meter(beats: beats, unit: 8)?.fit(appleBar: nil, appleBPM: 190).unitsPerBeat == 2) }
    }

    /// In 9/8 Apple's beat is as many eighths as the audio says, whatever its bar and tempo. Every other meter never
    /// asks.
    @Test(arguments: [3, 4], [60.0, 115, 132, 190])
    func nineEightCountsTheEighthsTheAudioTells(_ appleBar: Int, _ appleBPM: Double) throws {
        let nine = try #require(Meter(beats: 9, unit: 8))
        for eighths in [1, 2, 3] {
            #expect(nine.fit(appleBar: appleBar, appleBPM: appleBPM, eighths: eighths).unitsPerBeat == Double(eighths))
        }
        for (beats, unit) in [(3, 8), (6, 8), (12, 8), (7, 8), (9, 4), (9, 16), (3, 4), (4, 4)] {
            let other = try #require(Meter(beats: beats, unit: unit))
            #expect(other.fit(appleBar: appleBar, appleBPM: appleBPM, eighths: 1)
                == other.fit(appleBar: appleBar, appleBPM: appleBPM), "\(other.text)")
        }
    }

    /// Where the audio does not say: on bars of 3 or 6 a fast beat is an eighth, as in 6/8, and a slower one a dotted
    /// quarter, Apple's bar being the typed one; on any other bar a quarter, as without bars.
    @Test(arguments: [(3, 190.0, 1.0), (3, 131, 1), (6, 150, 1), (3, 130, 3), (3, 103, 3), (3, 60, 3), (6, 100, 3), (4, 190, 2),
                      (4, 100, 2), (2, 60, 2)])
    func nineEightWithoutTheAudio(_ appleBar: Int, _ appleBPM: Double, _ perBeat: Double) throws {
        let nine = try #require(Meter(beats: 9, unit: 8))
        #expect(nine.fit(appleBar: appleBar, appleBPM: appleBPM).unitsPerBeat == perBeat)
        #expect(nine.fit(appleBar: nil, appleBPM: appleBPM).unitsPerBeat == 2)
        #expect(nine.fit(appleBar: appleBar).unitsPerBeat == 2)
    }

    /// Nine eighths over three of Apple's bars: the bars are counted, so after one of four beats the accent is still on
    /// a bar, the third from the one before, and not also a beat before it.
    @Test func nineEightCountsApplesBars() {
        let beats = (0..<31).map { Double($0) * 0.4 }
        let bars = [0, 3, 6, 9, 13, 16, 19, 22, 25, 28].map { beats[$0] }
        #expect(Self.accents(Self.hits(beats, bars: bars, Self.meter(9, 8), eighths: 1)) == [0, 9, 19, 28])
        #expect(Self.accents(Self.hits(beats, bars: bars, Self.meter(9, 8), eighths: nil)) == [0, 9, 19, 28])
        // The other meters count on: 6/8 in eighths.
        #expect(Self.accents(Self.hits(beats, bars: bars, Self.meter(6, 8))) == [0, 6, 12, 18, 24, 30])
    }

    /// A bar of Apple's far longer than the others still has an accent on every nine.
    @Test func nineEightCountsOnThroughALongBar() {
        let beats = (0..<31).map { Double($0) * 0.4 }
        let bars = [0, 3, 6, 9, 27].map { beats[$0] }
        #expect(Self.accents(Self.hits(beats, bars: bars, Self.meter(9, 8), eighths: 1)) == [0, 9, 18, 27])
    }

    /// Where the audio does not say, a bar of three slow beats is nine eighths, the accent on each of Apple's bars.
    @Test func nineEightWithoutTheAudioFollowsApplesBars() {
        let beats = (0..<13).map { Double($0) * 0.6 }
        let bars = [0.6, 2.4, 4.2, 6.0]
        let hits = Self.hits(beats, bars: bars, Self.meter(9, 8))
        #expect(hits.count == 12 * 3 + 1)
        #expect(Self.accents(hits) == [3, 12, 21, 30])
    }

    /// A 9/8 track in three dotted quarters to Apple's bar: nine eighths to the bar, which is Apple's. Counted in
    /// eighths, three to Apple's bar: a click on each of its beats, the accent on every third bar.
    @Test func nineEightHasNineClicksToTheBar() {
        let dotted = (0..<13).map { Double($0) * 0.9 }
        let dottedBars = stride(from: 0, to: 13, by: 3).map { dotted[$0] }
        let cut = Self.hits(dotted, bars: dottedBars, Self.meter(9, 8), eighths: 3)
        #expect(cut.count == 12 * 3 + 1)
        #expect(Self.seconds(cut).enumerated().allSatisfy { abs($0.element - Double($0.offset) * 0.3) < 0.001 })
        #expect(Self.accents(cut) == [0, 9, 18, 27, 36])
        let eighth = (0..<28).map { Double($0) * 0.3 }
        let eighthBars = stride(from: 0, to: 28, by: 3).map { eighth[$0] }
        let kept = Self.hits(eighth, bars: eighthBars, Self.meter(9, 8), eighths: 1)
        #expect(kept.count == eighth.count)
        #expect(zip(Self.seconds(kept), eighth).allSatisfy { abs($0 - $1) < 0.001 })
        #expect(Self.accents(kept) == [0, 9, 18, 27])
    }

    /// Beats of `lengths` seconds each, so many of them, one stretch after the other, from 0.
    private static func stretches(_ lengths: [(seconds: Double, beats: Int)]) -> [Double] {
        lengths.reduce(into: [0.0]) { beats, stretch in
            for _ in 0..<stretch.beats { beats.append(beats.last! + stretch.seconds) }
        }
    }

    /// Where Apple's beat becomes another note for a while, the eighth keeps its length: a 9/8 track counted in quarters
    /// and, for a stretch, in dotted quarters has its eighths evenly spaced throughout.
    @Test(arguments: [(2, 0.5, 0.75), (1, 0.25, 0.5), (3, 0.75, 0.25), (3, 0.75, 0.5), (2, 0.5, 0.25)])
    func nineEightKeepsTheEighthWhereTheBeatChanges(_ eighths: Int, _ usual: Double, _ other: Double) {
        let beats = Self.stretches([(usual, 60), (other, 24), (usual, 60)])
        let times = Self.seconds(Self.hits(beats, bars: [0], Self.meter(9, 8), duration: 200, eighths: eighths))
        #expect(abs(times.last! - beats.last!) < 0.001)
        #expect(zip(times, times.dropFirst()).allSatisfy { abs($1 - $0 - 0.25) < 0.001 })
    }

    /// The accent goes on every nine eighths through the stretch, whatever bars Apple has there.
    @Test func nineEightCountsOnWhereTheBeatChanges() {
        let beats = Self.stretches([(0.75, 60), (0.25, 36), (0.75, 60)])
        let bars = stride(from: 0, to: beats.count, by: 3).map { beats[$0] }
        let hits = Self.hits(beats, bars: bars, Self.meter(9, 8), duration: 200, eighths: 3)
        let accents = Self.accents(hits)
        #expect(accents.first == 0)
        #expect(zip(accents, accents.dropFirst()).allSatisfy { $1 - $0 == 9 })
    }

    /// Not for a few beats, nor for a stretch that is no whole number of eighths, nor for a tempo that moves a little,
    /// nor where the audio does not tell.
    @Test func nineEightKeepsItsReadingOtherwise() {
        func count(_ stretches: [(seconds: Double, beats: Int)], eighths: Int?) -> Int {
            Self.hits(Self.stretches(stretches), bars: [0], Self.meter(9, 8), duration: 200, eighths: eighths).count
        }
        #expect(count([(0.5, 60), (0.75, 8), (0.5, 60)], eighths: 2) == 128 * 2 + 1)
        #expect(count([(0.25, 60), (0.375, 24), (0.25, 60)], eighths: 1) == 144 + 1)
        #expect(count([(0.5, 60), (0.6, 24), (0.5, 60)], eighths: 2) == 144 * 2 + 1)
        #expect(count([(0.5, 60), (0.75, 24), (0.5, 60)], eighths: nil) == 144 * 2 + 1)
    }

    /// Every other meter takes the beats as they come.
    @Test(arguments: [(3, 4), (4, 4), (3, 8), (6, 8), (7, 8), (12, 8), (9, 4), (9, 16)])
    func otherMetersNeverChangeReading(_ count: Int, _ unit: Int) {
        let beats = Self.stretches([(0.5, 60), (0.75, 24), (0.5, 60)])
        let bars = stride(from: 0, to: beats.count, by: 3).map { beats[$0] }
        #expect(Self.hits(beats, bars: bars, Self.meter(count, unit), duration: 200, eighths: 2)
            == Self.hits(beats, bars: bars, Self.meter(count, unit), duration: 200))
    }

    /// The tempo of a 9/8 track counts the dotted quarter, whichever note Apple's beat is.
    @Test(arguments: [(1, 132.0, 44.0), (2, 90, 60), (3, 66, 66)])
    func nineEightTempoIsTheDottedQuarter(_ eighths: Int, _ appleBPM: Double, _ dotted: Double) throws {
        let beats = (0..<60).map { Double($0) * 60 / appleBPM }
        let bars = stride(from: 0, to: 60, by: 3).map { beats[$0] }
        let bpm = try #require(ClickTrack.autoBPM(beats: beats, bars: bars, meter: Meter(beats: 9, unit: 8), eighths: eighths))
        #expect(abs(bpm - dotted) < 0.01)
    }

    /// A track Apple counts in dotted quarters, 4 to its bar: three eighths in each of its beats; 12/8 is its bar, 6/8
    /// half of it.
    @Test func compoundOnBarsOfFourCutsTheBeatsInThree() {
        let beats = (0..<17).map { Double($0) * 0.9 }
        let bars = [0.0, 3.6, 7.2, 10.8, 14.4]
        for (meter, accents) in [(Self.meter(12, 8), [0, 12, 24, 36, 48]), (Self.meter(6, 8), [0, 6, 12, 18, 24, 30, 36, 42, 48])] {
            let hits = Self.hits(beats, bars: bars, meter)
            #expect(hits.count == 49)
            #expect(Self.seconds(hits).enumerated().allSatisfy { abs($0.element - Double($0.offset) * 0.3) < 0.001 })
            #expect(Self.accents(hits) == accents)
        }
    }

    /// A track Apple counts in eighths, 3 or 6 to its bar: a click on each of its beats.
    @Test(arguments: [3, 6])
    func compoundOnFastBarsOfThreeKeepsTheBeats(_ appleBar: Int) {
        let beats = (0..<25).map { Double($0) * 0.375 }
        let bars = stride(from: 0, to: 25, by: appleBar).map { beats[$0] }
        for (meter, accents) in [(Self.meter(6, 8), [0, 6, 12, 18, 24]), (Self.meter(12, 8), [0, 12, 24])] {
            let hits = Self.hits(beats, bars: bars, meter)
            #expect(hits.count == beats.count)
            #expect(zip(Self.seconds(hits), beats).allSatisfy { abs($0 - $1) < 0.001 })
            #expect(Self.accents(hits) == accents)
        }
    }

    /// 3/8 is half a 6/8: the same clicks, the accent every 3, whichever note Apple's beat is.
    @Test(arguments: [(4, 0.9), (3, 0.375), (3, 0.8)])
    func threeEightHasTheClicksOfSixEight(_ appleBar: Int, _ period: Double) {
        let beats = (0..<25).map { Double($0) * period }
        let bars = stride(from: 0, to: 25, by: appleBar).map { beats[$0] }
        let three = Self.hits(beats, bars: bars, Self.meter(3, 8))
        #expect(three.map(\.frame) == Self.hits(beats, bars: bars, Self.meter(6, 8)).map(\.frame))
        #expect(Self.accents(three) == Array(stride(from: 0, to: three.count, by: 3)))
    }

    /// The tempo counts the dotted quarter, whichever note Apple's beat is, so Manual starts from the same clicks.
    @Test(arguments: [(4, 60.0, 60.0), (3, 150, 50), (3, 90, 60)])
    func compoundTempoIsTheDottedQuarter(_ appleBar: Int, _ appleBPM: Double, _ dotted: Double) {
        let beats = (0..<60).map { Double($0) * 60 / appleBPM }
        let bars = stride(from: 0, to: 60, by: appleBar).map { beats[$0] }
        for meter in [Meter(beats: 6, unit: 8), Meter(beats: 12, unit: 8)] {
            let bpm = ClickTrack.autoBPM(beats: beats, bars: bars, meter: meter) ?? 0
            #expect(abs(bpm - dotted) < 0.01)
            let auto = Self.hits(beats, bars: bars, ClickMeter(meter: meter), duration: beats.last!)
            let manual = Self.hits(beats, bars: bars, ClickMeter(meter: meter, bpm: bpm), duration: beats.last!)
            #expect(zip(Self.seconds(auto).prefix(30), Self.seconds(manual).prefix(30)).allSatisfy { abs($0 - $1) < 0.002 })
        }
    }

    /// The meters of the menu, in its order.
    @Test func commonMeters() {
        #expect(Meter.common.map(\.text) == ["2/4", "3/4", "4/4", "5/4", "6/4", "3/8", "6/8", "7/8", "9/8", "12/8"])
    }

    /// The note by the BPM is the beat they count: on a 6/8 track (Apple: 74 a minute) 6/8 counts 49.4 dotted
    /// quarters, 3/4 74 quarters, 7/8 148.2 eighths, 6/4 24.7 dotted halves.
    @Test func beatNoteIsWhatTheBPMCount() throws {
        let cases: [(Int, Int, Int, Bool)] = [(4, 4, 4, false), (3, 4, 4, false), (6, 8, 4, true), (6, 4, 2, true),
                                               (7, 8, 8, false), (3, 8, 8, false), (12, 16, 8, true), (6, 1, 0, true)]
        for (beats, unit, value, dotted) in cases {
            let meter = try #require(Meter(beats: beats, unit: unit))
            #expect(meter.beatNote.value == value && meter.beatNote.dotted == dotted, "\(meter.text)")
            // The note's length in quarters times its BPM is always Apple's tempo in quarters.
            let quarters = (value == 0 ? 8.0 : 4.0 / Double(value)) * (dotted ? 1.5 : 1)
            let bpm = try #require(ClickTrack.autoBPM(beats: (0..<40).map { Double($0) * 60 / 74 }, bars: nil, meter: meter))
            #expect(abs(bpm * quarters - 74) < 0.01, "\(meter.text): \(bpm)")
        }
    }

    /// The tempo's − and + go to the next whole BPM, whatever the decimals.
    @Test func tempoStepsToWholeBPM() {
        #expect(ClickMeter.step(heard: 48.8, up: true) == 49)
        #expect(ClickMeter.step(heard: 48.8, up: false) == 48)
        #expect(ClickMeter.step(heard: 49, up: true) == 50)
        #expect(ClickMeter.step(heard: 49, up: false) == 48)
        #expect(ClickMeter.step(heard: 48.00001, up: false) == 47)
        #expect(ClickMeter.step(heard: 48.96, up: true) == 50)
    }

    /// The click's waveform without a file: one peak per click, the accents higher.
    @Test func peaksFromHits() {
        let hits = [ClickTrack.Hit(frame: 0, accent: true), ClickTrack.Hit(frame: 50_000, accent: false)]
        let peaks = ClickTrack.peaks(hits, frames: 100_000, bins: 10)
        #expect(peaks.count == 10)
        #expect(peaks[0] > peaks[5] && peaks[5] > 0)
        #expect(peaks.enumerated().filter { $0.element > 0 }.map(\.offset) == [0, 5])
    }
}


/// The Live's Auto tempo in the click field: Apple's tempo counted in the typed meter's beat, as in the Studio.
struct LiveAutoBPMTests {
    @Test func countedInTheMetersBeat() {
        #expect(ClickTrack.autoBPM(apple: 120, meter: nil) == 120)
        #expect(ClickTrack.autoBPM(apple: 120, meter: Meter(beats: 4, unit: 4)) == 120)
        #expect(ClickTrack.autoBPM(apple: 74, meter: Meter(beats: 7, unit: 8)) == 148)
        #expect(abs(ClickTrack.autoBPM(apple: 74, meter: Meter(beats: 6, unit: 8)) - 148.0 / 3) < 1e-9)
        #expect(ClickTrack.autoBPM(apple: 120, meter: Meter(beats: 2, unit: 2)) == 60)
    }

    /// The Live starts with the meter and the tempo on Auto; the accent as it was.
    @Test(arguments: [true, false])
    func backToAutoKeepsTheAccent(_ accent: Bool) {
        let typed = ClickMeter(meter: Meter(beats: 7, unit: 8), bpm: 131, accent: accent)
        #expect(typed.withAutoMeterAndTempo() == ClickMeter(accent: accent))
    }
}
