// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

struct StemMixTests {
    @Test func soloVoiceKeepsVolumes() {
        var mix = StemMix.allOn(Stem.live)
        mix.controls[.drums]?.volume = 0.5
        let solo = mix.applying(.soloVoice)
        #expect(solo.controls[.vocals]?.enabled == true)
        #expect(solo.controls[.drums]?.enabled == false)
        #expect(solo.controls[.bass]?.enabled == false)
        #expect(solo.controls[.other]?.enabled == false)
        #expect(solo.controls[.drums]?.volume == 0.5)
    }

    @Test func noVoiceDisablesOnlyVocals() {
        let mix = StemMix.allOn(Stem.live).applying(.noVoice)
        #expect(mix.controls[.vocals]?.enabled == false)
        #expect(mix.controls[.drums]?.enabled == true)
        #expect(mix.controls[.bass]?.enabled == true)
        #expect(mix.controls[.other]?.enabled == true)
    }

    @Test func allEnablesEverything() {
        let mix = StemMix.allOn(Stem.studio).applying(.soloVoice).applying(.all)
        for stem in Stem.studio {
            #expect(mix.controls[stem]?.enabled == true)
        }
        #expect(mix.controls.count == 6)
    }

    @Test func effectiveGainZeroWhenDisabledOrMissing() {
        var mix = StemMix.allOn(Stem.live)
        mix.controls[.bass]?.volume = 0.7
        #expect(mix.effectiveGain(.bass) == 0.7)
        mix.controls[.bass]?.enabled = false
        #expect(mix.effectiveGain(.bass) == 0)
        #expect(mix.effectiveGain(.piano) == 0)
    }

    @Test func matchingPresetDetectsSoloVoice() {
        let base = StemMix.allOn(Stem.live)
        #expect(base.matchingPreset == .all)
        #expect(base.applying(.soloVoice).matchingPreset == .soloVoice)
        #expect(base.applying(.noVoice).matchingPreset == .noVoice)
        var voiceAndBass = base.applying(.soloVoice)
        voiceAndBass.controls[.bass]?.enabled = true
        #expect(voiceAndBass.matchingPreset == nil)
    }

    @Test func soloingKeepsVolumesAndTurnsOthersOff() {
        var mix = StemMix.allOn(Stem.live)
        mix.controls[.drums]?.volume = 0.5
        mix.controls[.vocals]?.enabled = false
        let solo = mix.soloing(.vocals)
        #expect(solo.controls[.vocals]?.enabled == true)
        #expect(solo.controls[.drums]?.enabled == false)
        #expect(solo.controls[.bass]?.enabled == false)
        #expect(solo.controls[.other]?.enabled == false)
        #expect(solo.controls[.drums]?.volume == 0.5)
    }

    @Test func soloingAbsentStemChangesNothing() {
        #expect(StemMix.allOn(Stem.live).soloing(.piano) == StemMix.allOn(Stem.live))
    }

    @Test func soloStemOnlyWhenExactlyOneIsOn() {
        let all = StemMix.allOn(Stem.live)
        #expect(all.soloStem == nil)
        #expect(all.soloing(.bass).soloStem == .bass)
        var none = all
        for stem in Stem.live { none.controls[stem]?.enabled = false }
        #expect(none.soloStem == nil)
        var two = all.soloing(.bass)
        two.controls[.drums]?.enabled = true
        #expect(two.soloStem == nil)
    }

    @Test func soloOfVocalsMatchesVocalsOnly() {
        #expect(StemMix.allOn(Stem.studio).soloing(.vocals).matchingPreset == .soloVoice)
    }

    @Test func levelsMatchMeasuredTable() {
        // values measured on an M3 Max (htdemucs p95 161.7 ms)
        #expect(abs(LiveLevel.intermediate.targetDelay - 1.0) < 1e-9)
        #expect(abs(LiveLevel.base.targetDelay - 0.65) < 1e-9)
        #expect(abs(LiveLevel.pro.targetDelay - 3.20) < 1e-9)
        #expect(LiveLevel.base.hop == 0.30)
        #expect(LiveLevel.pro.hop == 1.05)
        // The ML thread must finish within the margin, and htdemucs has p95 0.162 s.
        #expect(LiveLevel.intermediate.lookahead == 0.25)
        #expect(LiveLevel.intermediate.margin == 0.25)
        for level in LiveLevel.allCases { #expect(level.margin >= 0.25) }
        for level in LiveLevel.allCases { #expect(level.lookahead >= 0.1) }
        #expect(LiveLevel.pro.modelName == "htdemucs_ft")
        #expect(LiveLevel.intermediate.modelName == "htdemucs")
    }

    @Test func stemMixRoundTripsJSON() throws {
        var mix = StemMix.allOn(Stem.live).applying(.noVoice)
        mix.controls[.other]?.volume = 0.25
        let data = try JSONEncoder().encode(mix)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"vocals\""))
        let decoded = try JSONDecoder().decode(StemMix.self, from: data)
        #expect(decoded == mix)
    }

    /// The visible names are given by the app; inside, the stem files are named in English.
    @Test func stemOrderAndInternalFileNames() {
        #expect(Stem.live == [.vocals, .drums, .bass, .other])
        #expect(Stem.studio == [.vocals, .piano, .guitar, .bass, .drums, .other])
        #expect(Stem.guitar.fileName == "guitar.wav")
    }

    // MARK: The click (Task 12.2)

    @Test func clickIsLastOfTheStudioTracksAndFollowsTheDrums() {
        #expect(Stem.studioTracks == Stem.studio + [.click])
        #expect(Stem.click.fileName == "click.wav")
        #expect(Stem.studioTracks.filter(\.followsDrums) == [.drums, .click])
    }

    /// A clip with a click: it comes in off at 100%, the stems keep their state.
    @Test func fittingAddsTheClickOff() {
        var mix = StemMix.allOn(Stem.studio)
        mix.controls[.bass]?.volume = 0.4
        let fitted = mix.fitting(Stem.studioTracks)
        #expect(fitted.controls[.click] == StemControl(enabled: false, volume: 1))
        #expect(fitted.controls[.bass]?.volume == 0.4)
        #expect(fitted.controls.count == 7)
    }

    /// The click's state stays from a clip to the next; a clip without one takes it away.
    @Test func fittingKeepsTheClickOrTakesItAway() {
        var mix = StemMix.allOn(Stem.studio).fitting(Stem.studioTracks)
        mix.controls[.click] = StemControl(enabled: true, volume: 0.3)
        #expect(mix.fitting(Stem.studioTracks).controls[.click] == StemControl(enabled: true, volume: 0.3))
        let without = mix.fitting(Stem.studio)
        #expect(without.controls[.click] == nil)
        #expect(without.matchingPreset == .all)
    }

    /// Like any other stem (Gabriele, 30/11): the presets and the solos turn it on and off.
    @Test func presetsAndSolosTouchTheClick() {
        let mix = StemMix.allOn(Stem.studio).fitting(Stem.studioTracks)
        #expect(mix.matchingPreset == nil)
        #expect(mix.applying(.all).controls[.click]?.enabled == true)
        #expect(mix.applying(.noVoice).controls[.click]?.enabled == true)
        #expect(mix.applying(.all).applying(.soloVoice).controls[.click]?.enabled == false)
        #expect(mix.applying(.all).soloing(.guitar).controls[.click]?.enabled == false)
        let click = mix.soloing(.click)
        #expect(click.soloStem == .click)
        #expect(click.controls.filter { $0.value.enabled }.keys.sorted { $0.rawValue < $1.rawValue } == [.click])
    }

    /// The tracks a clip has, in UI order: the click last, only with its file.
    @Test func resultTracksInOrder() {
        var files = Dictionary(uniqueKeysWithValues: Stem.studio.map { ($0, "/f/\($0.fileName)") })
        #expect(StemsResult(folder: "/f", files: files, duration: 1, waveforms: [:]).tracks == Stem.studio)
        files[.click] = "/f/click.wav"
        #expect(StemsResult(folder: "/f", files: files, duration: 1, waveforms: [:]).tracks == Stem.studioTracks)
    }

    /// BPM and key hide on silence: the click is never silent and does not count.
    @Test func silenceIgnoresTheClick() {
        let quiet = [Float](repeating: 0, count: 600)
        var waveforms = Dictionary(uniqueKeysWithValues: Stem.studio.map { ($0, quiet) })
        waveforms[.click] = [Float](repeating: 0.5, count: 600)
        let beats = stride(from: 0.0, to: 60, by: 0.5).map { $0 }
        let result = StemsResult(folder: "/f", files: [:], duration: 60, waveforms: waveforms, beats: beats)
        #expect(result.bpm(at: 30) == nil)
        waveforms[.drums] = [Float](repeating: 0.5, count: 600)
        let loud = StemsResult(folder: "/f", files: [:], duration: 60, waveforms: waveforms, beats: beats)
        #expect(loud.bpm(at: 30) != nil)
    }
}
