// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// The Live's tuning, from a reading every `LiveTuningWindow.hop`: shown once two readings in a row agree, then refined
/// by every reading near it, as the mean of the last `memory` readings that agree with it. A reading scatters by a cent
/// or two: the mean settles on the song's tuning instead of keeping the first two. As the key, it goes when two of the
/// last three readings are away from it, more than `away` cents off or unsure: another song began without a pause
/// between (a gapless album, a crossfade), or this one no longer reads; the next tuning shows after two readings that
/// agree. Two new readings in a row a little off, agreeing with each other, move it. Distances and means are on the
/// circle of a semitone: +49 and -49 cents are 2 apart.
public struct TuningFollower: Sendable, Equatable {
    /// Cents.
    public static let agreement = 3.0
    /// Readings in the mean: a minute of them, so a slow drift (a live recording) is followed.
    public static let memory = 30
    /// Cents: a reading farther than this from the shown tuning is away from it. Over `agreement`, so the scatter of
    /// readings in one song does not hide it.
    public static let away = 5.0
    public static let leaveWindow = 3
    public static let leaveAway = 2

    public private(set) var shown: Tuning?
    /// The reading before, waiting for one that agrees with it.
    private var last: Tuning?
    /// The readings behind `shown`, oldest first.
    private var agreeing: [Tuning] = []
    /// Since `shown` was set, whether each of the last `leaveWindow` readings was away from it.
    private var awayFromShown: [Bool] = []

    public init() {}

    public mutating func observe(_ reading: Tuning?) -> Tuning? {
        if let shown {
            awayFromShown.append(reading.map { Self.distance(shown, $0) > Self.away } ?? true)
            if awayFromShown.count > Self.leaveWindow { awayFromShown.removeFirst() }
            if awayFromShown.filter({ $0 }).count >= Self.leaveAway {
                reset()
                last = reading
                return nil
            }
        }
        guard let reading else {
            last = nil
            return shown
        }
        if let shown, Self.distance(shown, reading) <= Self.agreement {
            agreeing.append(reading)
            if agreeing.count > Self.memory { agreeing.removeFirst() }
            last = nil
        } else if let last, Self.distance(last, reading) <= Self.agreement {
            agreeing = [last, reading]
            self.last = nil
            awayFromShown = []
        } else {
            last = reading
            return shown
        }
        shown = Self.mean(agreeing)
        return shown
    }

    /// The panel reopened with no pause since it closed: the tuning shown before stays, and the readings from now on
    /// judge it as after any other (what was away before the close, or waiting for a second reading, is forgotten).
    public mutating func resume() {
        last = nil
        awayFromShown = []
    }

    public mutating func reset() {
        shown = nil
        last = nil
        agreeing = []
        awayFromShown = []
    }

    private static func distance(_ a: Tuning, _ b: Tuning) -> Double { abs(Tuning(cents: a.cents - b.cents).cents) }

    /// On the circle: the angle of the summed unit vectors.
    private static func mean(_ readings: [Tuning]) -> Tuning {
        var x = 0.0, y = 0.0
        for reading in readings {
            x += cos(2 * .pi * reading.cents / 100)
            y += sin(2 * .pi * reading.cents / 100)
        }
        return Tuning(cents: atan2(y, x) / (2 * .pi) * 100)
    }
}

/// The audio the Live reads the tuning from: the music since the last pause, at most `seconds`, every `hop`, only with
/// the panel open (or a tuning chosen). From `minimumMusic` on, as the key: the first tuning shows about two seconds
/// later, when a second reading agrees.
public enum LiveTuningWindow {
    public static let seconds = 20.0
    /// Generated songs read within 3 cents 95-100% of the time on 6 s; what does not read yet reads as the window grows.
    public static let minimumMusic = 6.0
    public static let hop = 2.0

    /// Seconds to read, ending `delay` before the newest input (what is heard), or `nil` under `minimumMusic`.
    public static func music(available: Double, sincePause: Double?, delay: Double) -> Double? {
        let music = min(seconds, min(available, sincePause ?? .infinity) - delay)
        return music >= minimumMusic ? music : nil
    }
}
