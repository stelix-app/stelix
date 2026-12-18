// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

/// Studio player commands.
public enum PlayerCommand: Codable, Sendable, Equatable {
    case play, pause, seek(seconds: Double)
}

/// What Stelix asks StelixEngine, one JSON line per command on stdin.
public enum Command: Codable, Sendable, Equatable {
    case startLive(level: LiveLevel, mix: StemMix)
    case setLiveLevel(LiveLevel)
    case setMix(StemMix)
    case stopLive
    /// Records until `stopRecording` arrives, at most `AudioFileLoader.defaultMaxSeconds`.
    case startRecording
    /// Closes the recording and delivers it with `.recorded`.
    case stopRecording
    case separateFile(path: String, level: StudioLevel)
    case cancelJob
    case player(PlayerCommand)
    /// Stems the app still shows from an earlier Studio engine: into the player, paused at `position`.
    case loadStems(StemsResult, position: Double)
    /// The Studio forgets its stems (20 minutes of closed panel): the player empties, the temporary folder too.
    case clearStudio
    /// Telemetry on only while the panel is open.
    case setTelemetry(Bool)
    case debugMeasureDelay
    /// The transpose, from -12 to +12 (`Transpose.range`); 0 is off. Live and Studio never live in the same
    /// engine: like `setMix`, the one that is active takes it.
    case setTranspose(semitones: Int)
    /// The tuning offset, in tenths of a cent from -1000 to +1000 (`PitchOffset.range`), added to the transpose; 0 is the
    /// song's own tuning. Like `setTranspose`: the active one takes it, the other keeps the value.
    case setPitchOffset(tenths: Int)
    /// The user chose a tuning: the Live keeps reading the tuning with the panel closed too, so that each new song
    /// gets its offset. Off, it reads only for the panel.
    case holdTuning(Bool)
    /// The Studio's speed, from 50 to 150 percent (`Speed.range`); 100 is the track as it is. Only the
    /// Studio player takes it.
    case setSpeed(percent: Int)
    /// How the click counts: its meter (Apple's, or typed), its tempo (Auto, Apple's beats, or a Manual BPM) and its
    /// accent. For the mode the engine runs: the Studio player's click or the Live's.
    case setClickMeter(ClickMeter)
    /// The user's sounds for the click, by the path of their prepared copies; none: Stelix's own. Kept by the engine, for
    /// the mode it runs and every clip.
    case setClickSound(ClickSoundSettings)
    /// A new Studio engine goes on with the key windows of the stems in `folder` that `done` does not have,
    /// from their source at `path` (`KeyScan`).
    case scanKeys(path: String, folder: String, done: KeyScan?)
    case shutdown
}
