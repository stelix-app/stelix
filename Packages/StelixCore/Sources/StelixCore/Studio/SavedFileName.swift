// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

/// The name of a saved file: what changed it between brackets before the extension, "voce(+3st_80%).wav", so that
/// every save of the same stems can sit in one folder. Nothing changed: the name as it is.
public enum SavedFileName {
    /// The click's sound in a file name: the names of the user's files ("wood-bell" for "wood.wav" and "bell.aiff") and
    /// the notes of Stelix's own ("C3-D4"); `nil` for Stelix's own at its usual notes. `accent`: whether it is heard.
    public static func sound(_ choice: ClickSoundChoice, notes: ClickNotes, accent: Bool) -> String? {
        let moved = accent && choice.accent == nil && choice.accentSemitones != ClickSound.usualSemitones
        let beat = choice.beat.map { fit($0.name) + (moved ? "\(choice.accentSemitones < 0 ? "" : "+")\(choice.accentSemitones)st" : "") }
        // The accent made from the beat's file has no name of its own, only its semitones if not the usual ones.
        let accented = !accent ? nil : choice.accent.map { fit($0.name) } ?? (choice.beat == nil ? notes.accent.name : nil)
        let usual = choice.beat == nil && notes.beat == .beat
            && (!accent || choice.accent == nil && notes.accent == .accent)
        guard !usual else { return nil }
        return [beat ?? notes.beat.name, accented].compactMap { $0 }.joined(separator: "-")
    }

    private static func fit(_ file: String) -> String {
        let dot = file.lastIndex(of: ".").flatMap { $0 == file.startIndex ? nil : $0 }
        let base = file[..<(dot ?? file.endIndex)].map { $0 == "/" || $0 == ":" ? "-" : $0 }
            .filter { !$0.unicodeScalars.contains { $0.properties.generalCategory == .control } }
        let name = String(String(base).trimmingPrefix(while: \.isWhitespace).prefix(soundLength))
        return name.isEmpty ? "sound" : name
    }

    private static let soundLength = 40

    /// `base` is the app's name in its language ("voce.wav"). A stem says the semitones and the tuning offset, if it is
    /// moved (not the drums), and the speed. The click says the meter if chosen ("6-8": "/" cannot be in a file name), then the typed
    /// tempo as heard (`heardBPM`, "78bpm", the speed already in it) or else the speed, then `noAccent` if the accent
    /// is off (the app's word, in its language: "noaccent", "senzaaccento"), then `clickSound` (`sound(_:notes:accent:)`).
    public static func name(_ base: String, stem: Stem, transpose: Transpose, pitchOffset: PitchOffset = .zero,
                            speed: Speed, clickMeter: ClickMeter, heardBPM: String?, noAccent: String,
                            clickSound: String? = nil) -> String {
        var tags: [String?] = []
        if stem == .click {
            tags.append(clickMeter.meter.map { "\($0.beats)-\($0.unit)" })
            tags.append(clickMeter.bpm != nil ? heardBPM.map { "\($0)bpm" } : speed.fileTag)
            tags.append(clickMeter.accent ? nil : noAccent)
            tags.append(clickSound)
        } else {
            tags.append(stem.followsDrums ? nil : transpose.fileTag)
            tags.append(stem.followsDrums ? nil : pitchOffset.fileTag)
            tags.append(speed.fileTag)
        }
        let tag = tags.compactMap { $0 }.joined(separator: "_")
        guard !tag.isEmpty else { return base }
        guard let dot = base.lastIndex(of: "."), dot != base.startIndex else { return "\(base)(\(tag))" }
        return "\(base[..<dot])(\(tag))\(base[dot...])"
    }
}
