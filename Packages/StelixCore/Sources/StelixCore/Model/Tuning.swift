// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// How the tuning control shows its number: the tuning that is heard, in Hz, or the offset, in cents.
public enum TuningUnit: String, Sendable, CaseIterable {
    case hertz, cents
}

/// A song's tuning as read from its spectrum: how far its A is from 440 Hz, in cents. It is read modulo a
/// semitone, so it lies in (-50, 50]: a song tuned to A = 415 Hz reads as about -0.7 cents, a semitone lower in name.
public struct Tuning: Codable, Sendable, Equatable {
    public static let referenceHertz = 440.0

    public let cents: Double

    /// Any value, wrapped into (-50, 50].
    public init(cents: Double) {
        var wrapped = fmod(cents, 100)
        if wrapped > 50 { wrapped -= 100 }
        if wrapped <= -50 { wrapped += 100 }
        self.cents = wrapped
    }

    public var hertz: Double { Self.hertz(cents: cents) }

    /// To the whole cent: a reading is good to about half a cent, so the panel does not show tenths it cannot vouch for.
    public var toTheCent: Tuning { Tuning(cents: cents.rounded()) }

    /// The song as heard when nothing moves it.
    public var heard: HeardTuning { HeardTuning(cents: cents) }

    /// The tuning heard with `offset` applied.
    public func heardHertz(_ offset: PitchOffset) -> Double {
        Self.hertz(cents: cents + offset.cents)
    }

    static func hertz(cents: Double) -> Double { referenceHertz * pow(2, cents / 1200) }
    static func cents(hertz: Double) -> Double { 1200 * log2(hertz / referenceHertz) }
}

/// How far the engine moves a song from its own tuning, in tenths of a cent: what makes it heard at the tuning the
/// user chose. Up to ±100 cents, which brings a song at one edge of a semitone to the other. The drums and the click
/// are never moved.
public struct PitchOffset: Sendable, Equatable, Hashable {
    public static let range: ClosedRange<Int> = -1_000...1_000
    public static let zero = PitchOffset(tenths: 0)

    /// Tenths of a cent.
    public let tenths: Int

    /// Values outside `range` are clamped to it.
    public init(tenths: Int) {
        self.tenths = min(max(tenths, Self.range.lowerBound), Self.range.upperBound)
    }

    /// Rounded to a tenth of a cent, then clamped.
    public init(cents: Double) {
        self.init(tenths: Int((cents * 10).rounded()))
    }

    public var cents: Double { Double(tenths) / 10 }
    public var isZero: Bool { tenths == 0 }

    /// In the name of a saved stem (`SavedFileName`): `nil` at zero, "+32ct", "-15ct", and the tenth when there is one,
    /// "+31.8ct", "-0.3ct": two offsets never share a name. A plain hyphen and a point: it is a file name.
    public var fileTag: String? {
        guard !isZero else { return nil }
        let sign = tenths > 0 ? "+" : "-"
        let size = abs(tenths)
        return size % 10 == 0 ? "\(sign)\(size / 10)ct" : "\(sign)\(size / 10).\(size % 10)ct"
    }
}

/// The tuning heard, as the panel shows and sets it: cents from A = 440, from -50 to +50 in tenths, the same limits
/// (427.47 to 452.89 Hz) for every song. Past them a song is nearer the next semitone: that is the transpose's job.
public struct HeardTuning: Sendable, Equatable, Hashable {
    public static let range: ClosedRange<Int> = -500...500
    public static let at440 = HeardTuning(tenths: 0)

    /// Tenths of a cent from 440.
    public let tenths: Int

    /// Values outside `range` are clamped to it.
    public init(tenths: Int) {
        self.tenths = min(max(tenths, Self.range.lowerBound), Self.range.upperBound)
    }

    /// Rounded to a tenth of a cent, then clamped.
    public init(cents: Double) {
        self.init(tenths: Int((cents * 10).rounded()))
    }

    public var cents: Double { Double(tenths) / 10 }
    public var hertz: Double { Tuning.hertz(cents: cents) }

    /// What the engine plays to make `song` heard at this tuning.
    public func offset(from song: Tuning) -> PitchOffset {
        PitchOffset(tenths: tenths - Int((song.cents * 10).rounded()))
    }

    /// A typed value only a little past the limit, as "+50.04 ct", is the limit; anything further is refused.
    private static let typedSlack = 0.05

    /// What the user typed: "440", "440 Hz", "432,5", "+32 ct", "-15", "−15 ct" (the minus the field shows). "hz" is
    /// the A in hertz, "ct", "cent" or "c" cents from 440; without a suffix the number is in the unit shown. `nil` for
    /// anything else and past the limits: refused, not clamped.
    public init?(typed text: String, unit: TuningUnit) {
        var rest = text.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "\u{2212}", with: "-").replacingOccurrences(of: ",", with: ".")
        var typedUnit = unit
        for (suffix, meaning) in [("cents", TuningUnit.cents), ("cent", .cents), ("ct", .cents), ("hz", .hertz),
                                  ("c", .cents)] where rest.hasSuffix(suffix) {
            rest = String(rest.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            typedUnit = meaning
            break
        }
        guard let number = Self.number(rest) else { return nil }
        let cents: Double
        switch typedUnit {
        case .cents:
            cents = number
        case .hertz:
            guard number > 0 else { return nil }
            cents = Tuning.cents(hertz: number)
        }
        guard abs(cents) <= 50 + Self.typedSlack else { return nil }
        self.init(cents: cents)
    }

    /// A plain decimal with an optional sign: no exponent, no spaces, no "inf".
    private static func number(_ text: String) -> Double? {
        var digits = Substring(text)
        if let first = digits.first, first == "+" || first == "-" { digits = digits.dropFirst() }
        guard digits.contains(where: \.isNumber), digits.filter({ $0 == "." }).count <= 1,
              digits.allSatisfy({ $0 == "." || ($0.isASCII && $0.isNumber) }) else { return nil }
        return Double(text)
    }

    /// Between two hertz the arrow goes to the next whole one; this close to a whole one, it counts as on it.
    private static let wholeHertzSlack = 0.02

    /// One step: a cent, or in Hz to the next whole hertz; past the last whole hertz the limit itself; `nil` at it.
    private func step(up: Bool, unit: TuningUnit) -> HeardTuning? {
        let end = up ? Self.range.upperBound : Self.range.lowerBound
        guard tenths != end else { return nil }
        guard unit == .hertz else { return HeardTuning(tenths: tenths + (up ? 10 : -10)) }
        let whole = hertz.rounded()
        let target = abs(hertz - whole) > Self.wholeHertzSlack ? (up ? hertz.rounded(.up) : hertz.rounded(.down))
            : whole + (up ? 1 : -1)
        let cents = Tuning.cents(hertz: target)
        return abs(cents) > 50 + Self.typedSlack ? HeardTuning(tenths: end) : HeardTuning(cents: cents)
    }

    /// One step up; stays at the limit.
    public func raised(unit: TuningUnit) -> HeardTuning { step(up: true, unit: unit) ?? self }
    /// One step down; stays at the limit.
    public func lowered(unit: TuningUnit) -> HeardTuning { step(up: false, unit: unit) ?? self }
    public func canRaise(unit: TuningUnit) -> Bool { step(up: true, unit: unit) != nil }
    public func canLower(unit: TuningUnit) -> Bool { step(up: false, unit: unit) != nil }
}

/// The tuning control's state: the song's tuning as read, the tuning the user chose if any, and the offset the engine
/// plays. Untouched, the song is heard as it is and each new song too, as with the tempo. Chosen, the heard tuning
/// stays from song to song and the offset follows each one; between two songs, until the new one is read, the offset
/// of the one before stays.
public struct TuningSetting: Sendable, Equatable {
    /// To the cent, as the panel shows it.
    public private(set) var song: Tuning?
    public private(set) var chosen: HeardTuning?
    public private(set) var offset: PitchOffset = .zero

    public init() {}

    public var isChosen: Bool { chosen != nil }
    /// What the panel shows; `nil` while neither the song nor a choice says it.
    public var heard: HeardTuning? { chosen ?? song?.heard }

    public mutating func read(_ reading: Tuning?) {
        song = reading?.toTheCent
        update()
    }

    public mutating func choose(_ tuning: HeardTuning) {
        chosen = tuning
        update()
    }

    public mutating func backToTheSong() {
        chosen = nil
        update()
    }

    private mutating func update() {
        guard let chosen else {
            offset = .zero
            return
        }
        if let song { offset = chosen.offset(from: song) }
    }
}

/// What the time pitch plays: the transpose and the tuning offset together, in tenths of a cent. At 0 the audio does
/// not go through the time pitch at all.
public struct PitchShift: Sendable, Equatable, Hashable {
    public static let off = PitchShift(tenths: 0)

    /// Tenths of a cent: semitones × 1000 plus the offset's tenths.
    public let tenths: Int

    public init(tenths: Int) {
        self.tenths = tenths
    }

    public init(transpose: Transpose, offset: PitchOffset) {
        self.init(tenths: transpose.semitones * 1000 + offset.tenths)
    }

    public var cents: Double { Double(tenths) / 10 }
    public var isOff: Bool { tenths == 0 }
}
