// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

/// Shortcuts that turn the instrument stems on or off without touching the volumes, nor the click: on or off, it stays
/// as it was.
public enum Preset: String, Codable, Sendable, CaseIterable {
    case soloVoice, noVoice, all

    func enables(_ stem: Stem) -> Bool {
        switch self {
        case .soloVoice: stem == .vocals
        case .noVoice: stem != .vocals
        case .all: true
        }
    }
}

public struct StemControl: Codable, Sendable, Equatable {
    public var enabled: Bool
    /// 0...1
    public var volume: Float

    public init(enabled: Bool, volume: Float) {
        self.enabled = enabled
        self.volume = volume
    }

    /// How a track first comes in: on at 100%, the click off (a metronome is asked for, never imposed).
    public static func initial(_ stem: Stem) -> StemControl {
        StemControl(enabled: stem != .click, volume: 1)
    }
}

/// The mixer state: for each stem present, on or off and volume.
public struct StemMix: Codable, Sendable, Equatable {
    public var controls: [Stem: StemControl]

    public init(controls: [Stem: StemControl]) {
        self.controls = controls
    }

    public static func allOn(_ stems: [Stem]) -> StemMix {
        StemMix(controls: Dictionary(uniqueKeysWithValues: stems.map { ($0, StemControl(enabled: true, volume: 1)) }))
    }

    /// The mix for a clip with these tracks: one the mix lacks comes in as `StemControl.initial`, one the clip
    /// has not goes away (the click of a clip without beats), the others keep their state.
    public func fitting(_ tracks: [Stem]) -> StemMix {
        StemMix(controls: Dictionary(uniqueKeysWithValues: tracks.map { ($0, controls[$0] ?? .initial($0)) }))
    }

    /// A saved mix for `tracks`: valid if it has the same stems, with or without the click, and volumes between 0
    /// and 1. One saved without the click gets it off; one with it, for tracks without, loses it. `nil` otherwise.
    public static func restored(_ saved: StemMix, for tracks: [Stem]) -> StemMix? {
        guard Set(saved.controls.keys).subtracting([.click]) == Set(tracks).subtracting([.click]),
              saved.controls.values.allSatisfy({ (0...1).contains($0.volume) }) else { return nil }
        return saved.fitting(tracks)
    }

    /// Changes only `enabled`, and never the click's: the volumes stay as chosen.
    public func applying(_ preset: Preset) -> StemMix {
        var copy = self
        for stem in controls.keys where stem != .click {
            copy.controls[stem]?.enabled = preset.enables(stem)
        }
        return copy
    }

    /// Only `stem` on, the others off; the volumes stay as chosen. A stem not in the mix changes nothing.
    public func soloing(_ stem: Stem) -> StemMix {
        guard controls[stem] != nil else { return self }
        var copy = self
        for other in controls.keys {
            copy.controls[other]?.enabled = other == stem
        }
        return copy
    }

    /// The stem that plays alone: the only one on, if exactly one is.
    public var soloStem: Stem? {
        let on = controls.filter { $0.value.enabled }
        return on.count == 1 ? on.first?.key : nil
    }

    /// The same mix with the click off: how it starts, at each Live start and with each new clip of the Studio.
    public func withClickOff() -> StemMix {
        var copy = self
        copy.controls[.click]?.enabled = false
        return copy
    }

    /// Mixer gain: the volume if the stem is on, otherwise 0. An absent stem is 0.
    public func effectiveGain(_ stem: Stem) -> Float {
        guard let control = controls[stem], control.enabled else { return 0 }
        return control.volume
    }

    /// The preset whose switches match the current ones, the click's aside, to highlight it in the UI.
    public var matchingPreset: Preset? {
        Preset.allCases.first { preset in
            controls.allSatisfy { stem, control in stem == .click || control.enabled == preset.enables(stem) }
        }
    }
}
