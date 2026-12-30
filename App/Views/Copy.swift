// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import StelixCore

/// All of Stelix's visible text lives here, and only here: stem,
/// level, preset and model names too, and the error sentences that StelixCore and the engine send
/// as codes (`FailureMessage`, `JobStep`).
///
/// Every sentence is `String(localized: "<key>", defaultValue: "<English>")`. English is the base
/// language; the Italian lives in `App/Resources/Localizable.xcstrings`. Interpolated values are
/// always `String`s (one per sentence), so the catalog sees them as `%@`.
/// `scripts/check-strings.py` checks that code and catalog agree.
enum Copy {
    static let appName = "Stelix"
    static var modeOriginal: String { String(localized: "mode.original", defaultValue: "Original") }
    static var modeLive: String { String(localized: "mode.live", defaultValue: "Live") }
    static var modeStudio: String { String(localized: "mode.studio", defaultValue: "Studio") }
    static var originalTitle: String { String(localized: "original.title", defaultValue: "Stelix is asleep.") }
    static var originalSubtitle: String { String(localized: "original.subtitle", defaultValue: "Your Mac sounds as usual.") }
    // The two hints answer each other: Live is the live take, Studio the quality (bigger models,
    // the whole song instead of a 7.8 s window read near its edge).
    static var originalLiveHint: String { String(localized: "original.liveHint", defaultValue: "real time, 4 stems as you listen") }
    static var originalLiveStoppedForSilence: String {
        String(localized: "original.liveStoppedForSilence", defaultValue: "Live turned off after 5 minutes of silence.")
    }
    static var originalStudioHint: String { String(localized: "original.studioHint", defaultValue: "higher quality, 6 stems from a song") }
    static var quit: String { String(localized: "quit", defaultValue: "Quit Stelix") }
    static let quitShortcut = "⌘Q"
    static var settings: String { String(localized: "settings", defaultValue: "Settings") }
    static var settingsLaunchAtLogin: String { String(localized: "settings.launchAtLogin", defaultValue: "Open Stelix at login") }
    static var settingsLoginFailed: String {
        String(localized: "settings.loginFailed", defaultValue: "Can't change this setting. Try System Settings › General › Login Items & Extensions.")
    }

    static var phasePreparing: String { String(localized: "phase.preparing", defaultValue: "Preparing…") }
    static var phaseActive: String { String(localized: "phase.active", defaultValue: "Ready") }
    static var phaseStopping: String { String(localized: "phase.stopping", defaultValue: "Stopping…") }

    static var liveModel: String { String(localized: "live.model", defaultValue: "Model") }
    static var liveDelay: String { String(localized: "live.delay", defaultValue: "Behind by") }
    static var liveWarming: String { String(localized: "live.warming", defaultValue: "Preparing the model…") }
    static var liveFilling: String { String(localized: "live.filling", defaultValue: "Filling the buffer…") }
    static var liveWaitingForAudio: String { String(localized: "live.waitingForAudio", defaultValue: "Waiting for your Mac's audio…") }
    static var liveRebuilding: String { String(localized: "live.rebuilding", defaultValue: "The output changed. Restarting…") }
    static var liveReady: String { String(localized: "live.ready", defaultValue: "Playing") }
    static var statLoad: String { String(localized: "stat.load", defaultValue: "load") }
    static var statModel: String { String(localized: "stat.model", defaultValue: "model") }
    static var statUnderruns: String { String(localized: "stat.underruns", defaultValue: "dropouts") }
    static var measured: String { String(localized: "stat.measured", defaultValue: "measured") }
    static var measuring: String { String(localized: "stat.measuring", defaultValue: "measuring…") }
    static let noValue = "—"
    static var stemOn: String { String(localized: "stem.on", defaultValue: "on") }
    static var stemOff: String { String(localized: "stem.off", defaultValue: "off") }
    // Tooltip of a stem's icon: it is the only place that says what holding it does.
    static var stemHelpOn: String { String(localized: "stem.help.on", defaultValue: "Click to mute · Hold to solo") }
    static var stemHelpOff: String { String(localized: "stem.help.off", defaultValue: "Click to unmute · Hold to solo") }
    /// VoiceOver action on a stem's icon.
    static var stemSolo: String { String(localized: "stem.solo", defaultValue: "Solo") }
    static var stemSoloHint: String { String(localized: "stem.soloHint", defaultValue: "Hold a stem to hear it alone") }
    /// Before macOS 27, under the transpose, until closed in this run of the app.
    static var analysisNotice: String {
        String(localized: "analysis.notice", defaultValue: "BPM, key and click require macOS 27 or later.")
    }
    static var liveBluetooth: String { String(localized: "live.bluetooth", defaultValue: "Bluetooth output: the delay may be higher.") }

    static var studioRecord: String { String(localized: "studio.record", defaultValue: "Record") }
    static var studioOrDrop: String { String(localized: "studio.orDrop", defaultValue: "or drop an audio file here") }
    static var studioChooseFile: String { String(localized: "studio.chooseFile", defaultValue: "Choose File…") }
    static var studioLevel: String { String(localized: "studio.level", defaultValue: "Level") }
    static var studioStop: String { String(localized: "studio.stop", defaultValue: "Stop") }
    static var studioShowInFinder: String { String(localized: "studio.showInFinder", defaultValue: "Show in Finder") }
    static var studioCancel: String { String(localized: "studio.cancel", defaultValue: "Cancel") }
    static var studioPlay: String { String(localized: "studio.play", defaultValue: "Play") }
    static var studioPause: String { String(localized: "studio.pause", defaultValue: "Pause") }
    static var studioToStart: String { String(localized: "studio.toStart", defaultValue: "Go to Beginning") }
    static var studioChangeModel: String { String(localized: "studio.changeModel", defaultValue: "Change Model") }
    static var tempoUnknown: String { String(localized: "tempo.unknown", defaultValue: "Tempo not detected") }

    /// 88.27 → "BPM: 88.3" (English), "BPM: 88,3" (Italian); `nil` → "BPM: —".
    /// "BPM" is the same in every language.
    static func bpm(_ value: Double?) -> String {
        "BPM: " + (value.map(oneDecimal) ?? noValue)
    }

    /// For VoiceOver: 88.27 → "88.3 beats per minute".
    static func bpmSpoken(_ value: Double?) -> String {
        guard let value else { return tempoUnknown }
        let number = oneDecimal(value)
        return String(localized: "tempo.accessibility", defaultValue: "\(number) beats per minute")
    }

    static var keyUnknown: String { String(localized: "key.unknown", defaultValue: "Key not detected") }

    /// "Key: Cm" (English), "Tonalità: Cm" (Italian), `nil` → "Key: —", like the BPM.
    /// The key's name is the same in every language.
    static func key(_ key: MusicalKey?) -> String {
        let name = key?.name ?? noValue
        return String(localized: "key.label", defaultValue: "Key: \(name)")
    }

    /// For VoiceOver: "Key: F minor", or "Key not detected".
    static func keySpoken(_ key: MusicalKey?) -> String {
        guard let key else { return keyUnknown }
        let tonic = key.tonicName
        switch key.mode {
        case .major: return String(localized: "key.spoken.major", defaultValue: "Key: \(tonic) major")
        case .minor: return String(localized: "key.spoken.minor", defaultValue: "Key: \(tonic) minor")
        }
    }

    static var transpose: String { String(localized: "transpose.label", defaultValue: "Transpose") }

    /// In place of "Transpose" after a value the field refuses.
    static var transposeRange: String {
        String(localized: "transpose.range", defaultValue: "From −12 to +12")
    }

    /// "+3 st", "−5 st" (with the minus sign, U+2212), "0 st": the same in every language.
    static func transposeValue(_ transpose: Transpose) -> String {
        let n = transpose.semitones
        return (n > 0 ? "+\(n)" : n < 0 ? "\u{2212}\(-n)" : "0") + " st"
    }

    /// For VoiceOver: "3 semitones up", "1 semitone down", "No transpose".
    static func transposeSpoken(_ transpose: Transpose) -> String {
        let n = transpose.semitones
        let count = String(abs(n))
        switch n {
        case 0: return String(localized: "transpose.spoken.off", defaultValue: "No transpose")
        case 1: return String(localized: "transpose.spoken.up.one", defaultValue: "1 semitone up")
        case -1: return String(localized: "transpose.spoken.down.one", defaultValue: "1 semitone down")
        case 2...: return String(localized: "transpose.spoken.up", defaultValue: "\(count) semitones up")
        default: return String(localized: "transpose.spoken.down", defaultValue: "\(count) semitones down")
        }
    }

    static var speed: String { String(localized: "speed.label", defaultValue: "Speed") }
    /// Under the Live's click row while the click is on, the second sentence bold, the third on its own line.
    static var liveClickNote: AttributedString {
        AttributedString(localized: "live.clickNote",
                         defaultValue: "Best for songs with a steady tempo. **More accurate in Studio.**\nOpen the Controls section to change meter and tempo.")
    }
    /// In its place while the click gets in sync, the first sentence bold, the second on its own line.
    static var liveClickSyncing: AttributedString {
        AttributedString(localized: "live.clickSyncing",
                         defaultValue: "**Syncing the click…**\nOpen the Controls section to change meter and tempo.")
    }

    /// Under the Studio's click row while the click is on.
    static var studioClickNote: AttributedString {
        AttributedString(localized: "studio.clickNote",
                         defaultValue: "Open the Controls section to change meter and tempo.")
    }

    // MARK: Tuning

    static var tuning: String { String(localized: "tuning.label", defaultValue: "Tuning") }

    /// In place of "Tuning" after a value the field refuses, in Hz: ±50 cents from 440, the same for every song.
    static func tuningRangeHertz(_ low: Double, _ high: Double) -> String {
        let low = hertzNumber(low), high = hertzNumber(high)
        return String(localized: "tuning.range.hertz", defaultValue: "From \(low) to \(high) Hz")
    }

    /// In place of "Tuning" after a value the field refuses, in cents.
    static var tuningRangeCents: String {
        String(localized: "tuning.range.cents", defaultValue: "From −50 to +50 ct")
    }

    static var tuningUnitHertz: String { String(localized: "tuning.unit.hertz", defaultValue: "Hz") }
    static var tuningUnitCents: String { String(localized: "tuning.unit.cents", defaultValue: "ct") }
    /// For VoiceOver, on the unit's two choices.
    static var tuningUnitSpokenHertz: String { String(localized: "tuning.unit.spoken.hertz", defaultValue: "Hertz") }
    static var tuningUnitSpokenCents: String { String(localized: "tuning.unit.spoken.cents", defaultValue: "Cents") }

    /// "432 Hz", "432,5 Hz": whole when it is within 0.05 of it, else one decimal in the language's way.
    static func tuningHertz(_ hertz: Double) -> String { "\(hertzNumber(hertz)) \(tuningUnitHertz)" }

    /// From 440: "+32 ct", "−15 ct" (with the minus sign, U+2212), "0 ct"; a tenth only when it is not whole: "+0,3 ct".
    static func tuningCents(_ heard: HeardTuning) -> String {
        (heard.tenths > 0 ? "+" : heard.tenths < 0 ? "\u{2212}" : "") + centsNumber(heard) + " " + tuningUnitCents
    }

    /// In place of the value while the song's tuning is not known.
    static var tuningUnknown: String { "\u{2014}" }

    /// The size of the distance from 440, without sign or unit.
    private static func centsNumber(_ heard: HeardTuning) -> String {
        let size = abs(heard.cents)
        return abs(size - size.rounded()) < 0.05 ? String(Int(size.rounded()))
            : size.formatted(.number.precision(.fractionLength(1)))
    }

    /// For VoiceOver: "Tuning 432 hertz".
    static func tuningSpokenHertz(_ hertz: Double) -> String {
        let value = hertzNumber(hertz)
        return String(localized: "tuning.spoken.hertz", defaultValue: "Tuning \(value) hertz")
    }

    /// For VoiceOver: "32 cents above A440", "15 cents below A440", "A440".
    static func tuningSpokenCents(_ heard: HeardTuning) -> String {
        let count = centsNumber(heard)
        if heard.tenths == 0 { return String(localized: "tuning.spoken.cents.at440", defaultValue: "A440") }
        return heard.tenths > 0
            ? String(localized: "tuning.spoken.cents.above", defaultValue: "\(count) cents above A440")
            : String(localized: "tuning.spoken.cents.below", defaultValue: "\(count) cents below A440")
    }

    /// For VoiceOver, after "Tuning" and in place of the value while the song's could not be read: the control is off.
    static var tuningUnknownSpoken: String {
        String(localized: "tuning.unknown.spoken", defaultValue: "Tuning not detected")
    }

    /// The button that drops the chosen tuning and plays each song as it is, for VoiceOver and its tooltip.
    static var tuningReset: String {
        String(localized: "tuning.reset", defaultValue: "Back to the song's tuning")
    }

    private static func hertzNumber(_ hertz: Double) -> String {
        abs(hertz - hertz.rounded()) < 0.05 ? String(Int(hertz.rounded()))
            : hertz.formatted(.number.precision(.fractionLength(1)))
    }

    /// The box under the stems with transpose, speed and the click's settings.
    static var controls: String { String(localized: "controls.title", defaultValue: "Controls") }
    /// For VoiceOver, on the box's header.
    static var controlsExpanded: String { String(localized: "controls.expanded", defaultValue: "Open") }
    static var controlsCollapsed: String { String(localized: "controls.collapsed", defaultValue: "Closed") }

    /// The click's meter: a menu, or two fields, "7 / 8" ("Metro" in Italian).
    static var meter: String { String(localized: "meter.label", defaultValue: "Meter") }
    /// In place of "Meter" after a number the fields refuse.
    static var meterExample: String { String(localized: "meter.example", defaultValue: "For example 7/8") }
    /// The menu's first item: back to the meter Apple found, "Auto (4/4)", like the tempo's Auto; "Auto" alone in the
    /// Live, where it can change from one moment to the next.
    static func meterFromSong(_ meter: Meter?) -> String {
        guard let meter else { return clickTempoAuto }
        let text = meter.text
        return String(localized: "meter.fromSong", defaultValue: "Auto (\(text))")
    }
    /// The menu's last item: the two fields, for a meter the menu does not have.
    static var meterOther: String { String(localized: "meter.other", defaultValue: "Other meter…") }
    /// The switch that turns the accent on the first click of the bar on and off.
    static var meterAccent: String { String(localized: "meter.accent", defaultValue: "Accent") }
    /// The two tabs by "Click": meter, tempo and accent, or the sound of the beat and of the accent (`meterAccent`).
    static var clickRhythm: String { String(localized: "clickSound.rhythm", defaultValue: "Rhythm") }
    static var clickSound: String { String(localized: "clickSound.title", defaultValue: "Sound") }
    static var clickBeat: String { String(localized: "clickSound.beat", defaultValue: "Beat") }
    /// Stelix's own sound.
    static var clickDefault: String { String(localized: "clickSound.default", defaultValue: "Default") }
    /// For VoiceOver, on the semitones of the accent made from the beat's file (`clickBeat`).
    static var clickAccentShift: String { String(localized: "clickSound.accentShift", defaultValue: "Accent pitch") }
    /// "C5", with the sharp sign: the same in every language, like the key.
    static func clickNote(_ note: ClickPitch) -> String { note.name.replacing("#", with: "\u{266F}") }
    /// For VoiceOver, on the notes' fields.
    static var clickBeatNote: String { String(localized: "clickSound.beatNote", defaultValue: "Beat note") }
    static var clickAccentNote: String { String(localized: "clickSound.accentNote", defaultValue: "Accent note") }
    /// Under the rows after a note a field refuses.
    static var clickNoteRange: String {
        let low = clickNote(ClickPitch(midi: ClickPitch.range.lowerBound))
        let high = clickNote(ClickPitch(midi: ClickPitch.range.upperBound))
        let example = clickNote(ClickPitch(midi: 73))
        return String(localized: "clickSound.noteRange", defaultValue: "From \(low) to \(high), for example \(example)")
    }
    static var clickLoad: String { String(localized: "clickSound.load", defaultValue: "Load…") }
    static var clickChange: String { String(localized: "clickSound.change", defaultValue: "Change…") }
    /// For VoiceOver, on the × of a row: "Remove the file: Beat".
    static func clickRemove(_ row: String) -> String {
        String(localized: "clickSound.remove", defaultValue: "Remove the file: \(row)")
    }
    static var clickCut: String {
        let seconds = ClickSample.maxSeconds.formatted(.number.precision(.fractionLength(1)))
        return String(localized: "clickSound.cut", defaultValue: "The first \(seconds) seconds of the sound are used.")
    }
    static func clickProblem(_ problem: ClickSample.Problem) -> String {
        switch problem {
        case .tooLong:
            let seconds = String(Int(ClickSample.maxFileSeconds))
            return String(localized: "clickSound.tooLong", defaultValue: "Too long: choose a file of up to \(seconds) seconds.")
        case .silent: return String(localized: "clickSound.silent", defaultValue: "There's no sound in this file.")
        case .tooShort: return String(localized: "clickSound.tooShort", defaultValue: "The sound in this file is too short.")
        case .unreadable: return errorFileNoAccess
        case .notSaved: return String(localized: "clickSound.notSaved", defaultValue: "Can't save this sound.")
        }
    }
    /// For VoiceOver, on the two fields.
    static var meterBeats: String { String(localized: "meter.beats", defaultValue: "Beats per bar") }
    static var meterUnit: String { String(localized: "meter.unit", defaultValue: "Beat unit") }
    /// The click's tempo: − and + around the BPM, and "Auto" lit while it follows Apple's beats.
    static var clickTempo: String { String(localized: "clickTempo.label", defaultValue: "Tempo") }
    /// "Tempo" and a dotted quarter in 6/8: the note the BPM count. The glyphs of the Musical
    /// Symbols block, which the system font draws alike (U+2669 and U+266A come from another font, the dot far from
    /// the note).
    static func clickTempo(_ meter: Meter) -> String {
        let glyphs: [Int: String] = [0: "\u{1D15C}", 1: "\u{1D15D}", 2: "\u{1D15E}", 4: "\u{1D15F}", 8: "\u{1D160}",
                                     16: "\u{1D161}", 32: "\u{1D162}"]
        guard let glyph = glyphs[meter.beatNote.value] else { return clickTempo }
        return "\(clickTempo) \(glyph)\(meter.beatNote.dotted ? "." : "")"
    }
    /// For VoiceOver: "Tempo, dotted quarter note".
    static func clickTempoSpoken(_ meter: Meter) -> String {
        let note: String
        switch meter.beatNote.value {
        case 0: note = String(localized: "note.breve", defaultValue: "breve")
        case 1: note = String(localized: "note.whole", defaultValue: "whole note")
        case 2: note = String(localized: "note.half", defaultValue: "half note")
        case 4: note = String(localized: "note.quarter", defaultValue: "quarter note")
        case 8: note = String(localized: "note.eighth", defaultValue: "eighth note")
        case 16: note = String(localized: "note.sixteenth", defaultValue: "sixteenth note")
        default: note = String(localized: "note.thirtySecond", defaultValue: "thirty-second note")
        }
        let tempo = clickTempo
        guard meter.beatNote.dotted else { return String(localized: "clickTempo.spoken", defaultValue: "\(tempo), \(note)") }
        return String(localized: "clickTempo.spokenDotted", defaultValue: "\(tempo), dotted \(note)")
    }
    static var clickTempoAuto: String { String(localized: "clickTempo.auto", defaultValue: "Auto") }
    /// After the click's BPM; the same in every language.
    static let bpmUnit = "BPM"
    /// For VoiceOver, on the − and + of every control.
    static var lower: String { String(localized: "controls.lower", defaultValue: "Lower") }
    static var raise: String { String(localized: "controls.raise", defaultValue: "Raise") }
    /// In place of "Click tempo" after a value the field refuses.
    static func clickTempoRange(_ range: ClosedRange<Double>) -> String {
        let low = String(Int(range.lowerBound))
        let high = String(Int(range.upperBound))
        return String(localized: "clickTempo.range", defaultValue: "From \(low) to \(high) BPM")
    }
    /// 92 or 92.5, in the user's region.
    static func clickBPM(_ bpm: Double) -> String {
        bpm.formatted(.number.precision(.fractionLength(0...1)))
    }

    /// In place of "Speed" after a value the field refuses.
    static var speedRange: String {
        let low = speedValue(Speed(percent: Speed.range.lowerBound))
        let high = speedValue(Speed(percent: Speed.range.upperBound))
        return String(localized: "speed.range", defaultValue: "From \(low) to \(high)")
    }

    /// "75%": the same in every language.
    static func speedValue(_ speed: Speed) -> String {
        "\(speed.percent)%"
    }

    /// For VoiceOver: "Normal speed", "75 percent speed".
    static func speedSpoken(_ speed: Speed) -> String {
        guard !speed.isNormal else { return String(localized: "speed.spoken.normal", defaultValue: "Normal speed") }
        let percent = String(speed.percent)
        return String(localized: "speed.spoken", defaultValue: "\(percent) percent speed")
    }

    private static func oneDecimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
    static var studioSave: String { String(localized: "studio.save", defaultValue: "Save") }
    static var studioNewRecording: String { String(localized: "studio.newRecording", defaultValue: "New Recording") }
    static var studioRecordingName: String { String(localized: "studio.recordingName", defaultValue: "Recording") }
    static var studioMore: String { String(localized: "studio.more", defaultValue: "More Actions") }
    static var studioBaseHint: String {
        String(localized: "studio.baseHint", defaultValue: "Base is a quick preview. For quality, use Intermediate or Pro.")
    }

    static var retry: String { String(localized: "retry", defaultValue: "Try Again") }
    static var close: String { String(localized: "close", defaultValue: "Close") }
    static var errorEngineStopped: String {
        String(localized: "error.engineStopped", defaultValue: "The engine stopped. Your audio is back to normal.")
    }
    static var errorEngineStart: String { String(localized: "error.engineStart", defaultValue: "The engine didn't start.") }
    static var errorTimeout: String { String(localized: "error.timeout", defaultValue: "The engine didn't respond in time.") }
    static var errorFileNoAccess: String { String(localized: "error.fileNoAccess", defaultValue: "Can't read this file.") }
    static var errorSave: String { String(localized: "error.save", defaultValue: "Can't save the stems to Music.") }
    static var errorSaveNoSpace: String {
        String(localized: "error.saveNoSpace", defaultValue: "There isn't enough space on the disk to save the stems.")
    }
    static var permissionTitle: String { String(localized: "permission.title", defaultValue: "Stelix can't hear your Mac's audio.") }
    static var permissionBody: String {
        String(localized: "permission.body",
               defaultValue: "If something is playing, allow Stelix in System Settings, Privacy & Security, System Audio Recording.")
    }
    static var permissionOpen: String { String(localized: "permission.open", defaultValue: "Open Settings") }

    // MARK: - Formats (digits follow the user's locale)

    /// 0.98 → "0.98 s" (English), "0,98 s" (Italian)
    static func delay(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(2)))) s"
    }

    /// 0.21 → "21%" (the fraction goes from 0 to 1)
    static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }

    /// 96.4 → "96 ms" (the argument is already in milliseconds, like `LiveStats.modelMs`)
    static func milliseconds(_ ms: Double) -> String {
        "\(Int(ms.rounded())) ms"
    }

    /// A whole count: 1200 → "1,200" (English), "1200" (Italian)
    static func count(_ value: Int) -> String {
        value.formatted(.number)
    }

    /// "2026-11-08 15.30 Song" → "Saved in Music › Stelix › 2026-11-08 15.30 Song"
    static func savedIn(_ folder: String) -> String {
        String(localized: "studio.savedIn", defaultValue: "Saved in Music › Stelix › \(folder)")
    }

    /// 4.2 → "0:04", 75 → "1:15"
    static func clock(_ seconds: Double) -> String {
        let total = max(Int(seconds), 0)
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }

    /// "0:04 / 0:10"
    static func clockPair(_ position: Double, _ duration: Double) -> String {
        "\(clock(position)) / \(clock(duration))"
    }

    /// "0.1 (1)" → "Version 0.1 (1)"
    static func version(_ value: String) -> String {
        String(localized: "settings.version", defaultValue: "Version \(value)")
    }

    static func name(_ mode: Mode) -> String {
        switch mode {
        case .original: modeOriginal
        case .live: modeLive
        case .studio: modeStudio
        }
    }

    static func phase(_ phase: ModePhase) -> String {
        switch phase {
        case .preparing: phasePreparing
        case .active: phaseActive
        case .stopping: phaseStopping
        case .failed(let failure): Self.failure(failure)
        }
    }

    // MARK: - Names

    static func name(_ stem: Stem) -> String {
        switch stem {
        case .vocals: String(localized: "stem.vocals", defaultValue: "Vocals")
        case .drums: String(localized: "stem.drums", defaultValue: "Drums")
        case .bass: String(localized: "stem.bass", defaultValue: "Bass")
        case .other: String(localized: "stem.other", defaultValue: "Other")
        case .piano: String(localized: "stem.piano", defaultValue: "Piano")
        case .guitar: String(localized: "stem.guitar", defaultValue: "Guitar")
        case .click: String(localized: "stem.click", defaultValue: "Click")
        }
    }

    static func name(_ level: LiveLevel) -> String {
        switch level {
        case .base: levelBase
        case .intermediate: levelIntermediate
        case .pro: levelPro
        }
    }

    static func name(_ level: StudioLevel) -> String {
        switch level {
        case .base: levelBase
        case .intermediate: levelIntermediate
        case .pro: levelPro
        }
    }

    private static var levelBase: String { String(localized: "level.base", defaultValue: "Base") }
    private static var levelIntermediate: String { String(localized: "level.intermediate", defaultValue: "Intermediate") }
    private static var levelPro: String { String(localized: "level.pro", defaultValue: "Pro") }

    static func name(_ preset: Preset) -> String {
        switch preset {
        case .soloVoice: String(localized: "preset.soloVoice", defaultValue: "Vocals Only")
        case .noVoice: String(localized: "preset.noVoice", defaultValue: "No Vocals")
        case .all: String(localized: "preset.all", defaultValue: "All")
        }
    }

    /// Model names are proper names: the same in every language.
    static func name(_ model: ModelID) -> String {
        switch model {
        case .htdemucs: "htdemucs"
        case .htdemucsFT: "htdemucs_ft"
        case .htdemucs6s: "htdemucs_6s"
        case .roformerSW: "BS-Roformer SW"
        case .roformerVocals: "BS-Roformer ep_317"
        }
    }

    /// The saved stem's file name in Music, in the user's language: "vocals.wav", "voce.wav".
    /// In a saved click's name when the accent is off: one word, like the other tags.
    static var savedNoAccentTag: String { String(localized: "file.tag.noAccent", defaultValue: "noaccent") }

    static func savedFileName(_ stem: Stem) -> String {
        switch stem {
        case .vocals: String(localized: "file.vocals", defaultValue: "vocals.wav")
        case .drums: String(localized: "file.drums", defaultValue: "drums.wav")
        case .bass: String(localized: "file.bass", defaultValue: "bass.wav")
        case .other: String(localized: "file.other", defaultValue: "other.wav")
        case .piano: String(localized: "file.piano", defaultValue: "piano.wav")
        case .guitar: String(localized: "file.guitar", defaultValue: "guitar.wav")
        case .click: String(localized: "file.click", defaultValue: "click.wav")
        }
    }

    static var savedRecordingFileName: String { String(localized: "file.recording", defaultValue: "recording.wav") }

    // MARK: - Models

    /// 639_331_213 → "639 MB" (digits follow the user's region)
    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file))
    }

    /// The banner of a Live level whose model is missing: what it's for and how much, no names.
    static func modelBanner(live level: LiveLevel, size: String) -> String {
        switch level {
        case .base, .intermediate:
            String(localized: "model.banner.live", defaultValue: "Live needs its model to start: \(size).")
        case .pro:
            String(localized: "model.banner.livePro", defaultValue: "Pro uses a larger model: \(size).")
        }
    }

    /// The banner of a Studio level, by what's missing (Pro may already have SW from Intermediate).
    static func modelBanner(studio level: StudioLevel, missing: [ModelID], size: String) -> String {
        switch level {
        case .base:
            return String(localized: "model.banner.studio", defaultValue: "Studio needs its model to separate: \(size).")
        case .intermediate:
            return String(localized: "model.banner.studioIntermediate", defaultValue: "Intermediate uses a larger model: \(size).")
        case .pro:
            if missing == [.roformerVocals] {
                return String(localized: "model.banner.studioProVocals", defaultValue: "Pro uses an extra model for vocals: \(size).")
            }
            if missing == [.roformerSW] {
                return String(localized: "model.banner.studioProSW", defaultValue: "Pro also uses the Intermediate model: \(size).")
            }
            return String(localized: "model.banner.studioPro", defaultValue: "Pro uses two larger models: \(size).")
        }
    }

    /// "Live Pro · 672 MB": what a model is for and its size, in a settings row.
    static func modelRow(_ model: ModelID, size: Int64) -> String { "\(modelUse(model)) · \(bytes(size))" }

    /// In Original while some model is missing, until closed.
    static func modelAllOffer(_ size: String) -> String {
        String(localized: "model.allOffer", defaultValue: "Download all models (\(size)), or each one when you first need it.")
    }
    static var modelDownloadAll: String { String(localized: "model.downloadAll", defaultValue: "Download All Models…") }
    static var modelNotNow: String { String(localized: "model.notNow", defaultValue: "Not Now") }

    static var modelDownloadEllipsis: String { String(localized: "model.downloadEllipsis", defaultValue: "Download…") }
    static var modelDownload: String { String(localized: "model.download", defaultValue: "Download") }
    static var modelCancel: String { String(localized: "model.cancel", defaultValue: "Cancel") }
    static var modelRemove: String { String(localized: "model.remove", defaultValue: "Remove") }
    static var modelAdd: String { String(localized: "model.add", defaultValue: "Add Model…") }
    static var modelsTitle: String { String(localized: "model.title", defaultValue: "Models") }
    static var modelRemoveHint: String {
        String(localized: "model.removeHint", defaultValue: "To remove a model, switch to Original.")
    }
    static var modelChecking: String { String(localized: "model.checking", defaultValue: "Checking the file…") }
    static func modelAdded(_ model: String) -> String {
        String(localized: "model.added", defaultValue: "Added \(model).")
    }
    /// "Add Model…" took one file of a model that still lacks others: `missing` names them.
    static func modelAddedPart(_ model: String, missing: String) -> String {
        String(localized: "model.addedPart", defaultValue: "Added a file of \(model). Still missing: \(missing).")
    }
    static func modelRemoveConfirm(_ model: String, size: String) -> String {
        String(localized: "model.removeConfirm",
               defaultValue: "Remove \(model)? To use it later, you'll need to download it again (\(size)).")
    }
    /// "120 MB / 639 MB" → "Downloading… 120 MB / 639 MB"
    static func modelProgress(_ amounts: String) -> String {
        String(localized: "model.progress", defaultValue: "Downloading… \(amounts)")
    }

    /// Below the notice's rows: the terms, and where the files come from.
    static var modelTerms: String {
        String(localized: "model.terms",
               defaultValue: "For personal, non-commercial use. Stelix doesn't host models: you download them from their source. Each file is checked when it arrives and deleted if it doesn't match.")
    }
    /// Only when SW is among the models, after its license line: the choice is the user's.
    static var modelMirrorWarning: String {
        String(localized: "model.mirrorWarning", defaultValue: "Downloading it from there is your choice.")
    }

    /// What a model is for, in the settings list.
    static func modelUse(_ model: ModelID) -> String {
        switch model {
        case .htdemucs: String(localized: "model.use.htdemucs", defaultValue: "Live Base and Intermediate")
        case .htdemucsFT: String(localized: "model.use.htdemucsFT", defaultValue: "Live Pro")
        case .htdemucs6s: String(localized: "model.use.htdemucs6s", defaultValue: "Studio Base")
        case .roformerSW: String(localized: "model.use.roformerSW", defaultValue: "Studio Intermediate and Pro")
        case .roformerVocals: String(localized: "model.use.roformerVocals", defaultValue: "Studio Pro, vocals")
        }
    }

    static func modelAuthor(_ model: ModelID) -> String {
        switch model {
        case .htdemucs, .htdemucsFT, .htdemucs6s:
            String(localized: "model.author.demucs", defaultValue: "Alexandre Défossez (Meta), MLX conversion by ssmall256")
        case .roformerSW: String(localized: "model.author.unknown", defaultValue: "Author not stated")
        case .roformerVocals: "viperx (UVR)"
        }
    }

    /// The license status in a few words, as facts: what the author did or didn't say. Demucs: the
    /// author's README, not the mirror's "MIT". Worded to sound less
    /// alarming without dropping any fact.
    static func license(_ license: ModelLicense) -> String {
        switch license {
        case .demucsUnclear: String(localized: "model.license.demucs", defaultValue: "The author hasn't set a license for the weights.")
        case .undeclared: String(localized: "model.license.undeclared", defaultValue: "The author hasn't set a license.")
        case .undeclaredUnverified:
            String(localized: "model.license.unverified", defaultValue: "Shared by python-audio-separator, without the original author or a license.")
        }
    }

    static func modelFailure(_ failure: ModelLibrary.Failure) -> String {
        switch failure {
        case .unavailable:
            String(localized: "model.error.unavailable", defaultValue: "This model is no longer available from this source.")
        case .network:
            String(localized: "model.error.network", defaultValue: "The download stopped. Check the connection and try again.")
        case .checksum:
            String(localized: "model.error.checksum", defaultValue: "The downloaded file doesn't match. It was deleted.")
        case .write: String(localized: "model.error.write", defaultValue: "Can't write the model to disk.")
        case .notInCatalog: String(localized: "model.error.notInCatalog", defaultValue: "This file isn't one of Stelix's models.")
        case .notEnoughSpace(let needed):
            String(localized: "model.error.space", defaultValue: "Not enough space on the disk: \(bytes(needed)) needed.")
        }
    }

    // MARK: - About

    static var about: String { String(localized: "about.title", defaultValue: "About Stelix") }
    static var aboutBack: String { String(localized: "about.back", defaultValue: "Back") }
    static var aboutFreeSoftware: String {
        String(localized: "about.freeSoftware", defaultValue: "Stelix is free and open source software under the GNU GPL v3: you can use, share and modify it. As the license says, it comes as is, without warranty.")
    }
    static var aboutLicense: String { String(localized: "about.license", defaultValue: "License") }
    static var aboutSource: String { String(localized: "about.source", defaultValue: "Source Code") }
    static var aboutPrivacy: String { String(localized: "about.privacy", defaultValue: "Privacy Policy") }
    static var aboutNotices: String { String(localized: "about.notices", defaultValue: "Third-Party Notices") }
    /// The LGPL asks for the libraries' copyright notices next to the app's own, and for where their license is.
    static var aboutLGPL: String {
        String(localized: "about.lgpl", defaultValue: "Includes LAME (Copyright The LAME Project) and the SoX Resampler library (Copyright 2007-2018 Rob Sykes), under the GNU LGPL. Their licenses are in Third-Party Notices.")
    }
    static var aboutCredits: String { String(localized: "about.credits", defaultValue: "Models") }
    static var aboutCreditsNote: String {
        String(localized: "about.creditsNote", defaultValue: "Stelix doesn't host models: each one is downloaded from its source.")
    }
    /// The holder is a name: the same in every language. "Copyright", not the sign: the lint reads
    /// U+00A9 as an emoji (Extended_Pictographic), and the word is what the GPL itself uses.
    static func copyright(_ holder: String) -> String { "Copyright 2026 \(holder)" }

    // MARK: - Steps and errors

    static func step(_ step: JobStep) -> String {
        switch step {
        case .readingFile: String(localized: "step.readingFile", defaultValue: "Reading the file…")
        case .preparingModel: String(localized: "step.preparingModel", defaultValue: "Preparing the model…")
        case .separating: String(localized: "step.separating", defaultValue: "Separating…")
        case .loadingVocalsModel: String(localized: "step.loadingVocalsModel", defaultValue: "Loading the vocals model…")
        case .separatingVocals: String(localized: "step.separatingVocals", defaultValue: "Separating the vocals…")
        case .loadingInstrumentsModel:
            String(localized: "step.loadingInstrumentsModel", defaultValue: "Loading the instruments model…")
        case .separatingInstruments: String(localized: "step.separatingInstruments", defaultValue: "Separating the instruments…")
        case .rebuildingOther: String(localized: "step.rebuildingOther", defaultValue: "Rebuilding Other…")
        case .writingStems: String(localized: "step.writingStems", defaultValue: "Writing the stems…")
        }
    }

    /// The sentence for an error. `detail` is a `rawValue` (stem, level, model) or the minutes of `tooLong`.
    static func failure(_ failure: EngineFailure) -> String {
        let detail = failure.detail
        let stem = detail.flatMap(Stem.init(rawValue:)).map(name)
        switch failure.message {
        case .noStems: return String(localized: "failure.noStems", defaultValue: "There are no stems to play.")
        case .stemUnreadable:
            if let stem { return String(localized: "failure.stemUnreadable.one", defaultValue: "Can't open the \(stem) stem.") }
            return String(localized: "failure.stemUnreadable", defaultValue: "Can't open the stems.")
        case .stemsUnwritable: return String(localized: "failure.stemsUnwritable", defaultValue: "Can't write the stems.")
        case .recordingUnwritable:
            return String(localized: "failure.recordingUnwritable", defaultValue: "Can't write the recording.")
        case .outputUnplayable:
            return String(localized: "failure.outputUnplayable", defaultValue: "Can't play through the audio output.")
        case .separationFailed: return String(localized: "failure.separationFailed", defaultValue: "The separation failed.")
        case .separationIncomplete:
            return String(localized: "failure.separationIncomplete", defaultValue: "The separation didn't finish.")
        case .modelLoad:
            if let level = detail.flatMap(LiveLevel.init(rawValue:)).map(name) {
                return String(localized: "failure.modelLoad.one", defaultValue: "Can't load the \(level) model.")
            }
            return String(localized: "failure.modelLoad", defaultValue: "Can't load the model.")
        case .modelNotReady: return String(localized: "failure.modelNotReady", defaultValue: "The model isn't ready.")
        case .modelTooSlow:
            // The level is in `detail` when this Mac is too slow for it (`LiveSchedule`).
            switch detail.flatMap(LiveLevel.init(rawValue:)) {
            case .base:
                return String(localized: "failure.modelTooSlow.base", defaultValue: "This Mac is too slow for Live.")
            case let level?:
                let levelName = name(level)
                return String(localized: "failure.modelTooSlow.one",
                              defaultValue: "This Mac is too slow for the \(levelName) level. Try a lower one.")
            case nil:
                return String(localized: "failure.modelTooSlow", defaultValue: "The model can't keep up.")
            }
        case .modelUnexpected:
            if let model = detail.flatMap(ModelID.init(rawValue:)).map(name) {
                return String(localized: "failure.modelUnexpected.one", defaultValue: "The \(model) model isn't the expected one.")
            }
            return String(localized: "failure.modelUnexpected", defaultValue: "The model isn't the expected one.")
        case .modelMissingStem:
            if let stem {
                return String(localized: "failure.modelMissingStem.one", defaultValue: "The model didn't return the \(stem) stem.")
            }
            return String(localized: "failure.modelMissingStem", defaultValue: "The model didn't return all the stems.")
        case .alreadyRecording: return String(localized: "failure.alreadyRecording", defaultValue: "Already recording.")
        case .alreadySeparating:
            return String(localized: "failure.alreadySeparating", defaultValue: "Already separating a file.")
        case .recordingCancelled: return String(localized: "failure.recordingCancelled", defaultValue: "Recording canceled.")
        case .separationCancelled: return String(localized: "failure.separationCancelled", defaultValue: "Separation canceled.")
        case .noAudio: return String(localized: "failure.noAudio", defaultValue: "No audio is coming from your Mac.")
        case .recordingInterrupted:
            return String(localized: "failure.recordingInterrupted", defaultValue: "The recording was interrupted.")
        case .silentRecording:
            return String(localized: "failure.silentRecording", defaultValue: "No audio came in: your Mac was silent.")
        case .measureNotLive:
            return String(localized: "failure.measureNotLive", defaultValue: "To measure the delay, Live has to be playing.")
        case .measureOutputChanged:
            return String(localized: "failure.measureOutputChanged", defaultValue: "The measurement stopped: the output changed.")
        case .measureNoSignal: return String(localized: "failure.measureNoSignal", defaultValue: "No signal to measure.")
        case .missingWeights:
            if let model = detail.flatMap(ModelID.init(rawValue:)).map(name) {
                return String(localized: "failure.missingWeights.one", defaultValue: "The \(model) model is missing.")
            }
            return String(localized: "failure.missingWeights", defaultValue: "A model is missing.")
        case .outputSetup: return String(localized: "failure.outputSetup", defaultValue: "Can't set up the audio output.")
        case .badCommand: return String(localized: "failure.badCommand", defaultValue: "Unknown command.")
        case .noOutput: return String(localized: "failure.noOutput", defaultValue: "Can't find your Mac's audio output.")
        case .tap: return String(localized: "failure.tap", defaultValue: "Can't listen to your Mac's audio.")
        case .audioStart: return String(localized: "failure.audioStart", defaultValue: "Can't start the audio.")
        case .sidecarMissing:
            return String(localized: "failure.sidecarMissing", defaultValue: "Can't find the engine for Intermediate and Pro.")
        case .musicFolder: return String(localized: "failure.musicFolder", defaultValue: "Can't create the folder in Music.")
        case .tempFolder: return String(localized: "failure.tempFolder", defaultValue: "Can't create the temporary folder.")
        case .unsupported: return String(localized: "failure.unsupported", defaultValue: "This file has no audio.")
        case .tooLong:
            if let minutes = detail {
                return String(localized: "failure.tooLong.one", defaultValue: "The file is too long: \(minutes) minutes at most.")
            }
            return String(localized: "failure.tooLong", defaultValue: "The file is too long.")
        case .engineLaunch, .engineExited: return errorEngineStart
        case .engineTimeout: return errorTimeout
        case .engineStopped: return errorEngineStopped
        case .unknown: return String(localized: "failure.unknown", defaultValue: "Something went wrong.")
        case .fileNoAccess: return errorFileNoAccess
        case .saveFailed: return errorSave
        case .saveNoSpace: return errorSaveNoSpace
        }
    }

    // MARK: - Updates

    static func updateAvailable(_ version: String) -> String {
        String(localized: "update.available", defaultValue: "Stelix \(version) is available")
    }
    static func updateSubtitle(_ date: String, size: String) -> String {
        String(localized: "update.subtitle", defaultValue: "Released on \(date) · \(size)")
    }
    static var updateFullNotes: String {
        String(localized: "update.fullNotes", defaultValue: "Full Release Notes on GitHub")
    }
    static var updateSource: String {
        String(localized: "update.source", defaultValue: "From GitHub. Your models, settings and audio permission stay.")
    }
    static func updateReady(_ version: String) -> String {
        String(localized: "update.readyNow", defaultValue: "Stelix \(version) is ready.")
    }
    static var updateRestartHint: String {
        String(localized: "update.restartHint",
               defaultValue: "Stelix will quit and reopen to complete the update. Save your Studio stems first.")
    }
    static var updateAuto: String {
        String(localized: "update.auto", defaultValue: "Install future updates automatically")
    }
    static var updateAutoHint: String {
        String(localized: "update.autoHint",
               defaultValue: "Updates download from GitHub and install when you quit Stelix. You can change this in Settings.")
    }
    static var updateInstall: String { String(localized: "update.install", defaultValue: "Install and Restart") }
    static var updateInstalling: String { String(localized: "update.installing", defaultValue: "Installing…") }
    static func updatePending(_ version: String) -> String {
        String(localized: "update.pendingTitle", defaultValue: "Stelix \(version) is ready to install")
    }
    static func updatePendingSubtitle(_ date: String) -> String {
        String(localized: "update.pendingSubtitle", defaultValue: "Released on \(date) · already downloaded")
    }
    static var updatePendingHint: String {
        String(localized: "update.pendingHint",
               defaultValue: "Save your Studio stems before installing. If you choose Later, the update installs when you quit Stelix.")
    }
    static var updateCannotReplace: String {
        String(localized: "update.cannotReplace", defaultValue: "Stelix couldn’t be replaced in Applications.")
    }
    static var updateCannotReplaceHint: String {
        String(localized: "update.cannotReplaceHint",
               defaultValue: "The DMG is in Downloads. Quit Stelix, drag the new version to Applications and choose Replace.")
    }
    static var updateQuitAndOpen: String { String(localized: "update.quitAndOpen", defaultValue: "Quit and Open the DMG") }
    static var updateLater: String { String(localized: "update.later", defaultValue: "Later") }
    static var updateSkip: String { String(localized: "update.skip", defaultValue: "Skip This Version") }

    static func whatsNewTitle(_ version: String) -> String {
        String(localized: "whatsNew.title", defaultValue: "What’s New in Stelix \(version)")
    }
    static var whatsNewSubtitle: String {
        String(localized: "whatsNew.subtitle", defaultValue: "Update installed automatically")
    }
    static var whatsNewContinue: String { String(localized: "whatsNew.continue", defaultValue: "Continue") }

    /// The donation window's title, and the link in Settings.
    static var donationTitle: String { String(localized: "donation.title", defaultValue: "Support Stelix") }
    static var donationText: String {
        String(localized: "donation.text",
               defaultValue: "Stelix is free and open source. If you find it useful, you can support its development with a donation.")
    }
    static var donationCaption: String {
        String(localized: "donation.caption",
               defaultValue: "Donations are made on Ko-fi, in your browser, and don’t unlock extra features.")
    }
    static var donationNotNow: String { String(localized: "donation.notNow", defaultValue: "Not Now") }
    static var donationDonate: String { String(localized: "donation.donate", defaultValue: "Donate") }

    static func updateFailure(_ failure: UpdateCenter.Failure) -> String {
        switch failure {
        case .network: modelFailure(.network)
        case .unavailable: String(localized: "update.error.unavailable",
                                  defaultValue: "This version is no longer on GitHub. Try again later.")
        case .checksum: modelFailure(.checksum)
        case .verification: String(localized: "update.error.verification",
                                   defaultValue: "This file isn't a genuine Stelix update. It was deleted.")
        case .write: String(localized: "update.error.write", defaultValue: "Can't save the update. Check your disk space.")
        }
    }

    static var settingsUpdatePolicy: String { String(localized: "settings.updatePolicy", defaultValue: "Updates") }
    static func updatePolicy(_ policy: UpdatePolicy) -> String {
        switch policy {
        case .install: String(localized: "settings.updatePolicy.install", defaultValue: "Install automatically")
        case .notify: String(localized: "settings.updatePolicy.notify", defaultValue: "Notify me")
        case .off: String(localized: "settings.updatePolicy.off", defaultValue: "Don’t check")
        }
    }
    static var settingsStats: String { String(localized: "settings.stats", defaultValue: "Help improve Stelix") }
    static var settingsStatsDetail: String {
        String(localized: "settings.statsDetail", defaultValue: "Once a week Stelix shares the app version, macOS version, chip and memory range. The data does not include your name, your audio or the files you use with Stelix. You can turn it off at any time.")
    }
    static var settingsCheckNow: String { String(localized: "settings.checkNow", defaultValue: "Check Now") }
    static var settingsChecking: String { String(localized: "settings.checking", defaultValue: "Checking…") }
    static var settingsUpToDate: String { String(localized: "settings.upToDate", defaultValue: "Stelix is up to date.") }
    static var settingsCheckFailed: String { String(localized: "settings.checkFailed", defaultValue: "Can't check now.") }
    static func settingsUpdateAvailable(_ version: String) -> String {
        String(localized: "settings.updateAvailable", defaultValue: "Stelix \(version) available")
    }

    // MARK: - Welcome

    static var welcomeHelloTitle: String { String(localized: "welcome.hello.title", defaultValue: "Welcome to Stelix") }
    static var welcomeHelloText: String {
        String(localized: "welcome.hello.text", defaultValue: "Any song, split into stems.\nLive.")
    }
    static var welcomeInsideTitle: String {
        String(localized: "welcome.inside.title", defaultValue: "Hear what’s inside\na song.")
    }
    static var welcomeLiveText: String {
        String(localized: "welcome.live.text", defaultValue: "Play a song on your Mac, from any app, and Stelix splits it as you listen. Take out the vocals and sing along, or the drums and play them yourself.")
    }
    static var welcomeLiveNote: String {
        String(localized: "welcome.live.note", defaultValue: "Hold a stem to hear it alone.")
    }
    static var welcomeStudioText: String {
        String(localized: "welcome.studio.text", defaultValue: "When you want the best quality. Record what your Mac plays or drop a file: you get up to six stems, ready to save as WAV.")
    }
    static var welcomeControlsTitle: String { String(localized: "welcome.controls.title", defaultValue: "Controls") }
    static var welcomeControlsText: String {
        String(localized: "welcome.controls.text", defaultValue: "Too high for your voice? Change the key. Is your instrument not at 440 Hz? Adjust the tuning. In Studio, slow the song down to practice, and the click keeps you in time.")
    }
    static var welcomeControlsNote: String {
        String(localized: "welcome.controls.note", defaultValue: "BPM, key and click require macOS 27.")
    }
    static var welcomeMenuBarTitle: String {
        String(localized: "welcome.menuBar.title", defaultValue: "Always within reach")
    }
    static var welcomeMenuBarText: String {
        String(localized: "welcome.menuBar.text", defaultValue: "Find Stelix at the top, in the menu bar. When you don’t need it, switch to Original: your Mac sounds as usual.")
    }
    static var welcomeUpdates: String {
        String(localized: "welcome.updates", defaultValue: "Install updates automatically")
    }
    static var welcomeUpdatesHint: String {
        String(localized: "welcome.updatesHint", defaultValue: "They download from GitHub and install when you quit Stelix. You can change your mind in Settings.")
    }
    static var welcomeConsentTitle: String {
        String(localized: "welcome.consent.title", defaultValue: "Help improve Stelix")
    }
    static var welcomeConsentText: String {
        String(localized: "welcome.consent.text", defaultValue: "With your consent, once a week Stelix shares basic technical information: app version, macOS version, chip and memory range.")
    }
    static var welcomeConsentPrivate: String {
        String(localized: "welcome.consent.private", defaultValue: "The data does not include your name, your audio or the files you use with Stelix.")
    }
    static var welcomeConsentChange: String {
        String(localized: "welcome.consent.change", defaultValue: "You can change your mind at any time in Settings.")
    }
    /// Whose the statistics are, where they go and what comes from the IP address; the privacy policy, linked
    /// next to it, has the rest. Also under the toggle in Settings.
    static var statsLegal: String {
        String(localized: "stats.legal", defaultValue: "Data controller: \(AppInfo.copyrightHolder). The data, including the country and region derived from the IP address, is stored by Aptabase in the European Union.")
    }
    static var welcomeConsentNo: String { String(localized: "welcome.consent.no", defaultValue: "No Thanks") }
    static var welcomeConsentAllow: String { String(localized: "welcome.consent.allow", defaultValue: "Allow") }
    static var welcomeStart: String { String(localized: "welcome.start", defaultValue: "Start") }
    static var welcomeNext: String { String(localized: "welcome.next", defaultValue: "Next") }
    static var welcomeBack: String { String(localized: "welcome.back", defaultValue: "Back") }
    static var welcomeSkip: String { String(localized: "welcome.skip", defaultValue: "Skip") }
    static var welcomeDone: String { String(localized: "welcome.done", defaultValue: "Done") }
}
