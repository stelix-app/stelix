// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// How much of a song's sound falls on each pitch class, C = 0 … B = 11, counted on the semitones of its tuning
/// reading. Twelve weights, or none.
public struct PitchClassProfile: Codable, Sendable, Equatable {
    public static let empty = PitchClassProfile(weights: [])

    public let weights: [Double]

    public init(weights: [Double]) {
        self.weights = weights.count == 12 ? weights : []
    }
}

/// A song tuned near the edge of a semitone, as an E 48 cents sharp, is also an F 52 cents flat. The tuning reading
/// says "+48" and counts from E; the key analysis, which works on its own, may name F, and the panel would show F with
/// +48: a semitone too high. Near the edge, the key named and its neighbour across the edge are weighed against the
/// reading's notes, with the major and minor key profiles of Krumhansl and Kessler, and the one that fits goes.
public enum KeyCheck {
    /// Cents from 440 past which the two names are both plausible. Under it the analysis is never second-guessed.
    public static let edge = 35.0
    /// How much better the neighbour must fit: a close call keeps the analysis.
    static let margin = 0.1

    static let major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    static let minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    /// `key` on the grid `tuning` counts from.
    public static func key(_ key: MusicalKey, tuning: Tuning, notes: PitchClassProfile) -> MusicalKey {
        guard abs(tuning.cents) > edge, notes.weights.count == 12 else { return key }
        // Sharp of the grid, the analysis may have named the semitone above; flat, the one below.
        let neighbour = MusicalKey(pitchClass: key.pitchClass + (tuning.cents > 0 ? -1 : 1), mode: key.mode,
                                   spelling: key.spelling)
        let named = fit(key, notes.weights), other = fit(neighbour, notes.weights)
        return other > named + margin ? neighbour : key
    }

    /// The correlation of the notes with the key's profile.
    static func fit(_ key: MusicalKey, _ weights: [Double]) -> Double {
        let profile = key.mode == .major ? major : minor
        let rotated = (0..<12).map { weights[(key.pitchClass + $0) % 12] }
        return correlation(rotated, profile)
    }

    private static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let meanA = a.reduce(0, +) / 12, meanB = b.reduce(0, +) / 12
        var product = 0.0, squaresA = 0.0, squaresB = 0.0
        for i in 0..<12 {
            product += (a[i] - meanA) * (b[i] - meanB)
            squaresA += (a[i] - meanA) * (a[i] - meanA)
            squaresB += (b[i] - meanB) * (b[i] - meanB)
        }
        let scale = (squaresA * squaresB).squareRoot()
        return scale > 0 ? product / scale : 0
    }
}
