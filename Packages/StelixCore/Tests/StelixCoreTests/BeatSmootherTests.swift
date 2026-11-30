// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

struct BeatSmootherTests {
    private static func beats(gaps: [Double], from start: Double = 1) -> [Double] {
        gaps.reduce(into: [start]) { $0.append($0.last! + $1) }
    }

    private static func largestJump(_ beats: [Double]) -> Double {
        let gaps = zip(beats, beats.dropFirst()).map { $1 - $0 }
        return zip(gaps, gaps.dropFirst()).map { abs(log($1 / $0)) }.max() ?? 0
    }

    /// A steady track stays exactly as Apple heard it.
    @Test func aSteadyTempoStays() {
        let steady = Self.beats(gaps: Array(repeating: 0.5, count: 40))
        let smoothed = BeatSmoother.smooth(beats: steady, bars: [steady[0], steady[4]])
        #expect(zip(smoothed.beats, steady).allSatisfy { abs($0 - $1) < 1e-9 })
        #expect(smoothed.bars == [steady[0], steady[4]])
    }

    /// Like the ballad heard on 30/11 at 2:20: the gaps jump from 0.93 to 0.76 s in one beat. The jump is spread
    /// over a few beats; as many beats, none far from Apple's, the first and last where they were.
    @Test func aSuddenChangeOfTempoIsSpread() {
        let apple = Self.beats(gaps: Array(repeating: 1.0, count: 12) + [0.93] + Array(repeating: 0.76, count: 12))
        let smoothed = BeatSmoother.smooth(beats: apple, bars: []).beats
        #expect(smoothed.count == apple.count)
        #expect(Self.largestJump(smoothed) < Self.largestJump(apple) * 0.7)
        #expect(smoothed.first == apple.first && smoothed.last == apple.last)
        for i in 1..<(apple.count - 1) {
            let gap = (apple[i + 1] - apple[i - 1]) / 2
            #expect(abs(smoothed[i] - apple[i]) <= gap * BeatSmoother.reach + 1e-9)
        }
        #expect(zip(smoothed, smoothed.dropFirst()).allSatisfy { $0 < $1 })
    }

    /// The bars move with the beats they sit on: the accents stay on the clicks.
    @Test func barsFollowTheirBeats() {
        let apple = Self.beats(gaps: Array(repeating: 1.0, count: 8) + Array(repeating: 0.7, count: 8))
        let bars = [apple[0], apple[4], apple[8], apple[12]]
        let smoothed = BeatSmoother.smooth(beats: apple, bars: bars)
        #expect(smoothed.bars == [smoothed.beats[0], smoothed.beats[4], smoothed.beats[8], smoothed.beats[12]])
    }

    /// Too few beats, or not in order: as they are.
    @Test func fewOrBrokenBeatsStay() {
        let few = [1.0, 1.5, 2.2, 2.6]
        #expect(BeatSmoother.smooth(beats: few, bars: [1.0]).beats == few)
        let broken = [1.0, 1.5, 1.4, 2.0, 2.5, 3.0, 3.5]
        #expect(BeatSmoother.smooth(beats: broken, bars: []).beats == broken)
    }
}
