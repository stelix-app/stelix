// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// The user's sounds for the click, as the app remembers them; `nil`: none.
public struct ClickSoundChoice: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable {
        /// The prepared copy, in the store's folder.
        public let file: String
        /// The user's file, as the panel shows it.
        public let name: String
        /// Only the first part of the sound is used (`ClickSample.maxSeconds`).
        public let cut: Bool

        public init(file: String, name: String, cut: Bool) {
            self.file = file
            self.name = name
            self.cut = cut
        }
    }

    /// Another one has the usual semitones.
    public var beat: Item? {
        didSet { if beat != oldValue { accentSemitones = ClickSound.usualSemitones } }
    }
    public var accent: Item?
    /// Of the accent made from the beat's file: how it goes with that sound.
    public var accentSemitones = ClickSound.usualSemitones

    public init(beat: Item? = nil, accent: Item? = nil) {
        self.beat = beat
        self.accent = accent
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        beat = try container.decodeIfPresent(Item.self, forKey: .beat)
        accent = try container.decodeIfPresent(Item.self, forKey: .accent)
        let semitones = try container.decodeIfPresent(Int.self, forKey: .accentSemitones) ?? ClickSound.usualSemitones
        accentSemitones = Transpose(semitones: semitones).semitones
    }
}

/// The folder of the prepared copies: the user's own files can be moved or deleted.
public struct ClickSoundStore: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// Prepares `source` and keeps a copy, every time under another name: an engine may be reading the one it replaces,
    /// and the name tells two sounds apart.
    public func load(_ source: URL) throws(ClickSample.Problem) -> ClickSoundChoice.Item {
        let prepared = try ClickSample.read(source)
        let file = "\(UUID().uuidString).wav"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try prepared.sample.write(to: folder.appending(path: file))
        } catch {
            throw .notSaved
        }
        return ClickSoundChoice.Item(file: file, name: source.lastPathComponent, cut: prepared.cut)
    }

    /// For the engine and the save, with the notes of the mode.
    public func settings(_ choice: ClickSoundChoice, notes: ClickNotes) -> ClickSoundSettings {
        ClickSoundSettings(beat: path(choice.beat), accent: path(choice.accent), notes: notes,
                           accentSemitones: choice.accentSemitones)
    }

    public func path(_ item: ClickSoundChoice.Item?) -> String? {
        item.map { folder.appending(path: $0.file).path }
    }

    /// At launch: `choice` without the copies that are gone; the copies it does not have are deleted.
    public func tidied(_ choice: ClickSoundChoice) -> ClickSoundChoice {
        let fm = FileManager.default
        let files = Set((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
        func there(_ item: ClickSoundChoice.Item?) -> ClickSoundChoice.Item? { item.flatMap { files.contains($0.file) ? $0 : nil } }
        var kept = choice
        kept.beat = there(choice.beat)
        kept.accent = there(choice.accent)
        for file in files where file != kept.beat?.file && file != kept.accent?.file {
            try? fm.removeItem(at: folder.appending(path: file))
        }
        return kept
    }
}
