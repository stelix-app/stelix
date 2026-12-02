// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

/// A stem separated by the model, or the Studio's click track. The raw value is the name used by Demucs and
/// the JSON.
public enum Stem: String, Codable, Sendable, CaseIterable, CodingKeyRepresentable {
    case vocals, drums, bass, other, piano, guitar
    /// The metronome: not separated by a model, written by the engine on the track's beats (`ClickTrack`). In
    /// the mix, the solo and the presets it is a stem like the others; in the graph it follows the drums.
    case click

    /// The 4 Live stems (htdemucs), in UI order.
    public static let live: [Stem] = [.vocals, .drums, .bass, .other]
    /// The Live's tracks in UI order where the click exists (macOS 27): the 4 stems, then the click, last.
    public static let liveTracks: [Stem] = live + [.click]
    /// The 6 Studio stems (htdemucs_6s and sidecar), in UI order.
    public static let studio: [Stem] = [.vocals, .piano, .guitar, .bass, .drums, .other]
    /// The Studio's tracks in UI order: the 6 stems, then the click, last. The click is there only when the
    /// track has beats.
    public static let studioTracks: [Stem] = studio + [.click]

    /// Never through the transposing time pitch: the drums have no pitch, the click keeps its own.
    public var followsDrums: Bool { self == .drums || self == .click }

    /// The file name in the working folders, in English. On Save the app chooses the name
    /// in the language of whoever uses Stelix.
    public var fileName: String { "\(rawValue).wav" }
}
