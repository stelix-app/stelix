// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// The drawn waves of the welcome window: a song, and the four stems inside it. The heights of their
/// bars, as fractions of the wave's own; the same ones every time.
public enum WelcomeWave: Sendable {
    case mix, vocals, drums, bass, other

    public func heights(seed: Int, count: Int = 170) -> [Double] {
        var random = seed * 7919
        return (0..<count).map { index in
            random = random * 16807 % 2147483647
            let envelope = envelope(Double(index) / Double(count))
            return envelope * (0.65 + 0.35 * Double(random) / 2147483647)
        }
    }

    private func envelope(_ x: Double) -> Double {
        switch self {
        case .mix: 0.45 + 0.4 * abs(sin(9 * x)) + 0.15 * sin(41 * x)
        case .vocals: max(0.04, sin(17 * x + 0.6)) * (0.6 + 0.4 * pow(sin(63 * x), 2))
        case .drums: 0.12 + 0.88 * pow(abs(cos(75 * x)), 9)
        case .bass: 0.42 + 0.3 * abs(sin(28 * x))
        case .other: 0.25 + 0.5 * pow(sin(6.2 * x + 0.4), 2)
        }
    }
}
