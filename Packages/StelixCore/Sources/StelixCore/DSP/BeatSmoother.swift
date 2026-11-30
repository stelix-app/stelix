// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// Apple's beats, as many, moved a little so the tempo changes evenly (Gabriele, 30/11: "if the track slows down
/// the click slows down, if it speeds up the click speeds up", without the click slowing too much and then
/// catching up all at once). Minimises
///
///     Σ ((x_i − a_i) ÷ g_i)²  +  evenness × Σ ((x_{i+1} − 2 x_i + x_{i−1}) ÷ g_i)²
///
/// (a: Apple's beats, g: the gap around each), each beat at most `reach` of its gap from Apple's, the first and
/// the last where they are. A steady tempo stays exactly as it is.
///
/// Measured on 30/11 (piani/2026-11-30-click-rubato.md): on a piano-only track against the beats Apple finds on
/// the whole band, 97.2% of the beats right instead of 96.9% and 20.4 ms off instead of 21.5; on rubato test
/// tracks with known beats, 4.0–4.6 ms off instead of 5.3–6.2 and the largest jump of tempo halved. A tracker
/// following the stems' onsets did worse (76.7%), and weighing the onsets added nothing.
public enum BeatSmoother {
    /// How much an uneven change of tempo costs against moving a beat.
    static let evenness = 0.5
    /// The farthest a beat moves, as a fraction of its gap.
    static let reach = 0.12

    public static func smooth(beats: [Double], bars: [Double]) -> (beats: [Double], bars: [Double]) {
        let n = beats.count
        guard n >= 5, beats.allSatisfy(\.isFinite), zip(beats, beats.dropFirst()).allSatisfy({ $0 < $1 }) else {
            return (beats, bars)
        }
        let gaps = zip(beats, beats.dropFirst()).map { $1 - $0 }
        let around = (0..<n).map { i -> Double in
            if i == 0 { return gaps[0] }
            if i == n - 1 { return gaps[n - 2] }
            return (gaps[i - 1] + gaps[i]) / 2
        }
        var pinned = [Bool](repeating: false, count: n)
        pinned[0] = true
        pinned[n - 1] = true
        var x = beats
        // A beat pushed past its reach is held there, and the others solved again.
        for _ in 0..<4 {
            x = solve(beats, around: around, pinned: pinned, at: x)
            var clamped = false
            for i in 0..<n where !pinned[i] {
                let limit = around[i] * reach
                let bounded = min(max(x[i], beats[i] - limit), beats[i] + limit)
                if bounded != x[i] {
                    x[i] = bounded
                    pinned[i] = true
                    clamped = true
                }
            }
            if !clamped { break }
        }
        // A beat that did not really move is Apple's, to the last digit.
        for i in 0..<n where abs(x[i] - beats[i]) < 1e-9 { x[i] = beats[i] }
        guard zip(x, x.dropFirst()).allSatisfy({ $0 < $1 }) else { return (beats, bars) }
        return (x, moved(bars, from: beats, to: x))
    }

    /// The pentadiagonal system, by elimination along its band (it is diagonally dominant enough not to need
    /// pivoting). Pinned beats keep their value in `at`.
    private static func solve(_ apple: [Double], around: [Double], pinned: [Bool], at current: [Double]) -> [Double] {
        let n = apple.count
        // band[r][c − r + 2] for c in r−2...r+2.
        var band = [[Double]](repeating: [0, 0, 0, 0, 0], count: n)
        var rhs = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let weight = 1 / (around[i] * around[i])
            band[i][2] += weight
            rhs[i] += weight * apple[i]
        }
        for i in 1..<(n - 1) {
            let c = evenness / (around[i] * around[i])
            let rows = [i - 1, i, i + 1], signs = [1.0, -2.0, 1.0]
            for (p, sp) in zip(rows, signs) {
                for (q, sq) in zip(rows, signs) { band[p][q - p + 2] += c * sp * sq }
            }
        }
        for i in 0..<n where pinned[i] {
            band[i] = [0, 0, 1, 0, 0]
            rhs[i] = current[i]
        }
        for i in 0..<n {
            let pivot = band[i][2]
            for r in (i + 1)..<min(i + 3, n) {
                let factor = band[r][i - r + 2] / pivot
                guard factor != 0 else { continue }
                for c in i..<min(i + 3, n) { band[r][c - r + 2] -= factor * band[i][c - i + 2] }
                rhs[r] -= factor * rhs[i]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for i in stride(from: n - 1, through: 0, by: -1) {
            var sum = rhs[i]
            for c in (i + 1)..<min(i + 3, n) { sum -= band[i][c - i + 2] * x[c] }
            x[i] = sum / band[i][2]
        }
        return x
    }

    /// Each bar on one of the old beats moves with it; any other stays.
    private static func moved(_ bars: [Double], from old: [Double], to new: [Double]) -> [Double] {
        bars.map { bar in
            var low = 0, high = old.count - 1
            while low < high {
                let middle = (low + high) / 2
                if old[middle] < bar { low = middle + 1 } else { high = middle }
            }
            let near = [low - 1, low].filter { old.indices.contains($0) }.min { abs(old[$0] - bar) < abs(old[$1] - bar) }!
            return abs(old[near] - bar) <= ClickTrack.barTolerance ? new[near] : bar
        }
    }
}
