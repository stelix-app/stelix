// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

struct BeatRepairTests {
    /// Beats `gap` apart from `start`, `count` of them.
    private static func steady(_ count: Int, gap: Double = 0.8, from start: Double = 0) -> [Double] {
        (0..<count).map { start + Double($0) * gap }
    }

    /// Like the one heard on 30/11: in a steady track 8 beats become 6 wider ones, then the tempo is back.
    @Test func missedBeatsInAShortStretchAreRestored() {
        let before = Self.steady(20)
        let stretchStart = before.last!
        // 6 gaps adding up to 6.4 s, 8 beats at 0.8.
        let wide = [0.97, 1.0, 1.18, 1.21, 1.0, 1.04]
        var beats = before
        var t = stretchStart
        for gap in wide {
            t += gap
            beats.append(t)
        }
        beats += Self.steady(20, from: t + 0.8)
        let repaired = BeatRepair.repair(beats)
        #expect(repaired.count == beats.count + 2)
        let gaps = zip(repaired, repaired.dropFirst()).map { $1 - $0 }
        #expect(gaps.allSatisfy { abs($0 - 0.8) < 0.01 }, "\(gaps.map { String(format: "%.3f", $0) })")
        // The beats outside the stretch are where Apple put them.
        #expect(Array(repaired.prefix(20)) == before)
    }

    /// An extra beat: two half gaps become one.
    @Test func anExtraBeatIsRemoved() {
        var beats = Self.steady(20)
        beats.insert(beats[10] + 0.4, at: 11)
        let repaired = BeatRepair.repair(beats)
        #expect(repaired == Self.steady(20))
    }

    /// A track that slows down for good (a ritardando to the end) or changes tempo is left as Apple heard it.
    @Test func realTempoChangesStay() {
        var slowing = Self.steady(20)
        var t = slowing.last!
        for step in 1...10 {
            t += 0.8 * (1 + 0.06 * Double(step))
            slowing.append(t)
        }
        #expect(BeatRepair.repair(slowing) == slowing)
        let twoTempos = Self.steady(20) + Self.steady(20, gap: 0.6, from: 15.2 + 0.6)
        #expect(BeatRepair.repair(twoTempos) == twoTempos)
    }

    /// Free tempo, like the orchestral ballad heard on 30/11: a faster passage, then wider beats adding up to almost
    /// whole beats of it, then a tempo near the wider one, not the faster one. The music slowed down; Apple's beats
    /// stay (mended, a bar of Apple's 4 became 5 clicks).
    @Test func aTempoThatDoesNotComeBackStays() {
        var beats = Self.steady(12, gap: 0.75)
        var t = beats.last!
        for gap in [0.87, 0.90, 0.92, 0.92, 0.90, 0.87] + Array(repeating: 0.86, count: 12) {
            t += gap
            beats.append(t)
        }
        #expect(BeatRepair.repair(beats) == beats)
    }

    /// A stretch that does not add up to whole beats is not Apple missing one: it stays.
    @Test func stretchesThatAreNotWholeBeatsStay() {
        var beats = Self.steady(20)
        var t = beats.last!
        for _ in 0..<3 {
            t += 0.8 * 1.5
            beats.append(t)
        }
        beats += Self.steady(20, from: t + 0.8)
        #expect(BeatRepair.repair(beats) == beats)
    }

    @Test func fewBeatsStayAsTheyAre() {
        #expect(BeatRepair.repair([]) == [])
        #expect(BeatRepair.repair([1, 2, 3.5]) == [1, 2, 3.5])
    }

    /// A bar inside a mended stretch moves to the nearest new beat; the others stay.
    @Test func barsFollowTheMendedBeats() {
        let beats = Self.steady(10)
        #expect(BeatRepair.bars([0, 3.2, 4.95, 7.5], on: beats) == [0, 3.2, beats[6], beats[9]])
        #expect(BeatRepair.bars([0, 30], on: beats) == [0, 30])
    }

    /// Heard on 30/11: a track steady at 72 BPM, where Apple went 65, 52, 48, 48, 52, 65 and back to 72. The two
    /// gaps at 65 are not off by themselves, but with them the stretch is 8 beats at 72: it is mended.
    @Test func rampsIntoAndOutOfAStretchCount() {
        let tempo = 60.0 / 72
        var beats = (0..<20).map { Double($0) * tempo }
        var t = beats.last!
        for bpm in [65.0, 52, 48, 48, 52, 65] {
            t += 60 / bpm
            beats.append(t)
        }
        beats += (1...20).map { t + Double($0) * tempo }
        let mended = BeatRepair.repair(beats)
        #expect(mended.count == beats.count + 2)
        let gaps = zip(mended, mended.dropFirst()).map { $1 - $0 }
        #expect(gaps.allSatisfy { abs($0 / tempo - 1) < 0.02 }, "\(gaps.map { 60 / $0 })")
    }

    /// A real slowing down to 48 that stays: the ramp does not make it a stretch to mend.
    @Test func aRampIntoASlowerTempoThatStays() {
        let tempo = 60.0 / 72
        var beats = (0..<20).map { Double($0) * tempo }
        var t = beats.last!
        for bpm in [65.0, 52] + [Double](repeating: 48, count: 20) {
            t += 60 / bpm
            beats.append(t)
        }
        #expect(BeatRepair.repair(beats) == beats)
    }
}
