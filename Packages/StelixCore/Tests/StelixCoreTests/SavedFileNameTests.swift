// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

/// What changed a saved file goes in its name, between brackets (Gabriele, 30/11).
struct SavedFileNameTests {
    private static func name(_ stem: Stem, _ base: String, transpose: Int = 0, speed: Int = 100,
                             clickMeter: ClickMeter = .auto, bpm: String? = nil, noAccent: String = "noaccent") -> String {
        SavedFileName.name(base, stem: stem, transpose: Transpose(semitones: transpose), speed: Speed(percent: speed),
                           clickMeter: clickMeter, heardBPM: bpm, noAccent: noAccent)
    }

    @Test func nothingChangedKeepsTheName() {
        #expect(Self.name(.vocals, "voce.wav") == "voce.wav")
        #expect(Self.name(.click, "click.wav") == "click.wav")
    }

    @Test func stemsSayTransposeAndSpeed() {
        #expect(Self.name(.vocals, "voce.wav", transpose: 3) == "voce(+3st).wav")
        #expect(Self.name(.vocals, "voce.wav", transpose: -5, speed: 80) == "voce(-5st_80%).wav")
        #expect(Self.name(.bass, "basso.wav", speed: 125) == "basso(125%).wav")
    }

    /// The drums and the click are never transposed: their names do not say it.
    @Test func drumsSayOnlyTheSpeed() {
        #expect(Self.name(.drums, "batteria.wav", transpose: 3) == "batteria.wav")
        #expect(Self.name(.drums, "batteria.wav", transpose: 3, speed: 80) == "batteria(80%).wav")
        #expect(Self.name(.click, "click.wav", transpose: 3) == "click.wav")
    }

    /// In Auto the click follows the song: at another speed it is another click.
    @Test func autoClickSaysTheSpeed() {
        #expect(Self.name(.click, "click.wav", speed: 80) == "click(80%).wav")
    }

    /// A typed tempo is as heard, the speed already in it.
    @Test func typedTempoSaysTheBPM() {
        #expect(Self.name(.click, "click.wav", speed: 80, clickMeter: ClickMeter(bpm: 97.5), bpm: "78")
                == "click(78bpm).wav")
    }

    /// The meter only when chosen ("/" cannot be in a file name), the accent only when off.
    @Test func chosenMeterAndAccentOff() {
        let meter = Meter(beats: 6, unit: 8)
        #expect(Self.name(.click, "click.wav", clickMeter: ClickMeter(meter: meter, bpm: 78), bpm: "78")
                == "click(6-8_78bpm).wav")
        #expect(Self.name(.click, "click.wav", clickMeter: ClickMeter(meter: meter)) == "click(6-8).wav")
        #expect(Self.name(.click, "click.wav", speed: 80, clickMeter: ClickMeter(accent: false))
                == "click(80%_noaccent).wav")
    }

    /// The word for the accent turned off is the app's, in its language.
    @Test func accentOffInTheAppsLanguage() {
        #expect(Self.name(.click, "click.wav", clickMeter: ClickMeter(accent: false), noAccent: "senzaaccento")
                == "click(senzaaccento).wav")
    }

    @Test func aNameWithoutExtensionGetsTheTagsAtTheEnd() {
        #expect(Self.name(.vocals, "voce", transpose: 3) == "voce(+3st)")
    }
}
