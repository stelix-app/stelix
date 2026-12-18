// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

/// The Studio state as the app sees it: what is being done, the stems in the player, what to retry.
/// It is pure: every action and every event returns the commands to send to the engine, and whoever uses it
/// (`StudioViewModel`) forwards them. One thing at a time: while a job runs, or until
/// the engine has answered a cancellation, another does not start (the engine would say "busy").
public struct StudioSession: Sendable, Equatable {
    public enum Stage: Equatable, Sendable {
        case idle
        /// The seconds recorded so far.
        case recording(seconds: Double)
        case separating(progress: Double, step: JobStep)
        case ready(StemsResult)
        case failed(EngineFailure)
    }

    /// The live waveform columns that are kept: more than fit in the panel.
    public static let waveCap = 600
    /// A Stop before this throws the recording away instead of separating it.
    public static let minimumRecordingSeconds = 1.0

    /// Where the stems come from: a Studio recording or a dragged or chosen file.
    public enum Source: Equatable, Sendable {
        case recording(path: String)
        case file(path: String)

        public var path: String {
            switch self {
            case .recording(let path), .file(let path): path
            }
        }
    }

    private enum Job: Equatable, Sendable {
        case record
        case file(path: String)
    }

    private enum Kind: Equatable, Sendable {
        case recording, separation
    }

    public private(set) var stage: Stage = .idle
    /// The stems loaded in the engine's player; they remain after a cancellation or a job error.
    public private(set) var result: StemsResult?
    public private(set) var position: Double = 0
    /// The last seek, until the engine gives a nearby position; `staleTicks` counts the discarded ticks.
    private var pendingSeek: PendingSeek?
    private struct PendingSeek: Sendable, Equatable {
        var target: Double
        var staleTicks: Int
    }
    static let seekTolerance = 0.25
    static let maxStaleTicks = 3
    public private(set) var playing = false
    /// The Mac has been silent for 3 s while recording: the permission may be missing.
    public private(set) var permissionSuspected = false
    /// The track of the loaded stems.
    public private(set) var source: Source?
    /// The level the loaded stems were made with.
    public private(set) var stemsLevel: StudioLevel?
    /// The folder in `~/Music/Stelix` where these stems were saved, if they were saved at the current transpose, speed
    /// and click; `nil` until then. Other values are another save, in the same folder (`stemsFolder`).
    public var savedFolder: String? {
        savedKeys.contains(SaveKey(transpose, pitchOffset, speed, clickMeter, clickSound)) ? stemsFolder : nil
    }
    /// The one folder of these stems: every save of them goes there; `nil` until the first. Other
    /// stems, even of the same clip with another model, get another folder.
    public private(set) var stemsFolder: String?
    /// The values these stems were saved at.
    private var savedKeys: Set<SaveKey> = []
    private struct SaveKey: Hashable, Sendable {
        let semitones: Int
        let pitchTenths: Int
        let percent: Int
        /// The saved click follows it.
        let clickMeter: ClickMeter
        let clickSound: ClickSoundSettings
        init(_ transpose: Transpose, _ pitchOffset: PitchOffset, _ speed: Speed, _ clickMeter: ClickMeter,
             _ clickSound: ClickSoundSettings) {
            semitones = transpose.semitones
            pitchTenths = pitchOffset.tenths
            percent = speed.percent
            self.clickMeter = clickMeter
            self.clickSound = clickSound
        }
    }
    /// The peaks of the recording in progress, at most `waveCap`, the most recent at the end.
    public private(set) var wave: [Float] = []
    /// The transpose of the open clip. It stays while the clip is open (also across Change model and
    /// leaving the Studio) and goes back to 0 with the stems of a new clip, or when the stems are lost.
    public private(set) var transpose: Transpose = .off
    /// The tuning offset of the open clip: the same life as `transpose`.
    public private(set) var pitchOffset: PitchOffset = .zero
    /// The speed of the open clip: the same life as `transpose`.
    public private(set) var speed: Speed = .normal
    /// How the click of the open clip counts: the same life as `transpose`.
    public private(set) var clickMeter: ClickMeter = .auto
    /// The click's sound: the user's files are the app's, the notes have the same life as `transpose`.
    public private(set) var clickSound = ClickSoundSettings()
    /// The one the engine has: it keeps it from a clip to the next.
    private var engineSound = ClickSoundSettings()

    /// The job to redo with Retry; `nil` if what failed was not a job (the player).
    private var retryJob: Job?
    /// A cancellation sent and not yet closed by the engine: its in-flight events are discarded.
    private var pendingCancel: Kind?
    /// The source of the job in progress (or the last one), which becomes `source` with its stems.
    private var jobSource: Source?
    /// The level of the job in progress (or the last one); `nil` for a recording not yet finished.
    private var jobLevel: StudioLevel?
    /// The job in progress is a new clip (Record or Choose file, even the same file again), not
    /// Change model: its stems reset the transpose. Retry keeps it.
    private var jobIsNewClip = false
    /// Stop sent, waiting for `.recorded`.
    private var stopRequested = false
    /// The engine has gone and the next Studio engine has not had `startCommands` yet: commands would be lost.
    private var awaitingEngine = false
    /// Play pressed while `awaitingEngine`: the next Studio engine starts playing.
    private var playOnStart = false
    /// That Play has been sent with the stems: the "stopped" states the engine sends while it loads them are
    /// not shown (the button would flip back to Play for an instant), at most `maxStaleTicks` of them.
    private var startingPlay: Int?
    /// A cancellation abandoned without an answer (`abandonCancel`): the engine may still be on the job, and
    /// until it answers it would ignore `clearStudio` (`StudioExpiry.isBusy`).
    public private(set) var cancelUnanswered = false

    public init() {}

    /// A job is running, or one is being cancelled.
    public var isBusy: Bool {
        if pendingCancel != nil { return true }
        switch stage {
        case .recording, .separating: return true
        case .idle, .ready, .failed: return false
        }
    }

    /// There are stems to save, not yet saved, and nothing in progress.
    public var canSave: Bool {
        result != nil && savedFolder == nil && !isBusy
    }

    /// One can record or load: we are in Studio, its engine is ready and nothing is in progress.
    public func canStart(mode: Mode, phase: ModePhase) -> Bool {
        mode == .studio && phase == .active && !isBusy
    }

    // MARK: - Azioni

    public mutating func record() -> [Command] {
        startNewClip(.record, level: .base)
    }

    /// Stops the recording: what is there is separated, or thrown away if under a second.
    public mutating func stop() -> [Command] {
        guard case .recording(let seconds) = stage, pendingCancel == nil, !stopRequested else { return [] }
        if seconds < Self.minimumRecordingSeconds { return cancel() }
        stopRequested = true
        return [.stopRecording]
    }

    public mutating func load(path: String, level: StudioLevel) -> [Command] {
        startNewClip(.file(path: path), level: level)
    }

    /// Redoes the failed job; after a player error it goes back to the stems (or to the start). A
    /// separation restarts with its level: `level` is needed only if the recording is what failed.
    public mutating func retry(level: StudioLevel) -> [Command] {
        guard case .failed = stage else { return [] }
        if let retryJob {
            if case .file = retryJob { return start(retryJob, level: jobLevel ?? level) }
            return start(retryJob, level: level)
        }
        stage = fallback
        return []
    }

    public mutating func cancel() -> [Command] {
        switch stage {
        case .recording: pendingCancel = .recording
        case .separating: pendingCancel = .separation
        case .idle, .ready, .failed: return []
        }
        stage = fallback
        permissionSuspected = false
        return [.cancelJob]
    }

    /// An error found by the app before asking the engine anything (unreadable file).
    /// Retry goes back to the previous stems, or to the start.
    public mutating func fail(_ message: FailureMessage) {
        guard !isBusy else { return }
        retryJob = nil
        stage = .failed(EngineFailure(message))
    }

    /// Redoes the stems of the same track at another level. Nothing if there are no stems, if the
    /// level is that of the stems or if a job is running. The previous stems remain until the new ones.
    public mutating func changeModel(to level: StudioLevel) -> [Command] {
        guard result != nil, let source, level != stemsLevel, !isBusy else { return [] }
        jobSource = source
        let commands = start(.file(path: source.path), level: level)
        if !commands.isEmpty { jobIsNewClip = false }
        return commands
    }

    /// The engine did not answer the cancellation in time (`StudioViewModel` waits a few
    /// seconds): stop waiting for it, so Record and Choose file become available again.
    public mutating func abandonCancel() {
        if pendingCancel != nil { cancelUnanswered = true }
        pendingCancel = nil
    }

    /// Nothing without stems. Returns the command for the engine: none if the value did not change, or
    /// while the engine is not up (`startCommands` carries it).
    @discardableResult
    public mutating func setTranspose(_ value: Transpose) -> [Command] {
        guard result != nil, value != transpose else { return [] }
        transpose = value
        return awaitingEngine ? [] : [.setTranspose(semitones: value.semitones)]
    }

    /// Like `setTranspose`.
    @discardableResult
    public mutating func setPitchOffset(_ value: PitchOffset) -> [Command] {
        guard result != nil, value != pitchOffset else { return [] }
        pitchOffset = value
        return awaitingEngine ? [] : [.setPitchOffset(tenths: value.tenths)]
    }

    /// Like `setTranspose`.
    @discardableResult
    public mutating func setSpeed(_ value: Speed) -> [Command] {
        guard result != nil, value != speed else { return [] }
        speed = value
        return awaitingEngine ? [] : [.setSpeed(percent: value.percent)]
    }

    /// Like `setTranspose`.
    @discardableResult
    public mutating func setClickMeter(_ value: ClickMeter) -> [Command] {
        guard result != nil, value != clickMeter else { return [] }
        clickMeter = value
        return awaitingEngine ? [] : [.setClickMeter(value)]
    }

    /// Like `setTranspose`.
    @discardableResult
    public mutating func setClickNotes(_ notes: ClickNotes) -> [Command] {
        guard result != nil else { return [] }
        clickSound.notes = notes
        return clickSoundCommands()
    }

    /// The user's sounds, with or without stems.
    @discardableResult
    public mutating func setClickFiles(beat: String?, accent: String?,
                                       accentSemitones: Int = ClickSound.usualSemitones) -> [Command] {
        clickSound.beat = beat
        clickSound.accent = accent
        clickSound.accentSemitones = accentSemitones
        return clickSoundCommands()
    }

    /// The stems are gone (20 minutes of closed panel, or their files): as at the start, with the user's sounds.
    @discardableResult
    public mutating func forgetStems() -> [Command] {
        var fresh = StudioSession()
        fresh.clickSound = clickSound
        fresh.clickSound.notes = ClickNotes()
        fresh.engineSound = engineSound
        self = fresh
        return clickSoundCommands()
    }

    /// The click's sound, if the engine has another one.
    private mutating func clickSoundCommands() -> [Command] {
        guard !awaitingEngine, clickSound != engineSound else { return [] }
        engineSound = clickSound
        return [.setClickSound(clickSound)]
    }

    /// `transpose`, `pitchOffset`, `speed`, `clickMeter` and `clickSound`: the values the save started with, which the
    /// user may have changed meanwhile.
    public mutating func markSaved(_ folder: String, transpose: Transpose? = nil, pitchOffset: PitchOffset? = nil,
                                   speed: Speed? = nil, clickMeter: ClickMeter? = nil,
                                   clickSound: ClickSoundSettings? = nil) {
        guard result != nil else { return }
        stemsFolder = folder
        savedKeys.insert(SaveKey(transpose ?? self.transpose, pitchOffset ?? self.pitchOffset, speed ?? self.speed,
                                 clickMeter ?? self.clickMeter, clickSound ?? self.clickSound))
    }

    /// The space bar: only where the play button is, with the stems ready.
    public mutating func togglePlayback() -> [Command] {
        guard hasPlayButton else { return [] }
        return playing ? pause() : play()
    }

    /// The space bar as the panel sees it: `nil` where there is no play button (the key goes on). The repeats
    /// of a held key are swallowed with no command: no system beep, and no play and pause again.
    public mutating func spaceKey(isRepeat: Bool) -> [Command]? {
        guard hasPlayButton else { return nil }
        return isRepeat ? [] : togglePlayback()
    }

    private var hasPlayButton: Bool {
        if case .ready = stage { true } else { false }
    }

    /// "To the start", left of play: back to 0, playing on if it was playing.
    public mutating func rewind() -> [Command] {
        guard case .ready = stage else { return [] }
        return seek(to: 0)
    }

    /// The engine has gone (Original, Live, a crash). The stems stay with their position, level and
    /// saved folder; a job in progress, an error on screen and the play state do not. `keepingPlayRequest`: the
    /// new engine is the Studio's, so a Play pressed while waiting for it stays (false for another section's).
    public mutating func engineStopped(keepingPlayRequest: Bool = true) {
        pendingSeek = nil
        startingPlay = nil
        if !(keepingPlayRequest && playOnStart) { playOnStart = false }
        playing = playOnStart
        permissionSuspected = false
        wave = []
        retryJob = nil
        pendingCancel = nil
        jobSource = nil
        jobLevel = nil
        stopRequested = false
        stage = fallback
        awaitingEngine = true
        engineSound = ClickSoundSettings()
        cancelUnanswered = false
    }

    /// The Studio is chosen but its engine is not up yet (the previous one still shuts down, or this one starts):
    /// Play waits for it, like after `engineStopped`.
    public mutating func engineNotReady() {
        awaitingEngine = true
    }

    /// What a new Studio engine receives first: the mix, the stems the app still shows where they were, Play
    /// if it was pressed while the engine started, the telemetry if the panel is open (the engine starts with
    /// it off). Without stems, only the user's sound for the click.
    public mutating func startCommands(mix: StemMix, telemetry: Bool) -> [Command] {
        awaitingEngine = false
        engineSound = ClickSoundSettings()
        let sound = clickSoundCommands()
        defer { playOnStart = false }
        guard let result else { return sound }
        startingPlay = playOnStart ? 0 : nil
        // Every load starts the player at pitch 0 and 100%: the transpose, the offset and the speed follow the stems.
        return sound + [.setMix(mix), .loadStems(result, position: position)]
            + soundCommands
            + (playOnStart ? [.player(.play)] : [])
            + (telemetry ? [.setTelemetry(true)] : [])
            + scanKeysCommand(result)
    }

    /// While the engine starts nothing is sent: the button shows Pause at once and the engine plays when it is up.
    public mutating func play() -> [Command] {
        guard result != nil else { return [] }
        guard !awaitingEngine else {
            playOnStart = true
            playing = true
            return []
        }
        return [.player(.play)]
    }

    public mutating func pause() -> [Command] {
        guard result != nil else { return [] }
        startingPlay = nil
        guard !awaitingEngine else {
            playOnStart = false
            playing = false
            return []
        }
        return [.player(.pause)]
    }

    /// The position changes at once, so the cursor does not jump back while waiting for the engine.
    public mutating func seek(to seconds: Double) -> [Command] {
        guard let result else { return [] }
        let clamped = min(max(seconds, 0), result.duration)
        position = clamped
        pendingSeek = PendingSeek(target: clamped, staleTicks: 0)
        return [.player(.seek(seconds: clamped))]
    }

    // MARK: - Eventi

    public mutating func handle(_ event: Event, level: StudioLevel) -> [Command] {
        switch event {
        case .recording(let seconds, let peaks):
            guard pendingCancel == nil, case .recording = stage else { break }
            stage = .recording(seconds: seconds)
            wave.append(contentsOf: peaks)
            if wave.count > Self.waveCap { wave.removeFirst(wave.count - Self.waveCap) }
        case .recorded(let path):
            cancelUnanswered = false
            permissionSuspected = false
            stopRequested = false
            if pendingCancel == .recording {
                // The recording had already finished: the cancellation will find nothing to stop.
                pendingCancel = nil
                return []
            }
            guard case .recording = stage else { return [] }
            retryJob = .file(path: path)
            jobSource = .recording(path: path)
            jobLevel = level
            stage = .separating(progress: 0, step: .readingFile)
            return [.separateFile(path: path, level: level)]
        case .job(let progress, let step):
            if pendingCancel == nil, case .separating = stage { stage = .separating(progress: progress, step: step) }
        case .stemsReady(let newResult):
            // Also after a late cancellation: the engine has already loaded these stems.
            pendingCancel = nil
            cancelUnanswered = false
            var newResult = newResult
            // Change Model on the same clip: the key found so far stays until the engine sends it again.
            if newResult.keyScan == nil, let old = result, old.folder == newResult.folder {
                newResult.keyScan = old.keyScan
            }
            result = newResult
            source = jobSource
            stemsLevel = jobLevel ?? stemsLevel ?? level
            savedKeys = []
            stemsFolder = nil
            if jobIsNewClip {
                transpose = .off
                pitchOffset = .zero
                speed = .normal
                clickMeter = .auto
                clickSound.notes = ClickNotes()
            }
            position = 0
            pendingSeek = nil
            playing = false
            stage = .ready(newResult)
            // The player loaded them at pitch 0 and 100%: the values kept across Change Model go to it again.
            return clickSoundCommands() + soundCommands
        case .player(let newPosition, _, let isPlaying):
            if let stale = startingPlay, !isPlaying, stale < Self.maxStaleTicks {
                startingPlay = stale + 1
            } else {
                startingPlay = nil
                playing = isPlaying
            }
            // After a seek, a tick that started earlier (position far from the requested point) does not bring
            // the cursor back; at most three, in case the seek was lost.
            if let seek = pendingSeek, abs(newPosition - seek.target) > Self.seekTolerance,
               seek.staleTicks < Self.maxStaleTicks {
                pendingSeek?.staleTicks += 1
                break
            }
            pendingSeek = nil
            position = newPosition
        case .keyScan(let folder, let scan):
            guard var updated = result, updated.folder == folder else { break }
            updated.keyScan = scan
            result = updated
            if case .ready = stage { stage = .ready(updated) }
        case .permissionSuspected:
            if case .recording = stage { permissionSuspected = true }
        case .failure(let failure):
            handle(failure)
        case .ready, .live, .liveStats, .levels, .measuredDelay, .tempo, .clickTempo, .clickSyncing, .key, .tuning:
            break
        }
        return []
    }

    /// An event while another section is chosen. Only stems count: a separation that ended in the last
    /// instants of its engine, already in its player and in the temporary folder. Nothing is sent.
    /// Without a job to belong to (it went with its engine, or the stems were forgotten) they are not taken.
    public mutating func handleOutsideStudio(_ event: Event) {
        guard case .stemsReady = event, let jobLevel else { return }
        _ = handle(event, level: jobLevel)
    }

    private mutating func handle(_ failure: EngineFailure) {
        guard failure.code != "measure" else { return }
        // "Busy" answers a new command: the abandoned job still runs.
        if !Self.playerCodes.contains(failure.code), failure.code != Self.busyCode { cancelUnanswered = false }
        if pendingCancel != nil, !Self.playerCodes.contains(failure.code) {
            // The end of the cancelled job, however it went.
            pendingCancel = nil
            return
        }
        guard failure.code != "cancelled" else { return }
        permissionSuspected = false
        if isBusy, !(pendingCancel != nil && Self.playerCodes.contains(failure.code)) {
            // A file without audio or too long would fail again: Retry goes back to the stems.
            if Self.finalCodes.contains(failure.code) { retryJob = nil }
            stage = .failed(failure)
            return
        }
        // Player errors: "file" and "noStems" mean the stems are not loaded.
        if failure.code == "file" || failure.code == "noStems" {
            result = nil
            source = nil
            stemsLevel = nil
            savedKeys = []
            stemsFolder = nil
            transpose = .off
            pitchOffset = .zero
            speed = .normal
            clickMeter = .auto
            clickSound.notes = ClickNotes()
        }
        retryJob = nil
        stage = .failed(failure)
    }

    // MARK: - Supporto

    /// The transpose, the tuning offset, the speed and the click's meter for a player that has just loaded the stems
    /// (at pitch 0, 100% and Auto).
    private var soundCommands: [Command] {
        (transpose.isOff ? [] : [.setTranspose(semitones: transpose.semitones)])
            + (pitchOffset.isZero ? [] : [.setPitchOffset(tenths: pitchOffset.tenths)])
            + (speed.isNormal ? [] : [.setSpeed(percent: speed.percent)])
            + (clickMeter.isAuto ? [] : [.setClickMeter(clickMeter)])
    }

    /// The key windows a new engine still has to analyze, from the clip's source: none when the scan is
    /// complete, the clip is too short for a window, or the source is not known.
    private func scanKeysCommand(_ result: StemsResult) -> [Command] {
        guard let source else { return [] }
        let scan = result.keyScan ?? KeyScan(duration: result.duration)
        guard scan.windowCount > 0, !scan.isComplete else { return [] }
        return [.scanKeys(path: source.path, folder: result.folder, done: result.keyScan)]
    }

    /// Errors that depend on the file and do not change on retrying.
    private static let finalCodes: Set<String> = ["unsupported", "tooLong"]
    /// Errors that come only from the player: during a cancellation they are not the answer to it.
    private static let playerCodes: Set<String> = ["output", "noStems"]
    /// Recording and separation together: the engine refuses the new job.
    private static let busyCode = EngineFailure(.alreadySeparating).code

    private var fallback: Stage {
        result.map { .ready($0) } ?? .idle
    }

    /// `start` for Record and Choose file: only a job that really starts marks a new clip.
    private mutating func startNewClip(_ job: Job, level: StudioLevel) -> [Command] {
        let commands = start(job, level: level)
        if !commands.isEmpty { jobIsNewClip = true }
        return commands
    }

    private mutating func start(_ job: Job, level: StudioLevel) -> [Command] {
        guard !isBusy else { return [] }
        var commands: [Command] = playing ? [.player(.pause)] : []
        retryJob = job
        permissionSuspected = false
        switch job {
        case .record:
            jobSource = nil
            jobLevel = nil
            stage = .recording(seconds: 0)
            wave = []
            stopRequested = false
            commands.append(.startRecording)
        case .file(let path):
            // Retrying the separation of a recording leaves it a recording.
            if jobSource?.path != path { jobSource = .file(path: path) }
            jobLevel = level
            stage = .separating(progress: 0, step: .readingFile)
            commands.append(.separateFile(path: path, level: level))
        }
        return commands
    }
}
