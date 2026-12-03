// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// A time signature, `beats`/`unit`: 4/4, 3/8, 11/16. The click sounds on every unit (every eighth in 3/8), the
/// first of every `beats` accented.
public struct Meter: Codable, Sendable, Equatable, Hashable {
    public static let beatsRange: ClosedRange<Int> = 1...32
    public static let units: [Int] = [1, 2, 4, 8, 16, 32]

    public let beats: Int
    public let unit: Int

    /// `nil` outside `beatsRange` or with a unit that is not a power of 2 up to 32.
    public init?(beats: Int, unit: Int) {
        guard Self.beatsRange.contains(beats), Self.units.contains(unit) else { return nil }
        self.beats = beats
        self.unit = unit
    }

    /// What the user typed in one of the two fields: a whole number of 1 or 2 digits. `nil` for anything else.
    public static func number(typed text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespaces)
        guard !digits.isEmpty, digits.count <= 2, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    /// 6, 9, 12… over any unit (6/8, 9/8, 12/8, 6/4, 12/16): felt in dotted beats, three units each. 3/8 and 3/4
    /// are simple: three beats.
    public var isCompound: Bool { beats > 3 && beats % 3 == 0 }

    /// How many units the meter's beat is, the one BPM count on a metronome: one in a simple meter (the quarter in
    /// 4/4, the eighth in 8/8), three in a compound one (the dotted quarter in 6/8).
    public var beatUnits: Int { isCompound ? 3 : 1 }

    /// The note the click's BPM count, as the fraction of a whole note it is (4: a quarter, 8: an eighth; 0: a
    /// breve), dotted in a compound meter: the quarter in 4/4, the eighth in 7/8, the dotted quarter in 6/8, the
    /// dotted half in 6/4 (shown by the BPM, so they are not mistaken for Apple's).
    public var beatNote: (value: Int, dotted: Bool) { isCompound ? (unit / 2, true) : (unit, false) }

    /// How the typed meter sits on Apple's beats: how many units in one of them, and whether the typed bar lines
    /// up with Apple's bars (`appleBar` beats long).
    public struct Fit: Sendable, Equatable {
        /// Below 1: one unit every `1 ÷ this` beats.
        public let unitsPerBeat: Double
        /// The typed bar is Apple's, or divides it: the count starts again at each of Apple's bars.
        public let restartsOnApplesBars: Bool
        /// The typed bar is a whole number of Apple's bars, or divides one.
        public let fits: Bool
        /// How many of Apple's bars the typed bar is, where it is a whole number of them, or 1.
        public var applesBars = 1
    }

    /// Nine eighths, the meter whose eighths the audio tells (`BeatSubdivision`).
    var isNineEight: Bool { beats == 9 && unit == 8 }

    /// Above this many of Apple's beats a minute, on its bars of 3 or 6, its beat in 3/8, 6/8, 9/8 and 12/8 is an eighth.
    static let eighthAboveBPM = 130.0

    /// Apple's beat is taken to be a quarter note, so the unit is the bottom number's note: quarters in 6/4, eighths
    /// in 7/8, sixteenths in 11/16 (6/4 must click quarters; reading Apple's beat as a dotted one made 6/4 sound like
    /// 6/8). Not in 3/8, 6/8 and 12/8, where Apple counts some tracks in eighths, some in quarters, some in dotted
    /// quarters (`eighthsPerBeat`), nor in 9/8, where the audio tells which (`eighths`). Apple's bars only place the accent: a typed bar as long as Apple's, or a part of
    /// it, starts again at each of them; one a whole number of them long counts from the first. `appleBPM`: Apple's
    /// beats a minute. `eighths`: how many Apple's beat is where the audio tells, for 9/8 alone.
    public func fit(appleBar: Int?, appleBPM: Double? = nil, eighths: Int? = nil) -> Fit {
        let told = isNineEight ? eighths.map(Double.init) : nil
        let perBeat = told ?? eighthsPerBeat(appleBar: appleBar, appleBPM: appleBPM) ?? Double(unit) / 4
        let length = Double(beats) / perBeat
        if let appleBar, appleBar > 0, length == length.rounded(), length >= 1 {
            let barBeats = Int(length)
            if appleBar % barBeats == 0 { return Fit(unitsPerBeat: perBeat, restartsOnApplesBars: true, fits: true) }
            if barBeats % appleBar == 0 {
                return Fit(unitsPerBeat: perBeat, restartsOnApplesBars: false, fits: true, applesBars: barBeats / appleBar)
            }
        }
        return Fit(unitsPerBeat: perBeat, restartsOnApplesBars: false, fits: false)
    }

    /// In 3/8, 6/8 and 12/8, one family of eighths, how many Apple's beat is: three (a dotted quarter) when its bar is
    /// not a multiple of 3, as a bar of 4 holds no whole number of 6/8 bars in quarters; on bars of 3 or 6 one (an
    /// eighth) when the beats are fast, two (a quarter) otherwise. In 9/8, for where the audio does not tell, the same on
    /// bars of 3 or 6 except that a slower beat is three, as a bar of three quarters is no 9/8 bar; `nil` on any other.
    /// `nil` in any other meter or without bars.
    private func eighthsPerBeat(appleBar: Int?, appleBPM: Double?) -> Double? {
        guard unit == 8, [3, 6, 9, 12].contains(beats), let appleBar, appleBar > 0 else { return nil }
        if isNineEight {
            guard appleBar % 3 == 0, let appleBPM else { return nil }
            return appleBPM > Self.eighthAboveBPM ? 1 : 3
        }
        if appleBar % 3 != 0 { return 3 }
        guard let appleBPM else { return nil }
        return appleBPM > Self.eighthAboveBPM ? 1 : 2
    }

    public var text: String { "\(beats)/\(unit)" }

    /// The meters of the panel's menu; any other is typed.
    public static let common: [Meter] = [(2, 4), (3, 4), (4, 4), (5, 4), (6, 4), (3, 8), (6, 8), (7, 8), (9, 8), (12, 8)]
        .compactMap { Meter(beats: $0.0, unit: $0.1) }
}

/// How the Studio's click counts: the meter in two fields, at first Apple's (`meter` `nil`);
/// the tempo Auto, Apple's beats (`bpm` `nil`), or Manual, a fixed tempo typed in BPM. Manual starts from Apple's
/// first bar.
public struct ClickMeter: Codable, Sendable, Equatable, Hashable {
    public static let auto = ClickMeter()
    /// A typed Manual tempo, in BPM of the track as it is (100%).
    public static let bpmRange: ClosedRange<Double> = 20...400

    /// The Manual tempos that can be typed at `speed`, as heard, in whole BPM: those of a track within `bpmRange`.
    public static func heardRange(at speed: Speed) -> ClosedRange<Double> {
        (bpmRange.lowerBound * speed.factor).rounded(.up)...(bpmRange.upperBound * speed.factor).rounded(.down)
    }

    /// `nil`: the bars Apple found.
    public var meter: Meter?
    /// `nil`: Apple's beats (Auto). Otherwise the track's tempo at 100%, in the meter's beats per minute
    /// (`Meter.beatUnits`: the quarter in 4/4, the eighth in 8/8, the dotted quarter in 6/8); clamped to `bpmRange`.
    public var bpm: Double?
    /// The first click of a bar is higher; off, all the clicks are alike (for the tracks where
    /// Apple misses a change of meter).
    public var accent: Bool

    public init(meter: Meter? = nil, bpm: Double? = nil, accent: Bool = true) {
        self.meter = meter
        self.bpm = bpm.map { min(max($0, Self.bpmRange.lowerBound), Self.bpmRange.upperBound) }
        self.accent = accent
    }

    /// Apple's beats and bars, as found, with the accent.
    public var isAuto: Bool { meter == nil && bpm == nil && accent }

    /// Apple's meter and tempo, the accent as it is.
    public func withAutoMeterAndTempo() -> ClickMeter { ClickMeter(accent: accent) }

    /// The tempo's − and +: the next whole BPM below or above `heard`, read to one decimal as the field shows it.
    public static func step(heard: Double, up: Bool) -> Double {
        let shown = (heard * 10).rounded() / 10
        return up ? shown.rounded(.down) + 1 : shown.rounded(.up) - 1
    }
}

extension Meter {
    /// The meter Apple found: as many beats as most of its bars have (4 in 4/4, 3 in 3/4), over 4; 4/4 without
    /// bars.
    public static func detected(beats: [Double], bars: [Double]?) -> Meter {
        Meter(beats: beatsPerBar(beats: beats, bars: bars) ?? 4, unit: 4) ?? Meter(beats: 4, unit: 4)!
    }

    /// How many beats most of Apple's bars have; `nil` with fewer than two bars.
    public static func beatsPerBar(beats: [Double], bars: [Double]?) -> Int? {
        let beats = beats.filter(\.isFinite).sorted()
        let bars = (bars ?? []).filter(\.isFinite).sorted()
        var counts: [Int: Int] = [:]
        for (start, end) in zip(bars, bars.dropFirst()) {
            let count = beats.filter { $0 >= start - 0.03 && $0 < end - 0.03 }.count
            if beatsRange.contains(count) { counts[count, default: 0] += 1 }
        }
        return counts.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key
    }
}
