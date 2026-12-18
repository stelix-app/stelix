// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import Foundation
import Observation
import StelixCore

/// The Live state for the view: level and mix chosen (persisted), phase, statistics and levels
/// from the engine. It never touches the audio: commands go through `ModeController.send`.
@MainActor @Observable final class LiveViewModel {
    /// At most 30 `setMix` per second; the last change always goes out.
    static let mixSendsPerSecond = 30.0
    static let levelKey = "live.level"
    static let mixKey = "live.mix"
    static let clickMeterKey = "live.clickMeter"
    static let audioPrivacyURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!

    /// The delay measurement with cross-correlation (⌥ on "Behind by", a debug feature).
    enum Measurement: Equatable {
        case measuring
        case done(seconds: Double)
        case failed(EngineFailure)
    }

    var level: LiveLevel {
        didSet {
            guard level != oldValue else { return }
            defaults.set(level.rawValue, forKey: Self.levelKey)
            // A level without its model, or the Live waiting for one: the Live restarts, so
            // ModeController checks the models before an engine runs (by design:
            // the Live stops, the audio goes back to normal, the banner asks).
            if let controller, controller.selected == .live, modelsMissing(level) || Self.waitsForModel(controller.phase) {
                controller.select(.live)
            } else {
                controller?.send(.setLiveLevel(level))
            }
        }
    }

    /// True when `level` lacks a model. Set by the app from `ModelLibrary`.
    @ObservationIgnored var modelsMissing: (LiveLevel) -> Bool = { _ in false }

    private static func waitsForModel(_ phase: ModePhase) -> Bool {
        if case .failed(let failure) = phase { return failure.message == .missingWeights }
        return false
    }

    /// The Live's tracks: the 4 stems, and the click where the beats exist (macOS 27).
    static var tracks: [Stem] { MusicAnalysis.available ? Stem.liveTracks : Stem.live }

    var mix: StemMix {
        didSet {
            guard mix != oldValue else { return }
            if let data = try? JSONEncoder().encode(mix) { defaults.set(data, forKey: Self.mixKey) }
            scheduleMixSend()
        }
    }

    /// `nil` until the current engine has said anything.
    private(set) var phase: LivePhase?
    /// They arrive only while the panel is open (telemetry).
    private(set) var stats: LiveStats?
    /// RMS per stem, from the last separated chunk.
    private(set) var levels: [Stem: Float] = [:]
    private(set) var permissionSuspected = false
    private(set) var measurement: Measurement?
    /// The tempo of what plays, from the engine (macOS 27, panel open); `nil` on silence.
    private(set) var tempo: Double?
    /// The tempo the click follows, in the meter's beat, from the engine (panel open, click on); `nil` without.
    private(set) var clickTempo: Double?
    /// The click is getting in sync, from the engine (panel open, click on).
    private(set) var clickSyncing = false
    /// The key of what plays, from the engine (macOS 27, panel open); `nil` on silence.
    private(set) var key: MusicalKey?
    /// Back to 0 with every new engine: leaving the Live and coming back starts at 0.
    private(set) var transpose: Transpose = .off
    /// The tuning: the song's, read by the engine with the panel open (always, while one is chosen), the one the user
    /// chose if any, and the offset the engine plays. Like the transpose it starts over with every new engine; a chosen
    /// tuning stays from song to song, each song getting its own offset.
    private(set) var tuning = TuningSetting()
    /// The Live click's meter, tempo and accent. The accent is kept across launches, on at first, as in the Studio; the
    /// meter and the tempo are Auto each time Live starts.
    private(set) var clickMeter: ClickMeter {
        didSet {
            guard clickMeter != oldValue else { return }
            if let data = try? JSONEncoder().encode(clickMeter) { defaults.set(data, forKey: Self.clickMeterKey) }
            controller?.send(.setClickMeter(clickMeter))
        }
    }

    @ObservationIgnored weak var controller: ModeController?
    @ObservationIgnored private let defaults: UserDefaults
    /// Once real sound has come in, only zeros are a silent app, not a missing permission.
    @ObservationIgnored private let capturePermission: CapturePermissionMemory
    @ObservationIgnored private var throttle = SendThrottle(interval: 1 / LiveViewModel.mixSendsPerSecond)
    /// The switches from before a solo, to put back when the stem is held again. Not saved across launches.
    @ObservationIgnored private var soloMemory = SoloMemory()
    @ObservationIgnored private var panelOpen = false

    let clickSound: ClickSoundModel
    /// The notes of Stelix's own click: the usual ones each time Live starts.
    private(set) var clickNotes = ClickNotes()
    @ObservationIgnored private let noteSender = ClickNoteSender()

    init(defaults: UserDefaults = .standard, clickSound: ClickSoundModel) {
        self.defaults = defaults
        self.clickSound = clickSound
        capturePermission = CapturePermissionMemory(defaults: defaults)
        level = LiveLevel.initial(stored: defaults.string(forKey: Self.levelKey))
        mix = Self.storedMix(defaults) ?? StemMix.allOn(Stem.live).fitting(Self.tracks)
        clickMeter = defaults.data(forKey: Self.clickMeterKey).flatMap { try? JSONDecoder().decode(ClickMeter.self, from: $0) }
            ?? ClickMeter()
    }

    // MARK: - View commands

    func apply(_ preset: Preset) {
        soloMemory.forget()
        mix = mix.applying(preset)
    }

    func setEnabled(_ stem: Stem, _ on: Bool) {
        soloMemory.forget()
        mix.controls[stem]?.enabled = on
    }

    /// Holding a stem's icon: that stem alone, or back to the switches from before its solo.
    func hold(_ stem: Stem) {
        mix = soloMemory.hold(stem, in: mix)
    }

    func setVolume(_ stem: Stem, _ volume: Float) {
        mix.controls[stem]?.volume = min(max(volume, 0), 1)
    }

    func raiseTranspose() { setTranspose(transpose.raised()) }
    func lowerTranspose() { setTranspose(transpose.lowered()) }

    /// Every click goes out at once: they are few, and each one changes the sound.
    func setTranspose(_ value: Transpose) {
        guard value != transpose else { return }
        transpose = value
        controller?.send(.setTranspose(semitones: value.semitones))
    }

    /// The tuning to hear, from the panel.
    func chooseTuning(_ heard: HeardTuning) { changeTuning { $0.choose(heard) } }

    /// ↺: each song as it is, again.
    func tuningBackToTheSong() { changeTuning { $0.backToTheSong() } }

    /// Tells the engine what changed: whether a chosen tuning must be read with the panel closed, and the offset.
    private func changeTuning(_ change: (inout TuningSetting) -> Void) {
        let before = tuning
        change(&tuning)
        if before.isChosen != tuning.isChosen { controller?.send(.holdTuning(tuning.isChosen)) }
        if before.offset != tuning.offset { controller?.send(.setPitchOffset(tenths: tuning.offset.tenths)) }
    }

    // MARK: - The click

    /// A meter from the menu or the two fields.
    func setMeter(_ meter: Meter) {
        clickMeter = ClickMeter(meter: meter, bpm: clickMeter.bpm, accent: clickMeter.accent)
    }

    /// Back to the meter Apple finds.
    func resetMeter() {
        clickMeter = ClickMeter(meter: nil, bpm: clickMeter.bpm, accent: clickMeter.accent)
    }

    /// The tempo the click field shows, in the meter's beat: the typed one, or in Auto the one the click follows (so
    /// typing starts from the same clicks), else Apple's counted in that beat; `nil` without any.
    var shownClickBPM: Double? {
        clickMeter.bpm ?? clickTempo ?? tempo.map { ClickTrack.autoBPM(apple: $0, meter: clickMeter.meter) }
    }

    /// The tempo's − and +: the next whole BPM; from Auto, a fixed tempo starting there.
    func stepClickBPM(up: Bool) {
        setClickBPM(ClickMeter.step(heard: shownClickBPM ?? 120, up: up))
    }

    /// A typed tempo.
    func setClickBPM(_ bpm: Double) {
        clickMeter = ClickMeter(meter: clickMeter.meter, bpm: bpm, accent: clickMeter.accent)
    }

    /// Back to Apple's beats.
    func setClickAuto() {
        clickMeter = ClickMeter(meter: clickMeter.meter, bpm: nil, accent: clickMeter.accent)
    }

    /// The accent on the first click of the bar, on or off.
    func setAccent(_ on: Bool) {
        clickMeter = ClickMeter(meter: clickMeter.meter, bpm: clickMeter.bpm, accent: on)
    }

    /// The note of Stelix's own click.
    func setClickNote(_ part: ClickSoundModel.Part, _ note: ClickPitch) {
        guard clickNotes[part] != note else { return }
        clickNotes[part] = note
        noteSender.schedule { [weak self] in self?.sendClickSound() }
    }

    /// The user's sounds have changed.
    func clickFilesChanged(soon: Bool) {
        if soon {
            noteSender.schedule { [weak self] in self?.sendClickSound() }
        } else {
            sendClickSound()
        }
    }

    private func sendClickSound() {
        guard controller?.selected == .live else { return }
        controller?.send(.setClickSound(clickSound.settings(clickNotes)))
    }

    /// For a new engine, which starts with Stelix's own sound at the usual notes.
    private var clickSoundCommands: [Command] {
        let settings = clickSound.settings(clickNotes)
        return settings == ClickSoundSettings() ? [] : [.setClickSound(settings)]
    }

    func selectLevel(_ level: LiveLevel) {
        self.level = level
    }

    func openAudioPrivacySettings() {
        NSWorkspace.shared.open(Self.audioPrivacyURL)
    }

    /// Asks the engine to measure the real delay (6 s of capture).
    func measureDelay() {
        guard phase == .running, measurement != .measuring else { return }
        measurement = .measuring
        controller?.send(.debugMeasureDelay)
    }

    /// Level for the meter, from 0 to 1: the RMS in dB between -60 and 0.
    func meter(_ stem: Stem) -> Double {
        guard let rms = levels[stem], rms > 0 else { return 0 }
        let db = 20 * log10(Double(rms))
        return min(max((db + 60) / 60, 0), 1)
    }

    // MARK: - From the app

    /// What a new Live engine receives first, read at the moment of starting: a click on the transpose while
    /// the engine started was not sent (`ModeController.send` drops it), so it goes with the start.
    var startCommands: [Command] {
        [.startLive(level: level, mix: mix), .setClickMeter(clickMeter)] + clickSoundCommands
            + (transpose.isOff ? [] : [.setTranspose(semitones: transpose.semitones)])
            + (tuning.isChosen ? [.holdTuning(true)] : [])
            + (tuning.offset.isZero ? [] : [.setPitchOffset(tenths: tuning.offset.tenths)])
    }

    /// A new engine is about to be born: nothing the old one said is valid anymore. Live starts with the click off, its
    /// meter and tempo on Auto, its notes the usual ones and the Controls box closed: opened by hand, it stays as it was left until Live ends, by
    /// choice or for silence.
    func resetForNewEngine() {
        defaults.set(false, forKey: ControlsState.liveKey)
        mix = mix.withClickOff()
        clickMeter = clickMeter.withAutoMeterAndTempo()
        clickNotes = ClickNotes()
        soloMemory.forget()
        phase = nil
        stats = nil
        levels = [:]
        permissionSuspected = false
        measurement = nil
        tempo = nil
        clickTempo = nil
        clickSyncing = false
        key = nil
        tuning = TuningSetting()
        transpose = .off
    }

    /// Telemetry on only while the panel is open.
    func setPanelOpen(_ open: Bool) {
        panelOpen = open
        // With the panel closed the engine sends no tempo or key (it analyzes only for the click), nor the tuning unless
        // one is chosen: an old number must not show on reopening. If the music did not pause meanwhile, the engine sends
        // the key and the tuning again at once. A chosen tuning keeps its offset meanwhile.
        if !open {
            tempo = nil
            clickTempo = nil
            clickSyncing = false
            key = nil
            changeTuning { $0.read(nil) }
        }
        controller?.send(.setTelemetry(open))
    }

    func handle(_ event: Event) {
        switch event {
        case .live(let newPhase):
            phase = newPhase
            // The engine starts with telemetry off: if the panel is open it is turned on again.
            if newPhase == .warming, panelOpen { controller?.send(.setTelemetry(true)) }
            if newPhase != .running, measurement == .measuring { measurement = nil }
        case .liveStats(let newStats):
            stats = newStats
        case .levels(let newLevels):
            levels = newLevels
            capturePermission.heard(levels: newLevels)
            if permissionSuspected, newLevels.values.contains(where: { $0 > 0 }) { permissionSuspected = false }
        case .permissionSuspected:
            if !capturePermission.confirmed { permissionSuspected = true }
        case .measuredDelay(let seconds):
            measurement = .done(seconds: seconds)
        case .tempo(let bpm):
            tempo = bpm
        case .clickTempo(let bpm):
            clickTempo = bpm
        case .clickSyncing(let syncing):
            clickSyncing = syncing
        case .key(let value):
            key = value
        case .tuning(let value):
            changeTuning { $0.read(value) }
        case .failure(let failure):
            if failure.code == "measure" { measurement = .failed(failure) }
        default:
            break
        }
    }

    // MARK: - Sending the mix

    private func scheduleMixSend() {
        let now = ProcessInfo.processInfo.systemUptime
        switch throttle.request(at: now) {
        case .sendNow:
            controller?.send(.setMix(mix))
        case .sendAt(let at):
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(at - now, 0)))
                guard let self else { return }
                self.throttle.fired(at: ProcessInfo.processInfo.systemUptime)
                self.controller?.send(.setMix(self.mix))
            }
        case .alreadyScheduled:
            break
        }
    }

    /// A saved mix is valid only with the 4 Live stems (the click is added off, or dropped before macOS 27) and
    /// volumes between 0 and 1 (`StemMix.restored`).
    private static func storedMix(_ defaults: UserDefaults) -> StemMix? {
        guard let data = defaults.data(forKey: mixKey),
              let mix = try? JSONDecoder().decode(StemMix.self, from: data) else { return nil }
        return StemMix.restored(mix, for: tracks)
    }
}
