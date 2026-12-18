// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

/// What changed a saved file goes in its name, between brackets.
struct SavedFileNameTests {
    private static func name(_ stem: Stem, _ base: String, transpose: Int = 0, offset: Int = 0, speed: Int = 100,
                             clickMeter: ClickMeter = .auto, bpm: String? = nil, noAccent: String = "noaccent") -> String {
        SavedFileName.name(base, stem: stem, transpose: Transpose(semitones: transpose),
                           pitchOffset: PitchOffset(tenths: offset), speed: Speed(percent: speed),
                           clickMeter: clickMeter, heardBPM: bpm, noAccent: noAccent)
    }

    /// The tuning offset right after the semitones, with its tenth when it has one: two offsets never share a name, so a
    /// second save never finds the first one's files in its place.
    @Test func stemsSayTheTuningOffset() {
        #expect(Self.name(.vocals, "voce.wav", transpose: 3, offset: 320, speed: 80) == "voce(+3st_+32ct_80%).wav")
        #expect(Self.name(.vocals, "voce.wav", offset: 318) == "voce(+31.8ct).wav")
        #expect(Self.name(.vocals, "voce.wav", offset: 324) == "voce(+32.4ct).wav")
        #expect(Self.name(.bass, "basso.wav", offset: -150) == "basso(-15ct).wav")
        #expect(Self.name(.bass, "basso.wav", offset: -3) == "basso(-0.3ct).wav")
    }

    @Test func drumsAndClickNeverSayTheTuningOffset() {
        #expect(Self.name(.drums, "batteria.wav", offset: 318) == "batteria.wav")
        #expect(Self.name(.click, "click.wav", offset: 318) == "click.wav")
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

    /// The user's sound, last.
    @Test func clickSaysItsSound() {
        func name(_ sound: String?, _ meter: ClickMeter = .auto) -> String {
            SavedFileName.name("click.wav", stem: .click, transpose: .off, speed: .normal, clickMeter: meter,
                               heardBPM: nil, noAccent: "noaccent", clickSound: sound)
        }
        #expect(name("wood") == "click(wood).wav")
        #expect(name("wood", ClickMeter(meter: Meter(beats: 6, unit: 8), accent: false)) == "click(6-8_noaccent_wood).wav")
        #expect(name(nil) == "click.wav")
        // Only the click's.
        #expect(SavedFileName.name("voce.wav", stem: .vocals, transpose: .off, speed: .normal, clickMeter: .auto,
                                   heardBPM: nil, noAccent: "noaccent", clickSound: "wood") == "voce.wav")
    }

    private static func tag(_ beat: String? = nil, _ accent: String? = nil, notes: (Int, Int)? = nil, accented: Bool = true) -> String? {
        func item(_ name: String?) -> ClickSoundChoice.Item? { name.map { .init(file: "a.wav", name: $0, cut: false) } }
        let notes = notes.map { ClickNotes(beat: ClickPitch(midi: $0.0), accent: ClickPitch(midi: $0.1)) }
        return SavedFileName.sound(ClickSoundChoice(beat: item(beat), accent: item(accent)), notes: notes ?? ClickNotes(), accent: accented)
    }

    /// From the names of the user's files, what a file name can have, and not too long.
    @Test func theSoundsNameIsFitForAFile() {
        #expect(Self.tag() == nil)
        #expect(Self.tag("wood.wav") == "wood")
        #expect(Self.tag("wood.wav", "bell.aiff") == "wood-bell")
        #expect(Self.tag(nil, "bell.aiff") == "B4-bell")
        #expect(Self.tag("wood.wav", "bell.aiff", accented: false) == "wood")
        #expect(Self.tag(nil, "bell.aiff", accented: false) == nil)
        #expect(Self.tag("a/b:c.v2.wav") == "a-b-c.v2")
        #expect(Self.tag("  .wav") == "sound")
        #expect(Self.tag(String(repeating: "x", count: 200) + ".wav")?.count == 40)
    }

    /// Stelix's own sound says its notes when they are not the usual ones.
    @Test func otherNotesAreSaid() {
        #expect(Self.tag(notes: (60, 74)) == "C3-D4")
        #expect(Self.tag(notes: (73, 91)) == "C#4-G5")
        #expect(Self.tag(notes: (83, 91)) == nil)
        #expect(Self.tag(notes: (60, 74), accented: false) == "C3")
        #expect(Self.tag(notes: (83, 74), accented: false) == nil)
        // A file has no note, nor has the accent made from it.
        #expect(Self.tag("wood.wav", notes: (60, 74)) == "wood")
        #expect(Self.tag(nil, "bell.wav", notes: (60, 74)) == "C3-bell")
    }

    /// The accent made from the beat's file says its semitones when they are not the usual ones.
    @Test func otherSemitonesAreSaid() {
        func tag(_ semitones: Int, accent: String? = nil, accented: Bool = true) -> String? {
            var choice = ClickSoundChoice(beat: .init(file: "a.wav", name: "wood.wav", cut: false),
                                          accent: accent.map { .init(file: "b.wav", name: $0, cut: false) })
            choice.accentSemitones = semitones
            return SavedFileName.sound(choice, notes: ClickNotes(), accent: accented)
        }
        #expect(tag(7) == "wood")
        #expect(tag(3) == "wood+3st")
        #expect(tag(-5) == "wood-5st")
        #expect(tag(0) == "wood+0st")
        #expect(tag(3, accented: false) == "wood")
        #expect(tag(3, accent: "bell.wav") == "wood-bell")
    }
}
