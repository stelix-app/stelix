// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Accelerate
import Foundation
import StelixCore

/// The Live tempo and key, while the Live plays and the panel is open, and the Live click while it plays.
/// When `LiveAnalysisClock` says so, the input that arrived since the last time is copied from the ring (never in
/// the IOProc, never on the ML thread), mixed to mono and kept for `LiveTempoWindow.seconds`. The tempo, every
/// `LiveTempoWindow.hop` s on all of it, passes through `TempoFollower` and leaves as `.tempo(bpm:)`;
/// the key, on the last `LiveKeyWindow.seconds`, every 2 s while none shows and every 4 s while one does,
/// passes through `KeyFollower` and leaves as `.key`; both only when they change. Both are read around
/// what the user hears (the newest input minus the Live delay), not at the newest input. On silence
/// there is no analysis and tempo and key are `nil`. Half a second of silence (`LivePauseWatch`, the gap
/// between two songs) restarts the key, and its window starts after it. The tuning, with the panel open, every
/// `LiveTuningWindow.hop` s on the last `LiveTuningWindow.music(available:sincePause:delay:)` seconds, passes through
/// `TuningFollower` and leaves as `.tuning`, only when it changes; a pause restarts it like the key, and another song
/// without a pause hides it as it hides the key (`TuningFollower.away`). The input is the
/// tap's, before the model and the transpose: the tuning read is the song's, never the offset the user put on it.
/// With the panel closed and the click silent nothing is analyzed, unless the user chose a tuning (`tuningHeld`): then
/// the tuning goes on being read and sent, so that each new song gets its offset. If the music did not pause meanwhile,
/// the key and the tuning come back at once on reopening; another song begun meanwhile without a pause hides them as
/// the readings that follow disagree.
///
/// While the click plays (`clickOn`), panel open or closed, the tempo window is analyzed every
/// `LiveClickPlanner.hop` s (`searchHop` while it looks for the accent on little music) from
/// `LiveClickPlanner.minimumMusicSeconds` of music, not across a pause, and `LiveClickPlanner` turns each analysis into
/// the clicks to play, handed to `onClicks`. A pause drops the clicks after it and starts the count again. Muted, with
/// the panel open, the windows read for the number are kept: unmuting clicks at once. While it gets in sync
/// `LiveClickSync` says so to the app, as `.clickSyncing`.
///
/// Everything here runs on the Live `control` queue, except the analysis, which comes back to it.
final class LiveTempo: @unchecked Sendable {
    /// At the first tick the window starts with what the ring already holds, up to this:
    /// opening the panel during a song gives a number at once. The ring holds at least 12 s.
    static let initialSeconds = 10.0
    /// The Live tick.
    static let tickSeconds = 0.05

    private let control: DispatchQueue
    private let emit: @Sendable (Event) -> Void
    /// The clicks to play from now on, in input frames, for `pipeline`: each call replaces the ones before.
    var onClicks: (LivePipeline, [LiveClickPlanner.Click]) -> Void = { _, _ in }

    private var running = false
    /// The panel is closed and the click silent, with the Live playing: the key stays in `keyFollower` for the
    /// reopening.
    private var suspended = false
    /// The panel was open at the last tick while running: what the app shows is ours to keep up to date.
    private var panelShown = false
    /// Every tick while the Live plays, panel open or not.
    private var pauseWatch = LivePauseWatch()
    /// `pauseWatch.pauses` when the panel closed.
    private var pausesAtSuspend = 0
    private var clock = LiveAnalysisClock()
    /// When the number was last analyzed: every `LiveTempoWindow.hop`, also while the click analyzes more often.
    private var lastNumber = -Double.infinity
    private var pipelineID: ObjectIdentifier?
    private weak var pipeline: LivePipeline?
    private var rate = 0.0
    /// Mono input, the last `LiveTempoWindow.seconds` at `rate`.
    private var history: [Float] = []
    private var copiedUpTo: Int64 = 0
    private var analyzing = false
    private var analysis: Task<Void, Never>?
    /// Discards an analysis that finishes after a stop or a new pipeline.
    private var generation = 0
    /// Discards a key or tuning analysis that finishes after a pause restarted them.
    private var keyGeneration = 0
    /// Discards a click analysis that finishes after a pause restarted the count.
    private var clickGeneration = 0
    private var follower = TempoFollower()
    private var keyFollower = KeyFollower()
    private var tuningFollower = TuningFollower()
    /// When the tuning was last read: every `LiveTuningWindow.hop` with the panel open or the tuning held.
    private var lastTuning = -Double.infinity
    /// What the app was told last; `.none` before anything was said.
    private var sent: Double??
    private var sentKey: MusicalKey??
    private var sentTuning: Tuning??
    /// The pitch classes of the last sure tuning reading: near the edge of a semitone they put the key on the
    /// tuning's grid (`KeyCheck`).
    private var tuningNotes = PitchClassProfile.empty
    /// The user chose a tuning: it is read with the panel closed too, and sent.
    private var tuningHeld = false
    private var sentClickTempo: Double??
    private var sentClickSyncing: Bool?
    private var clickSync = LiveClickSync()
    private var clickMeter = ClickMeter()
    private var planner: LiveClickPlanner?
    /// `clickOn` at the last tick while running.
    private var clickWasOn = false

    init(control: DispatchQueue, emit: @escaping @Sendable (Event) -> Void) {
        self.control = control
        self.emit = emit
    }

    /// From the Live tick (20 Hz). `peak`: of the input since the last tick (0 if the output is not running).
    /// `clickOn`: the click plays (its gain in the mix is above 0).
    func tick(pipeline: LivePipeline?, playing: Bool, panelOpen: Bool, tuningHeld: Bool = false, clickOn: Bool, peak: Float,
              now: Double) {
        self.tuningHeld = tuningHeld
        guard let pipeline, playing else {
            if running || suspended { stop(tellApp: true) }
            return
        }
        let id = ObjectIdentifier(pipeline)
        if (running || suspended) && id != pipelineID { stop(tellApp: false) }
        let pauseBegan = pauseWatch.observe(peak: peak, seconds: Self.tickSeconds)
        guard panelOpen || clickOn || tuningHeld else {
            if running { suspend() }
            return
        }
        if !running || id != pipelineID {
            let resuming = suspended && id == pipelineID && pauseWatch.pauses == pausesAtSuspend
            let resumed = resuming ? keyFollower : nil
            let resumedTuning = resuming ? tuningFollower : nil
            let resumedNotes = tuningNotes
            let watch = pauseWatch
            stop(tellApp: false)
            pauseWatch = watch
            if var resumedTuning {
                resumedTuning.resume()
                tuningFollower = resumedTuning
                tuningNotes = resumedNotes
            }
            running = true
            pipelineID = id
            self.pipeline = pipeline
            rate = pipeline.timing.deviceRate
            copiedUpTo = max(0, pipeline.ring.writtenFrames - Int64(Self.initialSeconds * rate))
            planner = LiveClickPlanner(rate: rate, meter: clickMeter)
            if var resumed {
                resumed.resume()
                keyFollower = resumed
            }
        }
        if panelOpen != panelShown {
            // The app clears what it showed when the panel closes; on opening it gets the key again, if no pause
            // came in between, and the next number.
            panelShown = panelOpen
            sent = .none
            sentKey = .none
            sentTuning = .none
            sentClickTempo = .none
            sentClickSyncing = nil
            follower.reset()
            if panelOpen, let key = keyFollower.key { sendKey(key) }
            if panelOpen, let tuning = tuningFollower.shown { sendTuning(tuning) }
        }
        if pauseBegan {
            // Another song, most likely: the key and the click start over (an analysis under way is still on the
            // old one). The pause began half a second of input ago.
            keyFollower.reset()
            sendKey(nil)
            resetTuning()
            sendTuning(nil)
            keyGeneration += 1
            clickGeneration += 1
            let pauseStart = pipeline.ring.writtenFrames - Int64((LivePauseWatch.seconds * rate).rounded())
            if let clicks = planner?.reset(pauseAt: pauseStart) { onClicks(pipeline, clicks) }
        }
        if clickOn, !clickWasOn {
            // Unmuted: the clicks at once from the last window heard muted, and a new one as soon as it can be.
            clock.restartTempo()
            if var planner = planner {
                let clicks = planner.unmute(now: Self.heardFrame(pipeline))
                self.planner = planner
                onClicks(pipeline, clicks)
                sendClickTempo(planner.bpm)
            }
        }
        clickWasOn = clickOn
        let syncing = planner?.isSyncing(now: Self.heardFrame(pipeline)) ?? false
        sendClickSyncing(clickSync.shows(clickOn: clickOn, musicSincePause: pauseWatch.musicSincePause,
                                         syncing: syncing, now: now))
        guard !analyzing else { return }
        let due = clock.due(at: now, keyShown: keyFollower.key != nil, clickOn: clickOn, panelOpen: panelOpen,
                            searching: planner?.isSearching(music: min(Double(history.count) / rate,
                                                                       pauseWatch.musicSincePause ?? .infinity)) ?? false)
        let tuningTime = (panelOpen || tuningHeld) && now - lastTuning >= LiveTuningWindow.hop - 0.01
        guard due.tempo || due.key || tuningTime else { return }
        guard copyNewInput(from: pipeline.ring) else { return }
        if tuningTime { lastTuning = now }

        let minimum = clickOn ? LiveClickPlanner.minimumMusicSeconds : LiveTempoWindow.minimumMusic
        guard let music = LiveTempoWindow.musicSeconds(peaks: blockPeaks(), minimum: minimum) else {
            follower.reset()
            keyFollower.reset()
            resetTuning()
            send(nil)
            sendKey(nil)
            sendTuning(nil)
            if due.tempo, clickOn { plan(nil) }
            return
        }
        // The click's window does not reach back across a pause: the song before it would set the grid.
        let tempoMusic = clickOn ? min(music, pauseWatch.musicSincePause ?? .infinity) : music
        let clickDue = due.tempo && clickOn && tempoMusic >= LiveClickPlanner.minimumMusicSeconds
        let numberTime = due.tempo && panelOpen && now - lastNumber >= LiveTempoWindow.hop - 0.01
        let numberDue = numberTime && tempoMusic >= LiveTempoWindow.minimumMusic
        if numberTime { lastNumber = now }
        if numberTime, !numberDue {
            follower.reset()
            send(nil)
        }
        if due.tempo, clickOn, !clickDue { plan(nil) }
        let keyMusic = due.key ? LiveKeyWindow.music(available: music, sincePause: pauseWatch.musicSincePause) : nil
        let tuningMusic = tuningTime ? LiveTuningWindow.music(available: music, sincePause: pauseWatch.musicSincePause,
                                                              delay: pipeline.timing.delaySeconds) : nil
        guard clickDue || numberDue || keyMusic != nil || tuningMusic != nil else { return }

        analyzing = true
        let delay = pipeline.timing.delaySeconds
        // Read where the user listens, not at the newest input: what is heard is `delay` behind it.
        let tempoSamples = clickDue || numberDue ? Array(history.suffix(Int(tempoMusic * rate))) : []
        let windowStart = copiedUpTo - Int64(tempoSamples.count)
        let listening = LiveTempoWindow.listeningTime(musicSeconds: tempoMusic, delaySeconds: delay)
        let keySamples = keyMusic.map { Array(history.suffix(Int($0 * rate))) } ?? []
        let keyListening = LiveTempoWindow.listeningTime(musicSeconds: keyMusic ?? 0, delaySeconds: delay)
        // The tuning of the music in the window up to what is heard: the newest `delay` is not out yet, and before
        // the music there is the pause, or the song before it (`tuningMusic` already leaves both out).
        let heardEnd = max(0, history.count - Int(delay * rate))
        let tuningSamples = tuningMusic.map { music in
            Array(history[max(0, heardEnd - Int(music * rate))..<heardEnd])
        } ?? []
        let rate = rate
        let generation = generation
        let keyGeneration = keyGeneration
        let clickGeneration = clickGeneration
        // Muted, the window read for the number is kept for the unmute, if it does not reach back across a pause.
        let hearMuted = numberDue && !clickOn && tempoMusic <= pauseWatch.musicSincePause ?? .infinity
        analysis = Task.detached(priority: .utility) { [self] in
            // Alongside the beats, not before them: the clicks are planned as soon as the beats are there.
            async let reading: TuningReading? = tuningSamples.isEmpty ? nil
                : TuningScanner.reading(mono: tuningSamples, rate: rate)
            let found = tempoSamples.isEmpty ? nil : await TempoAnalysis.analyze(mono: tempoSamples, rate: rate, key: false)
            // Read whatever the meter: 9/8 may be set between two analyses, and it takes a few milliseconds.
            let clickWindow = !clickDue && !hearMuted ? nil : LiveClickPlanner.Analysis(apple: found?.beats, bars: found?.bars,
                                                                          start: windowStart, mono: tempoSamples, rate: rate)
            // The clicks as soon as the beats are there, not after the key: every moment is planned from further back.
            control.async { [self] in
                guard generation == self.generation else { return }
                if clickGeneration == self.clickGeneration {
                    if clickDue { plan(clickWindow) }
                    if hearMuted, let clickWindow { planner?.hear(clickWindow) }
                }
                if numberDue, panelShown {
                    send(follower.observe(found?.beats.flatMap { TempoMap(beats: $0).bpm(at: listening) }))
                }
            }
            let read = await reading
            control.async { [self] in
                guard generation == self.generation else { return }
                if keyMusic == nil { analyzing = false }
                if let read, keyGeneration == self.keyGeneration, panelShown || self.tuningHeld {
                    let tuning = read.tuning
                    if tuning != nil { tuningNotes = read.notes }
                    sendTuning(tuningFollower.observe(tuning))
                    // The tuning can put the key shown on another grid.
                    if let key = keyFollower.key { sendKey(key) }
                }
            }
            guard keyMusic != nil else { return }
            let keys = await TempoAnalysis.keys(mono: keySamples, rate: rate)
            control.async { [self] in
                guard generation == self.generation else { return }
                analyzing = false
                if keyGeneration == self.keyGeneration, panelShown {
                    sendKey(keyFollower.observe(keys.flatMap { KeyMap(spans: $0).key(at: keyListening) }))
                }
            }
        }
    }

    /// The Live click's meter, typed tempo and accent: the clicks already planned follow it at once.
    func setClickMeter(_ meter: ClickMeter) {
        clickMeter = meter
        guard var planner, let pipeline else { return }
        let clicks = planner.setMeter(meter, now: Self.heardFrame(pipeline))
        self.planner = planner
        onClicks(pipeline, clicks)
        sendClickTempo(planner.bpm)
    }

    /// Live stopped or rebuilt: everything starts over. `tellApp` sends `nil` if a number was on screen.
    func stop(tellApp: Bool) {
        if tellApp, case .some(.some) = sent { emit(.tempo(bpm: nil)) }
        if tellApp, case .some(.some) = sentKey { emit(.key(nil)) }
        if tellApp, case .some(.some) = sentTuning { emit(.tuning(nil)) }
        if tellApp, case .some(.some) = sentClickTempo { emit(.clickTempo(bpm: nil)) }
        if tellApp, sentClickSyncing == true { emit(.clickSyncing(false)) }
        halt()
        pipelineID = nil
        suspended = false
        pauseWatch = LivePauseWatch()
        follower.reset()
        keyFollower.reset()
        resetTuning()
    }

    /// The panel closed with the Live playing and the click silent: no analysis, the app clears what it showed;
    /// the key and the tuning stay in their followers and the pipeline in `pipelineID`, to come back if the music does
    /// not pause.
    private func suspend() {
        halt()
        suspended = true
        pausesAtSuspend = pauseWatch.pauses
        follower.reset()
    }

    private func halt() {
        generation += 1
        analysis?.cancel()
        analysis = nil
        running = false
        panelShown = false
        clickWasOn = false
        history = []
        copiedUpTo = 0
        analyzing = false
        clock = LiveAnalysisClock()
        lastNumber = -.infinity
        lastTuning = -.infinity
        sent = .none
        sentKey = .none
        sentTuning = .none
        sentClickTempo = .none
        sentClickSyncing = nil
        clickSync = LiveClickSync()
        if planner != nil, let pipeline { onClicks(pipeline, []) }
        planner = nil
        pipeline = nil
    }

    // MARK: - Support

    /// The planner's clicks from the analysis (`nil`: none), at what the user hears now.
    private func plan(_ found: LiveClickPlanner.Analysis?) {
        guard var planner, let pipeline else { return }
        let clicks = planner.plan(found, now: Self.heardFrame(pipeline))
        self.planner = planner
        onClicks(pipeline, clicks)
        sendClickTempo(planner.bpm)
    }

    /// To a tenth of a BPM, as the field shows it.
    private func sendClickTempo(_ bpm: Double?) {
        guard panelShown else { return }
        let shown = bpm.map { ($0 * 10).rounded() / 10 }
        if case .some(let previous) = sentClickTempo, previous == shown { return }
        sentClickTempo = .some(shown)
        emit(.clickTempo(bpm: shown))
    }

    private func sendClickSyncing(_ syncing: Bool) {
        guard panelShown, sentClickSyncing != syncing else { return }
        sentClickSyncing = syncing
        emit(.clickSyncing(syncing))
    }

    /// The input frame the user hears now: the newest minus the Live delay.
    private static func heardFrame(_ pipeline: LivePipeline) -> Int64 {
        pipeline.ring.writtenFrames - Int64(pipeline.timing.delayFrames)
    }

    private func send(_ bpm: Double?) {
        guard panelShown else { return }
        if case .some(let previous) = sent, previous == bpm { return }
        sent = .some(bpm)
        emit(.tempo(bpm: bpm))
    }

    private func resetTuning() {
        tuningFollower.reset()
        tuningNotes = .empty
    }

    /// The key, near the edge of a semitone put on the grid of the tuning shown.
    private func sendKey(_ found: MusicalKey?) {
        guard panelShown else { return }
        let key = found.map { key in tuningFollower.shown.map { KeyCheck.key(key, tuning: $0, notes: tuningNotes) } ?? key }
        if case .some(let previous) = sentKey, previous == key { return }
        sentKey = .some(key)
        emit(.key(key))
    }

    /// To the app with the panel open, and with it closed while a chosen tuning needs the offset of each song.
    private func sendTuning(_ tuning: Tuning?) {
        guard panelShown || tuningHeld else { return }
        if case .some(let previous) = sentTuning, previous == tuning { return }
        sentTuning = .some(tuning)
        emit(.tuning(tuning))
    }

    /// Appends the frames written since the last copy. `false` if they could not be read (too many,
    /// or overwritten meanwhile): the window starts over from now.
    private func copyNewInput(from ring: SPSCRingBuffer) -> Bool {
        let written = ring.writtenFrames
        var start = copiedUpTo
        let limit = Int64(Self.initialSeconds * rate)
        if written - start > limit {
            // A gap (the queue was busy, the Mac slept): what is older than the window is lost anyway.
            history = []
            start = written - limit
        }
        let frames = Int(written - start)
        guard frames > 0 else { return true }
        let channels = ring.channels
        var interleaved = [Float](repeating: 0, count: frames * channels)
        let ok = interleaved.withUnsafeMutableBufferPointer { ring.copy(from: start, frames: frames, into: $0.baseAddress!) }
        copiedUpTo = written
        guard ok else {
            history = []
            return false
        }
        var mono = [Float](repeating: 0, count: frames)
        interleaved.withUnsafeBufferPointer { source in
            mono.withUnsafeMutableBufferPointer { target in
                for channel in 0..<channels {
                    vDSP_vadd(source.baseAddress! + channel, vDSP_Stride(channels), target.baseAddress!, 1,
                              target.baseAddress!, 1, vDSP_Length(frames))
                }
                var scale = 1 / Float(channels)
                vDSP_vsmul(target.baseAddress!, 1, &scale, target.baseAddress!, 1, vDSP_Length(frames))
            }
        }
        history.append(contentsOf: mono)
        let keep = Int(LiveTempoWindow.seconds * rate)
        if history.count > keep { history.removeFirst(history.count - keep) }
        return true
    }

    /// The peak of each block of the window, aligned to its end (the last block is whole).
    private func blockPeaks() -> [Float] {
        let block = max(1, Int(LiveTempoWindow.blockSeconds * rate))
        let count = history.count / block
        let offset = history.count - count * block
        return history.withUnsafeBufferPointer { samples in
            (0..<count).map { index in
                var peak: Float = 0
                vDSP_maxmgv(samples.baseAddress! + offset + index * block, 1, &peak, vDSP_Length(block))
                return peak
            }
        }
    }
}
