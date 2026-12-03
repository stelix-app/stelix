// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// How fast the Studio plays, in percent, from 20 to 200; 100 is the track as it is. The pitch never
/// changes with it (time stretch, not tape). At 100 the audio does not go through a time pitch for it.
public struct Speed: Sendable, Equatable, Hashable {
    public static let range: ClosedRange<Int> = 20...200
    /// What one arrow moves; the arrows snap to multiples of it.
    public static let step = 5
    private static let pitchStep = 512.0
    public static let normal = Speed(percent: 100)

    public let percent: Int

    /// Values outside `range` are clamped to it.
    public init(percent: Int) {
        self.percent = min(max(percent, Self.range.lowerBound), Self.range.upperBound)
    }

    /// What the user typed in the panel's field: a whole number, optionally followed by "%". `nil` for
    /// anything else, including values outside `range`: those are refused, not clamped.
    public init?(typed text: String) {
        var rest = Substring(text.trimmingCharacters(in: .whitespaces))
        if rest.hasSuffix("%") { rest = rest.dropLast() }
        rest = Substring(rest.trimmingCharacters(in: .whitespaces))
        guard !rest.isEmpty, rest.count <= 3, rest.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(rest), Self.range.contains(value) else { return nil }
        self.init(percent: value)
    }

    public var isNormal: Bool { percent == 100 }
    public var canRaise: Bool { percent < Self.range.upperBound }
    public var canLower: Bool { percent > Self.range.lowerBound }
    /// What the time pitch plays: 0.75 at 75%. It moves `pitchStep` frames at a time, and what they cost in the file
    /// is whole frames: at any other rate it would play the nearest of these all the same, and drift from the
    /// click, the cursor and the saved file's length along the track (measured: 1 s in 4 minutes at 20%).
    public var factor: Double { (Double(percent) / 100 * Self.pitchStep).rounded() / Self.pitchStep }

    /// The next multiple of `step` above; stays at 200.
    public func raised() -> Speed { Speed(percent: (percent / Self.step + 1) * Self.step) }

    /// The next multiple of `step` below; stays at 20.
    public func lowered() -> Speed {
        let below = percent % Self.step == 0 ? percent - Self.step : percent / Self.step * Self.step
        return Speed(percent: below)
    }

    /// In the name of a saved stem (`SavedFileName`), after the semitones: `nil` at 100, "75%".
    public var fileTag: String? {
        isNormal ? nil : "\(percent)%"
    }
}
