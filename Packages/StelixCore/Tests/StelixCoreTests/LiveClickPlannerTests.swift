// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

struct LiveClickPlannerTests {
    static let rate = 48_000.0
    typealias Click = LiveClickPlanner.Click

    /// A window of steady beats every `period` s from `first` up to `end`, a bar every `perBar` beats from the beat
    /// `barOffset` on. Frames.
    static func steady(period: Double, first: Double = 0, end: Double, musicStart: Double = 0, perBar: Int = 4,
                       barOffset: Int = 0, windowSeconds: Double = 20) -> LiveClickPlanner.Analysis {
        let from = max(musicStart, end - windowSeconds)
        var beats: [Double] = []
        var bars: [Double] = []
        var index = 0
        while first + Double(index) * period <= end {
            let time = first + Double(index) * period
            if time >= from {
                beats.append(time * rate)
                if (index - barOffset) % perBar == 0 { bars.append(time * rate) }
            }
            index += 1
        }
        return .init(beats: beats, bars: bars, end: end * rate, musicStart: from * rate)
    }

    static func frame(_ seconds: Double) -> Int64 { Int64((seconds * rate).rounded()) }

    /// The clicks heard while analyses `make(t)` arrive every 2 s from `from` to `to`, each heard `delay - 0.4` s
    /// behind its window's end: each plan plays until the next replaces it.
    static func drive(_ planner: inout LiveClickPlanner, from: Double, to: Double, delay: Double = 1,
                      _ make: (Double) -> LiveClickPlanner.Analysis?) -> [Click] {
        var heard: [Click] = []
        var current: [Click] = []
        var t = from
        while t <= to + 1e-9 {
            let now = frame(t + 0.4 - delay)
            heard += current.filter { $0.frame < now }
            current = planner.plan(make(t), now: now)
            #expect(current.allSatisfy { $0.frame >= now })
            t += 2
        }
        return heard + current
    }

    static func gaps(_ clicks: [Click]) -> [Double] {
        zip(clicks, clicks.dropFirst()).map { Double($1.frame - $0.frame) / rate }
    }

    @Test func aSteadyGridClicksOnEveryBeatToTheFrame() {
        var planner = LiveClickPlanner(rate: Self.rate)
        let clicks = Self.drive(&planner, from: 6, to: 30) { Self.steady(period: 0.5, first: 0.25, end: $0) }
        #expect(clicks.count > 40)
        for click in clicks {
            let beat = (Double(click.frame) / Self.rate - 0.25) / 0.5
            #expect(abs(beat - beat.rounded()) * 0.5 * Self.rate < 1)
        }
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [500])
    }

    @Test func pastTheWindowTheGridGoesOnUntilTheHorizon() {
        var planner = LiveClickPlanner(rate: Self.rate)
        // The beats stop 1 s before the window's end; the clicks go on with their period up to 4 s after now.
        var analysis = Self.steady(period: 0.6, end: 9)
        analysis.end = 10 * Self.rate
        let now = Self.frame(9.4)
        let clicks = planner.plan(analysis, now: now)
        #expect(clicks.first!.frame == Self.frame(9.6))
        #expect(clicks.last!.frame < now + Self.frame(LiveClickPlanner.horizonSeconds))
        #expect(clicks.last!.frame >= now + Self.frame(LiveClickPlanner.horizonSeconds - 0.6))
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [600])
        #expect(planner.clicks == clicks)
    }

    @Test func noAnalysisOrTooLittleMusicIsSilence() {
        var planner = LiveClickPlanner(rate: Self.rate)
        #expect(planner.plan(Self.steady(period: 0.5, end: 3.9), now: Self.frame(3)).isEmpty)
        #expect(!planner.plan(Self.steady(period: 0.5, end: 6), now: Self.frame(5.4)).isEmpty)
        #expect(planner.plan(nil, now: Self.frame(7.4)).isEmpty)
        #expect(planner.clicks.isEmpty)
        // Too few beats, or a tempo out of range.
        #expect(planner.plan(Self.steady(period: 0.5, end: 1.2, windowSeconds: 20), now: Self.frame(9)).isEmpty)
        #expect(planner.plan(Self.steady(period: 2.5, end: 12), now: Self.frame(11)).isEmpty)
    }

    /// A window at half the period is read at the current level, until six in a row agree.
    @Test func theMetricLevelHoldsForFiveWindowsAndMovesAtTheSixth() {
        var planner = LiveClickPlanner(rate: Self.rate)
        let switchAt = 20.0
        let clicks = Self.drive(&planner, from: 6, to: 40) { t in
            t < switchAt ? Self.steady(period: 0.5, end: t) : Self.steady(period: 0.25, end: t)
        }
        func gap(after seconds: Double) -> Double {
            let index = clicks.firstIndex { Double($0.frame) / Self.rate >= seconds }!
            return Double(clicks[index + 1].frame - clicks[index].frame) / Self.rate
        }
        // Analyses at 20, 22, 24, 26, 28 are held at 0.5; the one at 30 is the sixth. Heard 0.6 s behind.
        #expect(abs(gap(after: 20) - 0.5) < 1e-3)
        #expect(abs(gap(after: 28.5) - 0.5) < 1e-3)
        #expect(abs(gap(after: 30.5) - 0.25) < 1e-3)
        #expect(abs(gap(after: 38) - 0.25) < 1e-3)
    }

    /// A new window that puts the beats elsewhere: the click moves there by at most 15% of a period per click.
    @Test func theGridMovesGradually() {
        var planner = LiveClickPlanner(rate: Self.rate)
        let clicks = Self.drive(&planner, from: 6, to: 30) { t in
            t < 16 ? Self.steady(period: 0.5, end: t) : Self.steady(period: 0.5, first: 0.2, end: t)
        }
        let gaps = Self.gaps(clicks)
        #expect(gaps.allSatisfy { $0 >= 0.5 * 0.85 - 1e-4 && $0 <= 0.5 * 1.15 + 1e-4 })
        #expect(gaps.contains { $0 > 0.55 })
        // Back on the new beats.
        let last = Double(clicks.last!.frame) / Self.rate
        #expect(abs((last - 0.2) / 0.5 - ((last - 0.2) / 0.5).rounded()) < 1e-3)
    }

    @Test func theAccentFallsOnTheBarsAndTheCountGoesOn() {
        var planner = LiveClickPlanner(rate: Self.rate)
        let clicks = Self.drive(&planner, from: 6, to: 30) { Self.steady(period: 0.5, end: $0, barOffset: 1) }
        let accents = clicks.filter(\.accent).map { Double($0.frame) / Self.rate }
        #expect(accents.count > 8)
        // Bars on beats 1, 5, 9…: 0.5 s, 2.5 s, 4.5 s…
        #expect(accents.allSatisfy { abs(($0 - 0.5) / 2 - (($0 - 0.5) / 2).rounded()) < 1e-3 })
        // Past the window's bars too: the extrapolated beats keep the count.
        #expect(Set(zip(accents, accents.dropFirst()).map { (($1 - $0) * 1000).rounded() }) == [2000])
    }

    /// One window that hears the bar elsewhere does not move the 1; a run of them does, after a few.
    @Test func theAccentMovesOnlyWhenTheVotesOutweighTheMemory() {
        var planner = LiveClickPlanner(rate: Self.rate)
        func accentsBetween(_ clicks: [Click], _ from: Double, _ to: Double) -> [Double] {
            clicks.filter { $0.accent && Double($0.frame) / Self.rate >= from && Double($0.frame) / Self.rate < to }
                .map { (Double($0.frame) / Self.rate).truncatingRemainder(dividingBy: 2) }
        }
        let once = Self.drive(&planner, from: 6, to: 40) { t in
            Self.steady(period: 0.5, end: t, barOffset: t == 24 ? 2 : 0)
        }
        #expect(Set(accentsBetween(once, 10, 40).map { ($0 * 100).rounded() }) == [0])

        planner = LiveClickPlanner(rate: Self.rate)
        let moved = Self.drive(&planner, from: 6, to: 70) { t in
            Self.steady(period: 0.5, end: t, barOffset: t >= 30 ? 2 : 0)
        }
        // Eleven votes for the old place (8 to 28 s), fading by half every ten: the seventh new one, at 42 s,
        // outscores them by 1.1 times. Heard 0.6 s later.
        #expect(Set(accentsBetween(moved, 10, 41.4).map { ($0 * 100).rounded() }) == [0])
        #expect(Set(accentsBetween(moved, 41.4, 70).map { ($0 * 100).rounded() }) == [100])
    }

    @Test func aPauseDropsTheClicksAfterItAndStartsTheCountAgain() {
        var planner = LiveClickPlanner(rate: Self.rate)
        _ = Self.drive(&planner, from: 6, to: 20) { Self.steady(period: 0.5, end: $0) }
        let before = planner.clicks
        let pause = Self.frame(21)
        let left = planner.reset(pauseAt: pause)
        #expect(left == before.filter { $0.frame < pause })
        #expect(!left.isEmpty && left.count < before.count)
        // The next song, in 3: 4 s of it before any click, then its own bars from the start.
        #expect(planner.plan(Self.steady(period: 0.4, first: 23, end: 26.9, musicStart: 23, perBar: 3), now: Self.frame(26.3))
                    .isEmpty)
        let next = planner.plan(Self.steady(period: 0.4, first: 23, end: 27.4, musicStart: 23, perBar: 3),
                                now: Self.frame(26.8))
        #expect(next.first.map { Double($0.frame) / Self.rate } == 27.0)
        #expect(Set(Self.gaps(next).map { ($0 * 1000).rounded() }) == [400])
        let accents = next.filter(\.accent).map { ((Double($0.frame) / Self.rate - 23) / 0.4).rounded() }
        #expect(!accents.isEmpty && accents.allSatisfy { Int($0) % 3 == 0 })
    }

    /// The click off for a while in the same song: when it plays again the first beat is where the bars are, from
    /// the first click.
    @Test(arguments: [20.5, 31.0, 62.3])
    func afterAWhileWithoutClicksTheFirstBeatIsTheBars(_ off: Double) {
        var planner = LiveClickPlanner(rate: Self.rate)
        _ = Self.drive(&planner, from: 6, to: 20) { Self.steady(period: 0.5, end: $0) }
        let clicks = Self.drive(&planner, from: 20 + off, to: 40 + off) { Self.steady(period: 0.5, end: $0) }
        let accents = clicks.filter(\.accent).map { Double($0.frame) / Self.rate }
        #expect(accents.count > 8)
        #expect(accents.allSatisfy { abs($0 / 2 - ($0 / 2).rounded()) < 1e-3 })
    }

    @Test func withoutTheAccentTheSameClicksAllAlike() {
        var planner = LiveClickPlanner(rate: Self.rate)
        let with = planner.plan(Self.steady(period: 0.5, end: 10), now: Self.frame(9.4))
        #expect(with.contains { $0.accent })
        let without = planner.setMeter(ClickMeter(accent: false), now: Self.frame(9.4))
        #expect(without.map(\.frame) == with.map(\.frame))
        #expect(!without.contains { $0.accent })
    }

    /// 6/8 on a track Apple counts in 3: two eighths in each of its beats, the first of its bars accented.
    @Test func sixEightCutsEachBeatInTwoAndCountsSix() {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: 6, unit: 8)))
        let clicks = Self.drive(&planner, from: 6, to: 20) { Self.steady(period: 0.8, end: $0, perBar: 3) }
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [400])
        let accents = clicks.filter(\.accent).map { Double($0.frame) / Self.rate }
        #expect(accents.count > 3)
        #expect(accents.allSatisfy { abs($0 / 2.4 - ($0 / 2.4).rounded()) < 1e-3 })
    }

    /// 2/2: one click every two of Apple's beats, from the bar.
    @Test func cutTimeKeepsEveryOtherBeat() {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: 2, unit: 2)))
        let clicks = Self.drive(&planner, from: 6, to: 20) { Self.steady(period: 0.5, end: $0, barOffset: 1) }
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [1000])
        #expect(clicks.allSatisfy { abs((Double($0.frame) / Self.rate - 0.5).truncatingRemainder(dividingBy: 1)) < 1e-3 })
        #expect(Set(Self.gaps(clicks.filter(\.accent)).map { ($0 * 1000).rounded() }) == [2000])
    }

    /// A typed tempo: a fixed period, its phase locked to Apple's beats, the count by bars.
    @Test func aTypedTempoClicksItsOwnPeriodOnTheBeats() {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(bpm: 60))
        let clicks = Self.drive(&planner, from: 6, to: 30) { Self.steady(period: 0.5, first: 0.1, end: $0, barOffset: 0) }
        #expect(clicks.count > 15)
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [1000])
        #expect(clicks.allSatisfy { abs((Double($0.frame) / Self.rate - 0.1).truncatingRemainder(dividingBy: 0.5)) < 1e-3 })
        // Four of its beats in a bar, the first on Apple's bars (every 2 s, from 0.1).
        let accents = clicks.filter(\.accent).map { Double($0.frame) / Self.rate }
        #expect(Set(zip(accents, accents.dropFirst()).map { (($1 - $0) * 1000).rounded() }) == [4000])
        #expect(accents.allSatisfy { abs(($0 - 0.1) / 2 - (($0 - 0.1) / 2).rounded()) < 1e-3 })
    }

    /// A change of meter or tempo plans again at once from the last analysis, the count starting again.
    @Test func switchingToATypedTempoPlansAgainAtOnce() {
        var planner = LiveClickPlanner(rate: Self.rate)
        #expect(!planner.plan(Self.steady(period: 0.5, end: 10), now: Self.frame(9.4)).isEmpty)
        #expect(abs(planner.bpm! - 120) < 1e-6)
        let typed = planner.setMeter(ClickMeter(bpm: 60), now: Self.frame(9.6))
        #expect(Set(Self.gaps(typed).map { ($0 * 1000).rounded() }) == [1000])
        #expect(typed.allSatisfy { $0.frame >= Self.frame(9.6) })
        #expect(abs(planner.bpm! - 60) < 1e-6)
    }

    /// A meter changed after a pause: no clicks and no tempo until the next song's first analysis.
    @Test func aMeterChangedAfterAPauseHasNoClicksFromTheSongBefore() {
        for meter in [ClickMeter(meter: Meter(beats: 6, unit: 8)), ClickMeter(bpm: 100), ClickMeter(accent: false)] {
            var planner = LiveClickPlanner(rate: Self.rate)
            #expect(!planner.plan(Self.steady(period: 0.5, end: 20), now: Self.frame(19.4)).isEmpty)
            planner.reset(pauseAt: Self.frame(20))
            #expect(planner.setMeter(meter, now: Self.frame(20.5)).isEmpty)
            #expect(planner.bpm == nil)
        }
    }

    /// A meter changed when the last analysis is old (the click was off for a while): no clicks and no tempo from it,
    /// and going back to the meter before does not bring them back.
    @Test func aMeterChangedLongAfterTheLastAnalysisHasNoClicks() {
        for meter in [ClickMeter(meter: Meter(beats: 6, unit: 8)), ClickMeter(bpm: 100)] {
            var planner = LiveClickPlanner(rate: Self.rate)
            #expect(!planner.plan(Self.steady(period: 0.5, end: 20), now: Self.frame(19.4)).isEmpty)
            #expect(planner.setMeter(meter, now: Self.frame(60)).isEmpty)
            #expect(planner.bpm == nil)
            #expect(planner.setMeter(ClickMeter(), now: Self.frame(60.5)).isEmpty)
        }
    }

    /// Changing the meter does not make an analysis last longer: the clicks stop at its own horizon, however many
    /// times the meter changes.
    @Test func aMeterChangeKeepsTheHorizonOfTheAnalysis() {
        var planner = LiveClickPlanner(rate: Self.rate)
        _ = planner.plan(Self.steady(period: 0.5, end: 20), now: Self.frame(19.4))
        let horizon = Self.frame(19.4 + LiveClickPlanner.horizonSeconds)
        for (seconds, bpm) in [(20.0, 119.0), (21.5, 118.0), (22.5, 117.0)] {
            let clicks = planner.setMeter(ClickMeter(bpm: bpm), now: Self.frame(seconds))
            #expect(!clicks.isEmpty)
            #expect(clicks.allSatisfy { $0.frame < horizon })
        }
        #expect(planner.setMeter(ClickMeter(bpm: 116), now: horizon).isEmpty)
    }

    /// 6/4 on a track Apple counts in 4: quarters, Apple's beats, as in the Studio.
    @Test func sixFourClicksTheQuartersOfATrackInFour() {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: 6, unit: 4)))
        let clicks = Self.drive(&planner, from: 6, to: 30) { Self.steady(period: 0.5, end: $0) }
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [500])
    }

    /// A simple meter takes Apple's beat as a quarter whatever bar the window hears: 2/4 and 3/8 on bars of 3.
    @Test(arguments: [(2, 4, 500.0), (3, 8, 250.0)])
    func aSimpleMeterIgnoresTheLengthOfTheBars(_ beats: Int, _ unit: Int, _ gap: Double) {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: beats, unit: unit)))
        let clicks = Self.drive(&planner, from: 6, to: 30) { Self.steady(period: 0.5, end: $0, perBar: 3) }
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [gap])
    }

    /// A track in 6/8 whose windows hear a beat of three quarters of Apple's usual one, four to the bar: the bar is
    /// the same, and the eighths come from it, as the Studio's do, the first of each bar accented. The tempo the click
    /// follows is counted in dotted quarters.
    @Test func sixEightFromTheBarWhenTheWindowHearsAnotherBeat() {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: 6, unit: 8)))
        let bar = 2.43, beat = bar / 4, eighth = bar / 6
        let clicks = Self.drive(&planner, from: 6, to: 40) { Self.steady(period: beat, end: $0, perBar: 4) }
        #expect(clicks.count > 50)
        #expect(clicks.allSatisfy { abs(Double($0.frame) / Self.rate / eighth - (Double($0.frame) / Self.rate / eighth).rounded()) < 1e-3 })
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [405])
        let accents = clicks.filter(\.accent).map { Double($0.frame) / Self.rate }
        #expect(accents.count > 8)
        #expect(accents.allSatisfy { abs($0 / bar - ($0 / bar).rounded()) < 1e-3 })
        #expect(abs(planner.bpm! - 60 / (eighth * 3)) < 0.01)
    }

    /// 6/8 and 12/8 on windows Apple counts in dotted quarters, 4 to the bar: three eighths in each beat. 12/8 also
    /// above the tempo where a 6/8 window's beat is a dotted eighth.
    @Test(arguments: [(6, 0.9, 300.0), (12, 0.9, 300), (12, 0.63, 210)])
    func compoundOnWindowsOfFourCutsTheBeatsInThree(_ beats: Int, _ period: Double, _ gap: Double) {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: beats, unit: 8)))
        let clicks = Self.drive(&planner, from: 6, to: 40) { Self.steady(period: period, end: $0, perBar: 4) }
        #expect(clicks.count > 50)
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [gap])
        let bar = Double(beats) * gap / 1000
        let accents = clicks.filter(\.accent).map { Double($0.frame) / Self.rate }
        #expect(accents.count > 4)
        #expect(accents.allSatisfy { abs($0 / bar - ($0 / bar).rounded()) < 1e-3 })
    }

    /// 6/8 and 12/8 on windows Apple counts in eighths, 3 to the bar: a click on each beat, counted in the typed bar.
    @Test(arguments: [6, 12])
    func compoundOnFastWindowsOfThreeKeepsTheBeats(_ beats: Int) {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: beats, unit: 8)))
        let clicks = Self.drive(&planner, from: 6, to: 40) { Self.steady(period: 0.375, end: $0, perBar: 3) }
        #expect(clicks.count > 50)
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [375])
        #expect(Set(Self.gaps(clicks.filter(\.accent)).map { ($0 * 1000).rounded() }) == [375 * Double(beats)])
    }

    /// 9/8 on windows whose audio tells how many eighths the beat is: those eighths, the tempo in dotted quarters.
    @Test(arguments: [(1, 0.45, 3, 450.0), (2, 0.6, 3, 300), (3, 0.6, 3, 200), (3, 0.6, 4, 200), (1, 0.45, 4, 450)])
    func nineEightTakesTheEighthsTheAudioTells(_ eighths: Int, _ period: Double, _ perBar: Int, _ gap: Double) {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: 9, unit: 8)))
        let clicks = Self.drive(&planner, from: 6, to: 40) {
            var window = Self.steady(period: period, first: 0.07, end: $0, perBar: perBar)
            window.eighths = eighths
            return window
        }
        #expect(clicks.count > 50)
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [gap])
        #expect(abs(planner.bpm! - 60 / (gap * 3 / 1000)) < 0.01)
    }

    /// Nine eighths over three of Apple's bars: when the bars come a beat later (a held beat the click lost), the accent
    /// is back on one within a few analyses, and stays.
    @Test(arguments: [1, 2])
    func nineEightGoesBackOntoApplesBars(_ shift: Int) {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: 9, unit: 8)))
        let clicks = Self.drive(&planner, from: 6, to: 90) {
            var window = Self.steady(period: 0.45, first: 0.07, end: $0, perBar: 3, barOffset: $0 < 40 ? 0 : shift)
            window.eighths = 1
            return window
        }
        func unit(_ click: Click) -> Int { Int(((Double(click.frame) / Self.rate - 0.07) / 0.45).rounded()) }
        let accents = clicks.filter(\.accent)
        let before = accents.filter { Double($0.frame) < 38 * Self.rate }
        let after = accents.filter { Double($0.frame) > 55 * Self.rate }
        #expect(before.count > 4 && before.allSatisfy { LiveClickPlanner.modulo(unit($0), 3) == 0 })
        #expect(after.count > 5 && after.allSatisfy { LiveClickPlanner.modulo(unit($0) - shift, 3) == 0 })
        #expect(zip(after, after.dropFirst()).allSatisfy { unit($1) - unit($0) == 9 })
    }

    /// One window with its bars elsewhere does not move the accent.
    @Test func nineEightDoesNotFollowOneWindow() {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: 9, unit: 8)))
        let clicks = Self.drive(&planner, from: 6, to: 90) {
            var window = Self.steady(period: 0.45, first: 0.07, end: $0, perBar: 3, barOffset: $0 == 50 ? 1 : 0)
            window.eighths = 1
            return window
        }
        let accents = clicks.filter { $0.accent && Double($0.frame) > 20 * Self.rate }
        #expect(accents.count > 10)
        #expect(accents.allSatisfy { LiveClickPlanner.modulo(Int(((Double($0.frame) / Self.rate - 0.07) / 0.45).rounded()), 3) == 0 })
    }

    /// 9/8 whose audio does not tell, on fast bars of 3: the beats themselves.
    @Test func nineEightWithoutTheAudioOnFastWindowsOfThree() {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: 9, unit: 8)))
        let clicks = Self.drive(&planner, from: 6, to: 40) { Self.steady(period: 0.315, first: 0.07, end: $0, perBar: 3) }
        #expect(clicks.count > 50)
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [315])
    }

    /// Set while the click plays, 9/8 counts the eighths of the windows before it too.
    @Test func nineEightAfterAnotherMeterKeepsWhatTheAudioTold() {
        var planner = LiveClickPlanner(rate: Self.rate)
        _ = Self.drive(&planner, from: 6, to: 60) {
            var window = Self.steady(period: 0.45, end: $0, perBar: 3)
            window.eighths = 1
            return window
        }
        let clicks = planner.setMeter(ClickMeter(meter: Meter(beats: 9, unit: 8)), now: Self.frame(59.6))
        #expect(!clicks.isEmpty)
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [450])
    }

    /// The other meters, Auto and a typed tempo do not look at the eighths the audio tells.
    @Test(arguments: [ClickMeter(), ClickMeter(meter: Meter(beats: 6, unit: 8)), ClickMeter(meter: Meter(beats: 12, unit: 8)),
                      ClickMeter(meter: Meter(beats: 4, unit: 4)), ClickMeter(meter: Meter(beats: 9, unit: 16)),
                      ClickMeter(meter: Meter(beats: 9, unit: 8), bpm: 60)])
    func theOtherMetersDoNotAskTheAudio(_ meter: ClickMeter) {
        func heard(_ eighths: Int?) -> [Click] {
            var planner = LiveClickPlanner(rate: Self.rate, meter: meter)
            return Self.drive(&planner, from: 6, to: 30) {
                var window = Self.steady(period: 0.6, end: $0, perBar: 3)
                window.eighths = eighths
                return window
            }
        }
        #expect(heard(1) == heard(nil))
        #expect(heard(3) == heard(nil))
    }

    /// A window of audio is read for its eighths, on the beats as the clicks use them.
    @Test func anAppleWindowReadsItsEighths() throws {
        let audio = BeatSubdivisionTests.nineEight(eighth: 0.25, seconds: 8, rate: Self.rate)
        let beats = BeatSubdivisionTests.beats(every: 3, eighth: 0.25, seconds: 8)
        let window = try #require(LiveClickPlanner.Analysis(apple: beats, bars: [], start: 500_000, mono: audio, rate: Self.rate))
        #expect(window.eighths == 3)
        #expect(window.end == 500_000 + Double(audio.count))
        #expect(window.beats.first == 500_000 + 0.3 * Self.rate)
    }

    /// 3/8 is half a 6/8 on windows of four fast beats too: the same eighths, the accent every 3.
    @Test func threeEightFromTheBarWhenTheWindowHearsAnotherBeat() {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: 3, unit: 8)))
        let clicks = Self.drive(&planner, from: 6, to: 40) { Self.steady(period: 0.6, end: $0, perBar: 4) }
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [400])
        #expect(Set(Self.gaps(clicks.filter(\.accent)).map { ($0 * 1000).rounded() }) == [1200])
    }

    /// Changing the meter on a window that hears another level: the units come from the windows before it too, as if
    /// the meter had been set all along. From Auto and from another typed meter.
    @Test(arguments: [ClickMeter(), ClickMeter(meter: Meter(beats: 12, unit: 8)), ClickMeter(bpm: 100)])
    func aMeterChangeRemembersTheWindowsBefore(_ before: ClickMeter) {
        var planner = LiveClickPlanner(rate: Self.rate, meter: before)
        _ = Self.drive(&planner, from: 6, to: 60) { Self.steady(period: 0.8, end: $0, perBar: 3) }
        _ = planner.plan(Self.steady(period: 0.6, end: 62, perBar: 3), now: Self.frame(61.4))
        let clicks = planner.setMeter(ClickMeter(meter: Meter(beats: 6, unit: 8)), now: Self.frame(61.6))
        #expect(!clicks.isEmpty)
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [400])
        #expect(abs(planner.bpm! - 50) < 0.01)
    }

    /// The windows before a pause, or before a stretch without analyses (the click was off), are another song's.
    @Test(arguments: [true, false])
    func aMeterChangeForgetsTheSongBefore(_ pause: Bool) {
        var planner = LiveClickPlanner(rate: Self.rate)
        _ = Self.drive(&planner, from: 6, to: 60) { Self.steady(period: 0.8, end: $0, perBar: 3) }
        if pause { planner.reset(pauseAt: Self.frame(61)) }
        let start = pause ? 62.0 : 90
        _ = planner.plan(Self.steady(period: 0.6, first: start, end: start + 10, musicStart: start, perBar: 3),
                         now: Self.frame(start + 9.4))
        let clicks = planner.setMeter(ClickMeter(meter: Meter(beats: 6, unit: 8)), now: Self.frame(start + 9.6))
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [300])
    }

    /// When another unit takes over, the count starts again from the bars: the first accent of the new unit is on one,
    /// also where the new bars are no whole number of the units before.
    @Test func theCountStartsAgainFromTheBarsWhenTheUnitChanges() throws {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: 6, unit: 8)))
        let clicks = Self.drive(&planner, from: 6, to: 120) { t in
            t < 30 ? Self.steady(period: 0.8, end: t, perBar: 3) : Self.steady(period: 0.6, end: t, perBar: 3, barOffset: 1)
        }
        let change = try #require(clicks.indices.dropFirst().first { Double(clicks[$0].frame - clicks[$0 - 1].frame) < 0.31 * Self.rate })
        let accents = clicks[change...].filter(\.accent).map { Double($0.frame) / Self.rate }
        #expect(accents.count > 8)
        let off = accents.filter { abs(($0 - 0.6) / 1.8 - (($0 - 0.6) / 1.8).rounded()) * 1.8 > 0.05 }
        #expect(off.isEmpty, "\(off)")
    }

    /// A few windows hearing the bar twice as long do not change the units of a typed meter.
    @Test func aTypedMetersUnitsHoldAgainstAnotherLevel() {
        var planner = LiveClickPlanner(rate: Self.rate, meter: ClickMeter(meter: Meter(beats: 8, unit: 8)))
        let clicks = Self.drive(&planner, from: 6, to: 60) { t in
            (30...40).contains(t) ? Self.steady(period: 1.0, end: t, perBar: 4) : Self.steady(period: 0.5, end: t)
        }
        #expect(Set(Self.gaps(clicks).map { ($0 * 1000).rounded() }) == [250])
    }

    @Test func theMedianOfAnEvenCountIsTheMeanOfTheMiddleTwo() {
        #expect(LiveClickPlanner.median([4, 1, 3, 2]) == 2.5)
        #expect(LiveClickPlanner.median([3, 1, 2]) == 2)
    }

    /// Apple's analysis of a window, in seconds from its start, becomes frames of the input; its beats mended and
    /// evened out as in the Studio.
    @Test func anAppleWindowBecomesFramesOfTheInput() {
        let start: Int64 = 1_000_000
        let beats = (0..<20).map { Double($0) * 0.5 + 0.1 }
        let found = LiveClickPlanner.Analysis(apple: beats, bars: [0.1, 2.1, 4.1], start: start, frames: 480_000,
                                              rate: Self.rate)!
        #expect(found.musicStart == Double(start))
        #expect(found.end == Double(start) + 480_000)
        #expect(found.beats.count == 20)
        #expect(abs(found.beats[3] - (Double(start) + 1.6 * Self.rate)) < 1e-6)
        #expect(found.bars.map { (($0 - Double(start)) / Self.rate * 10).rounded() / 10 } == [0.1, 2.1, 4.1])
        // A stretch where Apple lost count (6 wider beats where 8 were) gets its beats back.
        var lost = (0..<12).map { Double($0) * 0.5 }
        lost += (1...6).map { 5.5 + Double($0) * 4.0 / 6 }
        lost += (1...12).map { 9.5 + Double($0) * 0.5 }
        let mended = LiveClickPlanner.Analysis(apple: lost, bars: nil, start: 0, frames: 16 * 48_000, rate: Self.rate)!
        #expect(mended.beats.count == lost.count + 2)
        #expect(LiveClickPlanner.Analysis(apple: [], bars: [], start: 0, frames: 1, rate: Self.rate) == nil)
        #expect(LiveClickPlanner.Analysis(apple: nil, bars: nil, start: 0, frames: 1, rate: Self.rate) == nil)
    }
}
