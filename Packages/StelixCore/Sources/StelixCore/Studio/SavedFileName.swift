// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

/// The name of a saved file: what changed it between brackets before the extension, "voce(+3st_80%).wav", so that
/// every save of the same stems can sit in one folder (Gabriele, 30/11). Nothing changed: the name as it is.
public enum SavedFileName {
    /// `base` is the app's name in its language ("voce.wav"). A stem says the semitones, if it is transposed (not the
    /// drums), and the speed. The click says the meter if chosen ("6-8": "/" cannot be in a file name), then the typed
    /// tempo as heard (`heardBPM`, "78bpm", the speed already in it) or else the speed, then `noAccent` if the accent
    /// is off (the app's word, in its language: "noaccent", "senzaaccento").
    public static func name(_ base: String, stem: Stem, transpose: Transpose, speed: Speed, clickMeter: ClickMeter,
                            heardBPM: String?, noAccent: String) -> String {
        var tags: [String?] = []
        if stem == .click {
            tags.append(clickMeter.meter.map { "\($0.beats)-\($0.unit)" })
            tags.append(clickMeter.bpm != nil ? heardBPM.map { "\($0)bpm" } : speed.fileTag)
            tags.append(clickMeter.accent ? nil : noAccent)
        } else {
            tags.append(stem.followsDrums ? nil : transpose.fileTag)
            tags.append(speed.fileTag)
        }
        let tag = tags.compactMap { $0 }.joined(separator: "_")
        guard !tag.isEmpty else { return base }
        guard let dot = base.lastIndex(of: "."), dot != base.startIndex else { return "\(base)(\(tag))" }
        return "\(base[..<dot])(\(tag))\(base[dot...])"
    }
}
