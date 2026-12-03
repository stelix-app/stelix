// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// The Live click: from each analysis of the last seconds of input, the clicks to play from now on.
///
/// Every analysis gives Apple's beats and bars on the window that ends at the newest input, but the user hears
/// `delay` behind it, so the beats of the window already cover most of what is about to be heard; past its end the
/// grid goes on with the median of the last `gapsForPeriod` gaps, up to `horizonSeconds` from now. The next
/// analysis replaces what has not been heard yet; if none comes, the clicks stop at the horizon.
///
/// Each window is read on its own, and two windows of the same song do not always agree; the planner keeps
/// the click steady across them:
/// - **the metric level holds**: a window whose period is a simple ratio of the current one (half, double, a third…)
///   is read at the current level, walking on from the last click and snapping to the window's beats and their
///   halves and thirds; after `levelConfirmations` windows in a row at the same ratio it becomes the new level;
/// - **the grid moves gradually**: from one click to the next the gap changes by at most `glide` of the
///   period, so a new window never gives a fast click or a stop;
/// - **the count goes on**: every beat heard counts one, and the first of a bar is where the count says, not where
///   each window puts it. Each window votes where its last bar falls in the count; the votes fade with a half life of
///   `accentHalfLife` windows, and the first beat moves when another place outscores it by `accentLead` times, or, in
///   Auto, when `accentReadings` windows in a row vote for it (the next song follows without a pause);
/// - **the accent waits until it is sure**: in Auto the clicks start with the first window, all alike, and the first
///   beat is accented once `accentReadings` windows in a row put it in the same place; from then on it is never taken away.
///   With any meter the click is in sync (`isSyncing`) after as many windows that agree, and out of it again when the
///   beats of a window are off the clicks planned before it (the next song follows without a pause).
///
/// A typed meter or tempo clicks the meter's units (the eighths in 6/8), walking from the last one heard and snapping,
/// within `glide` of a unit, to the window's beats and their halves and thirds, the first of a bar placed by the same
/// votes. A typed tempo gives the unit. A typed meter alone takes it as the Studio does (`ClickTrack`, `Meter.fit`):
/// Apple's beat cut or thinned into units; but when a compound bar of eighths or finer does not sit on Apple's bars,
/// or a 3/8 or 6/8 window counts 4 fast beats of a dotted eighth's length in its bar (the whole song would hear
/// another beat), the unit is Apple's bar over the eighths in it, the bar being the same at every level. In 9/8, where
/// the audio of the window tells how many eighths its beat is (`BeatSubdivision`), the unit is that part of the beat.
/// Every other meter (6/4, 2/4, 7/8…) takes Apple's beat as a quarter whatever bar the window heard. The unit holds by votes
/// (`holdUnit`); a change of meter casts them again on the windows before it, and when another unit takes over the
/// count starts again from the bars.
///
/// Times are absolute frames of the Live input at `rate`; the caller turns them into output frames. Pure:
/// no clock, no audio.
public struct LiveClickPlanner: Sendable {
    /// One analysis of the window ending at `end`: Apple's beats and bars (repaired and smoothed), and where the music
    /// in it starts (after a pause). Beats and bars before `musicStart` are left out.
    public struct Analysis: Sendable, Equatable {
        public var beats: [Double]
        public var bars: [Double]
        public var end: Double
        public var musicStart: Double
        /// How many eighths a beat is in 9/8 (`BeatSubdivision`); `nil` where the audio does not say.
        public var eighths: Int?

        public init(beats: [Double], bars: [Double], end: Double, musicStart: Double) {
            self.beats = beats
            self.bars = bars
            self.end = end
            self.musicStart = musicStart
        }

        /// What Apple found on `frames` of music from input frame `start` (beats and bars in seconds from it):
        /// mended (`BeatRepair`) and evened out (`BeatSmoother`) as in the Studio, in frames. `nil` without beats.
        public init?(apple beats: [Double]?, bars: [Double]?, start: Int64, frames: Int, rate: Double) {
            guard let beats, !beats.isEmpty else { return nil }
            let mended = BeatRepair.repair(beats.filter(\.isFinite).sorted())
            let smooth = BeatSmoother.smooth(beats: mended, bars: BeatRepair.bars((bars ?? []).filter(\.isFinite).sorted(),
                                                                                    on: mended))
            let origin = Double(start)
            self.init(beats: smooth.beats.map { origin + $0 * rate }, bars: smooth.bars.map { origin + $0 * rate },
                      end: origin + Double(frames), musicStart: origin)
        }

        /// The same, with the window's audio, read for `eighths` too.
        public init?(apple beats: [Double]?, bars: [Double]?, start: Int64, mono: [Float], rate: Double) {
            self.init(apple: beats, bars: bars, start: start, frames: mono.count, rate: rate)
            let origin = Double(start)
            eighths = BeatSubdivision.eighths(mono: mono, rate: rate, beats: self.beats.map { ($0 - origin) / rate })
        }
    }

    /// A click to play: its first input frame and whether it is the first of a bar.
    public struct Click: Sendable, Equatable {
        public let frame: Int64
        public let accent: Bool

        public init(frame: Int64, accent: Bool) {
            self.frame = frame
            self.accent = accent
        }
    }

    /// Seconds between two analyses while the click plays.
    public static let hop = 2.0
    /// Less music than this since the start or a pause gives no click yet.
    public static let minimumMusicSeconds = 4.0
    /// How far past now one analysis plans: twice the analysis hop, so one late or missing analysis does not stop
    /// the click.
    public static let horizonSeconds = 4.0
    static let gapsForPeriod = 8
    /// Apple's beats closer or farther apart than this are not a tempo to click.
    static let periodRange = 0.2...2.0
    static let levelRatios = [1.0 / 3, 1.0 / 2, 2.0 / 3, 3.0 / 2, 2, 3]
    static let levelTolerance = 0.06
    static let levelConfirmations = 6
    /// The metric level holds only while the click is going: the last click no older than this many periods.
    static let levelMemory = 4.0
    static let glide = 0.15
    /// The gradual move only while the click is going: the last click no older than this many periods.
    static let glideMemory = 2.0
    static let accentHalfLife = 10.0
    static let accentLead = 1.1
    static let accentReadings = 3
    /// The clicks planned before a window are compared with its last beats, this many periods.
    static let comparedPeriods = 4.0
    /// Seconds between two analyses while the accent is looked for, on less than `searchSeconds` of music.
    public static let searchHop = 1.0
    static let searchSeconds = 10.0
    /// A window heard muted older than this says nothing to unmute from: the tempo's hop, and a second for the analysis.
    static let mutedSeconds = LiveTempoWindow.hop + 1
    /// Above this many beats a minute, a window's bar of 4 beats is one bar of 6/8 (two of 3/8) rather than two.
    static let dottedEighthAboveBPM = 85.0
    /// The place of a 9/8 bar over several of Apple's follows the last windows alone, so a held beat, or a click lost
    /// in a rallentando, moves the accent back onto Apple's bars at once.
    static let groupHalfLife = 2.0
    /// A typed meter's unit remembers longer than the accent: a minute of windows.
    static let unitHalfLife = 30.0
    /// Three minutes of windows: older ones would hardly count in the votes.
    static let rememberedWindows = 90

    public let rate: Double
    /// The meter, the typed tempo and the accent (`setMeter(_:now:)`).
    public private(set) var meter: ClickMeter

    /// The clicks planned from now on, in order.
    public private(set) var clicks: [Click] = []
    /// The tempo the click follows, in the meter's beat per minute (Apple's beat in Auto); `nil` before any.
    public private(set) var bpm: Double?

    /// A beat (or, with a typed tempo, a unit) of the plan, with the count after it.
    struct Entry: Equatable {
        var time: Double
        var count: Int
        var phase: Int?
        var beatsPerBar: Int
    }

    // What was heard: the last beat and the count there.
    private var heard: Entry?
    private var scores: [(place: Int, score: Double)] = []
    /// The place of the last windows' votes in a row, and how many; the accent is sure from `accentReadings` on.
    private var run: (place: Int, count: Int)?
    private var accentSure = false
    /// The place of the last windows in a row that agree, and how many: in sync from `accentReadings` on.
    private var agreement: (place: Int, count: Int)?
    private var synced = false
    /// In sync at least once since the start, a pause or another meter: until then nothing is out of it again.
    private var wasSynced = false
    /// The last window heard with the click muted.
    private var muted: Analysis?
    /// The votes for where Apple's bars fall in the count of a 9/8 bar that is several of them.
    private var groupScores: [(place: Int, score: Double)] = []
    private var level: Double?
    private var pending = 0
    private var pendingRatio: Double?
    /// With a typed meter or tempo, the last unit heard and its count.
    private var units: Entry?
    /// With a typed meter alone, the unit in use and the one that would replace it, with its windows in a row.
    private var unit: Double?
    private var unitScores: [(unit: Double, score: Double)] = []
    /// The last analysis, to plan again at once when the meter changes; `nil` once a pause began or its horizon is past.
    private var lastAnalysis: Analysis?
    /// The analyses of this song, the last `rememberedWindows`: a change of meter reads the unit on all of them.
    private var recent: [Analysis] = []

    private var planned: [Entry] = []
    /// What was planned before this analysis.
    private var previous: [Entry] = []
    private var plannedManual = false
    private var horizonEnd = 0.0

    public init(rate: Double, meter: ClickMeter = ClickMeter()) {
        self.rate = rate
        self.meter = meter
    }

    /// A new analysis (`nil`: none could be made, silence until the next) when the user hears input frame `now`.
    /// Returns the clicks from `now` on, also kept in `clicks`.
    @discardableResult
    public mutating func plan(_ analysis: Analysis?, now: Int64) -> [Click] {
        let now = Double(now)
        commit(upTo: now)
        previous = planned
        planned = []
        clicks = []
        // No analysis for a while (the click was off): what comes may be another song.
        if now >= horizonEnd {
            recent = []
            forgetVotes()
        }
        horizonEnd = now + Self.horizonSeconds * rate
        lastAnalysis = analysis
        if let analysis {
            recent.append(analysis)
            if recent.count > Self.rememberedWindows { recent.removeFirst() }
        }
        return planAgain(now: now)
    }

    /// The clicks of the last analysis from `now` to its horizon, with the meter as it is.
    private mutating func planAgain(now: Double) -> [Click] {
        guard let analysis = lastAnalysis, analysis.end - analysis.musicStart >= Self.minimumMusicSeconds * rate else { return [] }
        if Self.countsUnits(meter) {
            planUnits(analysis, now: now, until: horizonEnd)
        } else {
            planBeats(analysis, now: now, until: horizonEnd)
        }
        plannedManual = Self.countsUnits(meter)
        clicks = mapped(planned, after: now, until: horizonEnd)
        return clicks
    }

    /// A new meter, typed tempo or accent while the user hears input frame `now`. Returns the clicks from `now` on:
    /// only the accent changed, the same clicks; otherwise planned again at once from the last analysis, up to its
    /// own horizon, the count starting again. None once the horizon is past, or after a pause.
    @discardableResult
    public mutating func setMeter(_ meter: ClickMeter, now: Int64) -> [Click] {
        guard meter != self.meter else { return clicks }
        let accentOnly = meter.meter == self.meter.meter && meter.bpm == self.meter.bpm
        self.meter = meter
        if accentOnly {
            clicks = mapped(planned, after: Double(now), until: horizonEnd)
            return clicks
        }
        planned = []
        previous = []
        clicks = []
        units = nil
        heard = nil
        forgetVotes()
        groupScores = []
        level = nil
        unit = nil
        unitScores = []
        if Double(now) >= horizonEnd {
            lastAnalysis = nil
            recent = []
        }
        if lastAnalysis == nil { bpm = nil }
        recastUnits()
        return planAgain(now: Double(now))
    }

    /// Whether `meter` clicks units of its own (a typed meter or tempo) rather than Apple's beats.
    static func countsUnits(_ meter: ClickMeter) -> Bool { meter.meter != nil || meter.bpm != nil }

    /// A pause began at input frame `frame`: the clicks after it go, and the count, the level and the accent start
    /// over with the next song. Returns the clicks left.
    @discardableResult
    public mutating func reset(pauseAt frame: Int64) -> [Click] {
        clicks.removeAll { $0.frame >= frame }
        planned = []
        previous = []
        heard = nil
        units = nil
        forgetVotes()
        muted = nil
        groupScores = []
        level = nil
        pending = 0
        pendingRatio = nil
        unit = nil
        unitScores = []
        bpm = nil
        lastAnalysis = nil
        recent = []
        return clicks
    }

    /// Whether more readings would tell the accent sooner: in Auto with the accent on, not sure of it yet, and on little
    /// music (`music` seconds: reading a longer window costs more and says little more).
    public func isSearching(music: Double) -> Bool {
        meter.accent && !Self.countsUnits(meter) && !accentSure && music < Self.searchSeconds
    }

    /// Whether the click is getting in sync with the music while the user hears input frame `now`: too few windows agree
    /// yet, the last ones were off the clicks planned, or the click was muted past what was planned.
    public func isSyncing(now: Int64) -> Bool { !synced || Double(now) >= horizonEnd }

    /// An analysis made with the click muted (the tempo is read all the same): kept for `unmute`.
    public mutating func hear(_ analysis: Analysis) { muted = analysis }

    /// The click unmuted while the user hears input frame `now`: the clicks at once from the last window heard muted, if
    /// it is recent; the first beat is looked for again. Otherwise the clicks already planned.
    public mutating func unmute(now: Int64) -> [Click] {
        defer { muted = nil }
        guard let muted, Double(now) - muted.end <= Self.mutedSeconds * rate,
              muted.end > lastAnalysis?.end ?? -.infinity else {
            clicks.removeAll { $0.frame < now }
            return clicks
        }
        return plan(muted, now: now)
    }

    // MARK: - Planning

    private mutating func forgetVotes() {
        scores = []
        run = nil
        accentSure = false
        loseSync()
        wasSynced = false
    }

    private mutating func loseSync() {
        agreement = nil
        synced = false
    }

    private mutating func agree(on place: Int) {
        agreement = (place, agreement?.place == place ? agreement!.count + 1 : 1)
        guard agreement!.count >= Self.accentReadings else { return }
        synced = true
        wasSynced = true
    }

    /// Whether the clicks planned before this window are off its `grid` of `period`, by more than one click may move.
    private func isOffClicks(_ grid: [Double], period: Double) -> Bool {
        guard wasSynced, let last = grid.last else { return false }
        let distances = previous.filter { $0.time >= last - Self.comparedPeriods * period && $0.time <= last + 0.5 * period }
            .compactMap { entry in Self.nearest(entry.time, in: grid).map { abs($0 - entry.time) } }
        return !distances.isEmpty && Self.median(distances) > Self.glide * period
    }

    /// The beats of the plan heard by `now` become the count.
    private mutating func commit(upTo now: Double) {
        guard let entry = planned.last(where: { $0.time < now }) else { return }
        if plannedManual { units = entry } else { heard = entry }
    }

    private mutating func planBeats(_ analysis: Analysis, now: Double, until: Double) {
        let start = analysis.musicStart - 1e-6 * rate
        let window = analysis.beats.filter { $0 >= start && $0 <= analysis.end }
        guard window.count >= 4 else { return }
        let gaps = zip(window, window.dropFirst()).map { $1 - $0 }.suffix(Self.gapsForPeriod)
        var period = Self.median(Array(gaps))
        guard period >= Self.periodRange.lowerBound * rate, period <= Self.periodRange.upperBound * rate else { return }
        var beats = window
        var next = window.last! + period
        while next < until {
            beats.append(next)
            next += period
        }
        let onWindow = beats.filter { $0 <= analysis.end }
        let offClicks = isOffClicks(onWindow, period: period)
        var place: Int?

        if let level, let last = heard?.time, last > now - Self.levelMemory * level {
            let ratio = period / level
            if let relation = Self.levelRatios.first(where: { abs(ratio / $0 - 1) < Self.levelTolerance }) {
                pending = pendingRatio == relation ? pending + 1 : 1
                pendingRatio = relation
                if pending >= Self.levelConfirmations {
                    pending = 0
                } else {
                    period /= relation
                    beats = Self.walk(from: last, period: period, snappingTo: Self.grid(onWindow), until: until)
                }
            } else {
                pending = 0
            }
        } else {
            pending = 0
        }
        level = period
        bpm = 60 * rate / period
        if let last = heard?.time, last <= now - Self.glideMemory * period {
            // Nothing was played in between (the click was off): the count starts again from this window's bars.
            heard = nil
            scores = []
            run = nil
            agreement = nil
        }

        let bars = analysis.bars.filter { $0 >= start && $0 <= analysis.end }
        let barBeats = Self.beatsPerBar(beats: beats, bars: bars, tolerance: ClickTrack.barTolerance * rate)
        let anchor = bars.last.flatMap { bar in beats.indices.min { abs(beats[$0] - bar) < abs(beats[$1] - bar) } }
        if let bar = bars.last, var heard, barBeats > 0 {
            // This window's vote: the count at its last bar, counted on from the last beat heard.
            let ahead = Int(((bar - heard.time) / period).rounded())
            let voted = Self.modulo(heard.count + ahead, barBeats)
            vote(voted, into: &heard)
            place = voted
            if let run, run.count >= Self.accentReadings, heard.phase != run.place {
                heard.phase = run.place
                scores = [(run.place, Double(run.count))]
            }
            heard.beatsPerBar = barBeats
            self.heard = heard
        }

        var current = heard
        func emit(_ time: Double, _ index: Int) {
            var entry = current ?? Entry(time: time, count: -1, phase: nil, beatsPerBar: barBeats)
            entry.time = time
            entry.count += 1
            if entry.phase == nil, let anchor, barBeats > 0 {
                entry.phase = Self.modulo(entry.count - (index - anchor), barBeats)
                entry.beatsPerBar = barBeats
            }
            current = entry
            planned.append(entry)
        }
        let gliding = heard.map { $0.time > now - Self.glideMemory * period } ?? false
        for (index, beat) in beats.enumerated() {
            if beat >= until { break }
            if beat < now { continue }
            if let last = current?.time, beat <= last + 0.5 * period { continue }
            guard gliding, let first = current?.time else {
                emit(beat, index)
                continue
            }
            var last = first
            while true {
                let distance = beat - last
                if distance >= (1 - Self.glide) * period && distance <= (1 + Self.glide) * period {
                    emit(beat, index)
                    break
                }
                let step = min(max(distance, (1 - Self.glide) * period), (1 + Self.glide) * period)
                let time = last + step
                if time >= until { break }
                emit(time, index)
                last = time
                if beat <= time + 0.5 * step { break }
            }
        }
        // The first window places the first beat itself: that is its vote.
        if heard == nil || scores.isEmpty, let phase = current?.phase {
            scores = []
            run = nil
            agreement = nil
            cast(phase)
            place = phase
        }
        if offClicks { loseSync() } else if let place { agree(on: place) }
    }

    /// With a typed meter or tempo: a unit every `60 ÷ bpm ÷ beatUnits` seconds, or the meter's unit from the window
    /// (`typedUnit`, held), walking on from the last unit heard (or, at the start, from the window's last bar or beat),
    /// its phase drawn towards Apple's beats. The first of a bar moves by the same votes as in Auto, counted in units,
    /// where the typed bar is Apple's or divides it, and 9/8 over several of them by theirs (`voteGroup`); otherwise the
    /// count goes on from the start, as in the Studio.
    private mutating func planUnits(_ analysis: Analysis, now: Double, until: Double) {
        guard let (window, bars, barBeats) = music(analysis) else { return }
        let typed = meter.meter ?? Meter(beats: barBeats, unit: 4) ?? Meter(beats: 4, unit: 4)!
        let step: Double
        var votes = true
        var group: Int?
        var grid: [Double]
        var offClicks = false
        if let bpm = meter.bpm {
            step = 60 / bpm / Double(typed.beatUnits) * rate
            grid = Self.grid(window)
        } else {
            guard let found = typedUnit(window: window, bars: bars, barBeats: barBeats, typed: typed,
                                        eighths: analysis.eighths) else { return }
            let before = unit
            step = holdUnit(found.unit)
            offClicks = isOffClicks(found.grid, period: found.unit)
            if let before, abs(step / before - 1) >= Self.levelTolerance, let bar = bars.last, let last = units {
                // Another unit: the count of the one before means nothing, the bar's first unit is the count's.
                units = Entry(time: last.time, count: -Int(((bar - last.time) / step).rounded()), phase: 0,
                              beatsPerBar: typed.beats)
                scores = []
                groupScores = []
                loseSync()
            }
            votes = found.votes
            group = found.group
            grid = found.grid
        }
        var origin: Entry
        // Where Apple's bars do not place the first beat, or the tempo is not theirs, the count goes on from the start:
        // always the same place.
        let counts = meter.bpm != nil || !votes && group == nil
        var place: Int? = counts ? 0 : nil
        if var units, units.time > now - Self.glideMemory * step {
            units.beatsPerBar = typed.beats
            if votes, let bar = bars.last {
                let ahead = Int(((bar - units.time) / step).rounded())
                let voted = Self.modulo(units.count + ahead, typed.beats)
                vote(voted, into: &units)
                if !counts { place = voted }
            } else if let group, let bar = bars.last {
                let ahead = Int(((bar - units.time) / step).rounded())
                let voted = Self.modulo(units.count + ahead, group)
                voteGroup(voted, of: group, into: &units)
                place = voted
            }
            self.units = units
            origin = units
        } else {
            // The window's last bar (or beat) is the first unit of a bar; the walk starts one unit before now.
            let bar = bars.last ?? window.last!
            let back = ((bar - now) / step).rounded(.down) + 1
            origin = Entry(time: bar - back * step, count: -Int(back), phase: 0, beatsPerBar: typed.beats)
            scores = []
            groupScores = []
            agreement = nil
            place = 0
        }
        if offClicks { loseSync() } else if let place { agree(on: place) }
        bpm = 60 * rate / step / Double(typed.beatUnits)
        let times = meter.bpm != nil
            ? Self.walk(from: origin.time, period: step, snappingTo: grid, until: until)
            : Self.glide(from: origin.time, period: step, towards: grid, until: until)
        planned = times.enumerated().map { index, time in
            Entry(time: time, count: origin.count + index + 1, phase: origin.phase, beatsPerBar: typed.beats)
        }
    }

    /// The beats and bars of the music in the window and how many beats most bars have; `nil` with too few beats.
    private func music(_ analysis: Analysis) -> (beats: [Double], bars: [Double], barBeats: Int)? {
        let start = analysis.musicStart - 1e-6 * rate
        let beats = analysis.beats.filter { $0 >= start && $0 <= analysis.end }
        guard beats.count >= 4 else { return nil }
        let bars = analysis.bars.filter { $0 >= start && $0 <= analysis.end }
        return (beats, bars, Self.beatsPerBar(beats: beats, bars: bars, tolerance: ClickTrack.barTolerance * rate))
    }

    /// The votes for a typed meter's unit on the windows before the last one, which votes when it is planned: after a
    /// change of meter the unit is the one it would be had the meter been set all along.
    private mutating func recastUnits() {
        guard let typed = meter.meter, meter.bpm == nil else { return }
        for analysis in recent.last == lastAnalysis ? recent.dropLast() : recent[...] {
            guard analysis.end - analysis.musicStart >= Self.minimumMusicSeconds * rate,
                  let (beats, bars, barBeats) = music(analysis),
                  let found = typedUnit(window: beats, bars: bars, barBeats: barBeats, typed: typed,
                                        eighths: analysis.eighths) else { continue }
            _ = holdUnit(found.unit)
        }
    }

    /// The unit of a typed meter on this window, as the Studio takes it, whether Apple's bars place its first beat,
    /// and the window's units the clicks snap to: Apple's beats cut or thinned as in the Studio, or each of Apple's bars
    /// cut in the typed beats when the unit comes from the bar.
    private func typedUnit(window: [Double], bars: [Double], barBeats: Int, typed: Meter, eighths: Int?)
        -> (unit: Double, votes: Bool, grid: [Double], group: Int?)? {
        let gaps = zip(window, window.dropFirst()).map { $1 - $0 }.suffix(Self.gapsForPeriod)
        let period = Self.median(Array(gaps))
        guard period >= Self.periodRange.lowerBound * rate, period <= Self.periodRange.upperBound * rate else { return nil }
        let appleBPM = 60 * rate / period
        let fit = typed.fit(appleBar: barBeats, appleBPM: appleBPM, eighths: eighths)
        // What the audio told is the beat itself: no need for the bar.
        let told = typed.isNineEight && eighths != nil
        // Four fast beats are one bar of 6/8, not two: each a dotted eighth.
        let dottedEighths = (typed.beats == 3 || typed.beats == 6) && typed.unit == 8 && barBeats == 4
            && appleBPM > Self.dottedEighthAboveBPM
        if dottedEighths || (!told && !fit.fits && typed.isCompound && typed.unit >= 8) {
            // A compound bar of eighths or finer: the bar is the same whatever beat the window heard: its units, if they fall on the window's grid.
            let bar = bars.count >= 2 ? Self.median(zip(bars, bars.dropFirst()).map { $1 - $0 }) : Double(barBeats) * period
            let parts = dottedEighths ? 6 : typed.beats
            let unit = bar / Double(parts)
            if ([1.0] + Self.levelRatios).contains(where: { abs(unit / period / $0 - 1) < Self.levelTolerance }) {
                return (unit, true, Self.cut(bars: bars, into: parts, unit: unit, from: window.first!, to: window.last!), nil)
            }
        }
        let units: [Double]
        if fit.unitsPerBeat >= 1 {
            let parts = Int(fit.unitsPerBeat.rounded())
            units = zip(window, window.dropFirst()).flatMap { a, b in (0..<parts).map { a + (b - a) * Double($0) / Double(parts) } }
                + [window.last!]
        } else {
            let every = Int((1 / fit.unitsPerBeat).rounded())
            let downbeat = bars.last ?? window.first!
            let anchor = window.indices.min { abs(window[$0] - downbeat) < abs(window[$1] - downbeat) }!
            units = window.indices.filter { Self.modulo($0 - anchor, every) == 0 }.map { window[$0] }
        }
        // 9/8 over several of Apple's bars: how many units one of them is.
        let group = typed.isNineEight && fit.applesBars > 1 && bars.count >= 2 ? typed.beats / fit.applesBars : nil
        return (period / fit.unitsPerBeat, fit.restartsOnApplesBars, units, group)
    }

    /// Each bar cut in `parts` equal units, and units of `unit` before the first bar and after the last, from `from` to
    /// `to`.
    static func cut(bars: [Double], into parts: Int, unit: Double, from: Double, to: Double) -> [Double] {
        guard let first = bars.first, let last = bars.last else { return [] }
        var units = zip(bars, bars.dropFirst()).flatMap { a, b in (0..<parts).map { a + (b - a) * Double($0) / Double(parts) } }
        var time = first - unit
        while time >= from - 0.5 * unit {
            units.insert(time, at: 0)
            time -= unit
        }
        time = last
        while time <= to + 0.5 * unit {
            units.append(time)
            time += unit
        }
        return units
    }

    /// The unit in use, by votes as the first beat of a bar: each window votes for its unit (one close to a unit
    /// already voted counts for it, and moves it there, following the tempo); the votes fade with a half life of
    /// `unitHalfLife` windows, and another unit takes over when it outscores the one in use by `accentLead` times.
    /// One window, or a few, hearing another level does not move the units.
    private mutating func holdUnit(_ found: Double) -> Double {
        let fade = pow(0.5, 1 / Self.unitHalfLife)
        for index in unitScores.indices { unitScores[index].score *= fade }
        if let index = unitScores.firstIndex(where: { abs(found / $0.unit - 1) < Self.levelTolerance }) {
            unitScores[index].unit = found
            unitScores[index].score += 1
        } else {
            unitScores.append((found, 1))
        }
        var top = unitScores[0]
        for entry in unitScores.dropFirst() where entry.score > top.score { top = entry }
        let current = unit.flatMap { unit in unitScores.first { abs($0.unit / unit - 1) < Self.levelTolerance } }
        if let current, abs(top.unit / current.unit - 1) >= Self.levelTolerance, top.score <= Self.accentLead * current.score {
            unit = current.unit
        } else {
            unit = top.unit
        }
        return unit!
    }

    private mutating func cast(_ place: Int) {
        let fade = pow(0.5, 1 / Self.accentHalfLife)
        for index in scores.indices { scores[index].score *= fade }
        if let index = scores.firstIndex(where: { $0.place == place }) {
            scores[index].score += 1
        } else {
            scores.append((place, 1))
        }
        run = (place, run?.place == place ? run!.count + 1 : 1)
        if run!.count >= Self.accentReadings { accentSure = true }
    }

    private mutating func vote(_ place: Int, into heard: inout Entry) {
        cast(place)
        var top = scores[0]
        for entry in scores.dropFirst() where entry.score > top.score { top = entry }
        let current = heard.phase.flatMap { phase in scores.first { $0.place == phase }?.score } ?? 0
        if heard.phase == nil || (top.place != heard.phase && top.score > Self.accentLead * current) {
            heard.phase = top.place
        }
    }

    /// As `vote`, for a bar of several of Apple's, `group` units each: where they fall in the count says which unit
    /// is on one, not which of them is the first, so the first moves by the fewest units that put it on one.
    private mutating func voteGroup(_ place: Int, of group: Int, into units: inout Entry) {
        let fade = pow(0.5, 1 / Self.groupHalfLife)
        for index in groupScores.indices { groupScores[index].score *= fade }
        if let index = groupScores.firstIndex(where: { $0.place == place }) {
            groupScores[index].score += 1
        } else {
            groupScores.append((place, 1))
        }
        let phase = units.phase ?? 0
        let here = Self.modulo(phase, group)
        let top = groupScores.max { $0.score < $1.score }!
        let current = groupScores.first { $0.place == here }?.score ?? 0
        guard top.place != here, top.score > Self.accentLead * current else { return }
        var shift = Self.modulo(top.place - here, group)
        if shift * 2 > group { shift -= group }
        units.phase = Self.modulo(phase + shift, units.beatsPerBar)
    }

    // MARK: - From beats to clicks

    /// The clicks of `entries` from `after` until `until`: in Auto one on each beat, the first of a bar accented where
    /// the count says; with a typed meter or tempo one on each unit, counted in its bars.
    private func mapped(_ entries: [Entry], after: Double, until: Double) -> [Click] {
        entries.filter { $0.time >= after && $0.time < until }.map { entry in
            let barBeats = entry.beatsPerBar > 0 ? entry.beatsPerBar : 4
            let first = plannedManual
                ? Self.modulo(entry.count - (entry.phase ?? 0), barBeats) == 0
                : entry.phase.map { Self.modulo(entry.count - $0, barBeats) == 0 } ?? false
            return Click(frame: Self.frame(entry.time), accent: meter.accent && first && (plannedManual || accentSure))
        }
    }

    // MARK: - Support

    /// Steps of `period` from `start` (left out) until `until`, each snapped to the nearest of `grid` when it is
    /// within `glide` of a period.
    static func walk(from start: Double, period: Double, snappingTo grid: [Double], until: Double) -> [Double] {
        var out: [Double] = []
        var time = start
        while time < until {
            time += period
            if let near = nearest(time, in: grid), abs(near - time) < glide * period { time = near }
            out.append(time)
        }
        return out
    }

    /// Like `walk`, on a grid of the units themselves: each step drawn towards the nearest unit within half a period,
    /// onto it within `glide` of a period, by `glide` of a period otherwise, so the steps realign gradually.
    static func glide(from start: Double, period: Double, towards units: [Double], until: Double) -> [Double] {
        var out: [Double] = []
        var time = start
        while time < until {
            time += period
            if let near = nearest(time, in: units), abs(near - time) < 0.5 * period {
                time += min(max(near - time, -glide * period), glide * period)
            }
            out.append(time)
        }
        return out
    }

    /// Beats and the points a half and a third of the way between two: where a click at another level falls.
    static func grid(_ beats: [Double]) -> [Double] {
        var points = beats
        for (a, b) in zip(beats, beats.dropFirst()) {
            points += [a + (b - a) / 3, a + (b - a) / 2, a + (b - a) * 2 / 3]
        }
        return Array(Set(points)).sorted()
    }

    /// How many beats most bars of the window have (the first such count on a tie); 4 without two bars.
    static func beatsPerBar(beats: [Double], bars: [Double], tolerance: Double) -> Int {
        guard bars.count >= 2 else { return 4 }
        var order: [Int] = []
        var counts: [Int: Int] = [:]
        for (start, end) in zip(bars, bars.dropFirst()) {
            let count = beats.filter { $0 >= start - tolerance && $0 < end - tolerance }.count
            if counts[count] == nil { order.append(count) }
            counts[count, default: 0] += 1
        }
        var best = order[0]
        for count in order.dropFirst() where counts[count]! > counts[best]! { best = count }
        return best
    }

    private static func nearest(_ time: Double, in sorted: [Double]) -> Double? {
        guard !sorted.isEmpty else { return nil }
        var low = 0, high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle] < time { low = middle + 1 } else { high = middle }
        }
        return [low - 1, low].filter { sorted.indices.contains($0) }.map { sorted[$0] }
            .min { abs($0 - time) < abs($1 - time) }
    }

    /// The median, the mean of the two middle ones for an even count.
    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    private static func frame(_ time: Double) -> Int64 { Int64(time.rounded()) }

    static func modulo(_ value: Int, _ divisor: Int) -> Int { ((value % divisor) + divisor) % divisor }

    static func floorDivide(_ value: Int, _ divisor: Int) -> Int {
        (value - modulo(value, divisor)) / divisor
    }
}
