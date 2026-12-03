// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// The note of Stelix's own click, from C2 to C7, with Logic's octaves: C3 is the middle C, A3 is 440 Hz.
public struct ClickPitch: Codable, Sendable, Equatable, Hashable {
    public static let range: ClosedRange<Int> = 48...108
    /// B4 and G5, 988 and 1568 Hz: short, bright and above most of the music.
    public static let beat = ClickPitch(midi: 83)
    public static let accent = ClickPitch(midi: 91)

    public let midi: Int

    /// Values outside `range` are clamped to it.
    public init(midi: Int) {
        self.midi = min(max(midi, Self.range.lowerBound), Self.range.upperBound)
    }

    /// A line from the other process, or a stored one, could carry any integer.
    public init(from decoder: any Decoder) throws {
        self.init(midi: try decoder.singleValueContainer().decode(Int.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(midi)
    }

    /// What the user typed: a letter or "do", "re"…, a sharp or a flat as a sign or a word, the octave. `nil` for
    /// anything else, including notes outside `range`: those are refused, not clamped.
    public init?(typed text: String) {
        var rest = text.lowercased()
        for (word, sign) in [("diesis", "#"), ("sharp", "#"), ("♯", "#"), ("bemolle", "b"), ("flat", "b"), ("♭", "b")] {
            rest = rest.replacingOccurrences(of: word, with: sign)
        }
        rest.removeAll(where: \.isWhitespace)
        // The syllables first: "si4" is not a letter with something after it.
        guard let (start, pitch) = (Self.syllables + Self.letters).first(where: { rest.hasPrefix($0.0) }) else { return nil }
        rest.removeFirst(start.count)
        var alteration = 0
        if let sign = rest.first, sign == "#" || sign == "b" {
            alteration = sign == "#" ? 1 : -1
            rest.removeFirst()
        }
        guard rest.count == 1, let octave = rest.first?.wholeNumberValue else { return nil }
        let midi = (octave + 2) * 12 + pitch + alteration
        guard Self.range.contains(midi) else { return nil }
        self.init(midi: midi)
    }

    private static let syllables = [("do", 0), ("re", 2), ("mi", 4), ("fa", 5), ("sol", 7), ("la", 9), ("si", 11)]
    private static let letters = [("c", 0), ("d", 2), ("e", 4), ("f", 5), ("g", 7), ("a", 9), ("b", 11)]
    private static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    public var frequency: Double { 440 * pow(2, Double(midi - 69) / 12) }

    /// "C#4", with the sign a file name can have.
    public var name: String { "\(Self.names[midi % 12])\(midi / 12 - 2)" }

    public var canRaise: Bool { midi < Self.range.upperBound }
    public var canLower: Bool { midi > Self.range.lowerBound }

    /// One semitone up; stays at the top.
    public func raised() -> ClickPitch { ClickPitch(midi: midi + 1) }

    /// One semitone down; stays at the bottom.
    public func lowered() -> ClickPitch { ClickPitch(midi: midi - 1) }
}

/// The notes of Stelix's own click.
public struct ClickNotes: Codable, Sendable, Equatable, Hashable {
    public var beat: ClickPitch
    public var accent: ClickPitch

    public init(beat: ClickPitch = .beat, accent: ClickPitch = .accent) {
        self.beat = beat
        self.accent = accent
    }
}
