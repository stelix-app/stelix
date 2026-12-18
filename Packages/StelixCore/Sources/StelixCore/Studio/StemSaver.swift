// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AVFoundation
import Foundation
import Synchronization

/// Save: copies the stems from the temporary folder into their `StudioFolder` folder (`~/Music/Stelix/<name>`), a new
/// one the first time, the same one for every later save of the same stems. It copies, not moves: the player has
/// them open.
public enum StemSaver {
    /// The 6 stems with the names in `names`, plus `recording` as `recordingName` if present. The names are given by
    /// the app, in the language of whoever uses Stelix ("voce.wav" in Italian), with what changed (`SavedFileName`).
    /// `folder`: the one of an earlier save of these stems, made again if removed; `nil`: a new one. A file already
    /// there with the same name is the same save and is left as it is. If anything fails, a new folder is deleted, in
    /// an earlier one only the files this save wrote, and the error propagates.
    ///
    /// With `provenance` every saved stem says, in its own metadata, which software and which models
    /// made it (`WavInfo`). Only the copies: the temporary stems are open in the player. The
    /// recording is the audio as it was captured, and stays as it is.
    ///
    /// With a `transpose` or a `pitchOffset` other than 0 the drums and the recording are copied as they are, the
    /// other 5 stems go through `StemTransposer`, in parallel. With a `speed` other than 100% all 6 stems go through
    /// it, the drums at pitch 0; the recording is still copied as it is. `progress` gets 0...1 at most every 1%, ending
    /// at 1; `cancel` stops it with `CancellationError`, and the folder goes as after any error.
    ///
    /// The click, when the clip has one, is always saved too, like the drums: never transposed.
    /// With the beats it is made again from them, for `clickMeter` and at the speed, not stretched, which would
    /// smear it; without them its file is copied or stretched. No provenance: no model made it. With a sound of the
    /// user's, whose name says nothing of what is in it, a file of the same name that is not the same click is left as
    /// it is and the new one takes a number.
    public static func save(_ result: StemsResult, recording: URL?, sourceName: String?,
                            root: URL = StudioFolder.defaultRoot, date: Date,
                            names: (Stem) -> String, recordingName: String,
                            provenance: StemProvenance? = nil, transpose: Transpose = .off,
                            pitchOffset: PitchOffset = .zero,
                            speed: Speed = .normal, clickMeter: ClickMeter = .auto,
                            clickSound: ClickSound = .standard, into existing: URL? = nil,
                            cancel: SaveCancel? = nil,
                            progress: (@Sendable (Double) -> Void)? = nil) throws -> URL {
        let fm = FileManager.default
        let folder: URL
        if let existing {
            do { try fm.createDirectory(at: existing, withIntermediateDirectories: true) } catch {
                throw EngineFailure(.musicFolder)
            }
            folder = existing
        } else {
            folder = try StudioFolder.make(root: root, date: date, sourceName: sourceName)
        }
        // Listed before they are written: a half-written one goes too.
        var written: [URL] = []
        do {
            var shifted: [Shift] = []
            for stem in Stem.studioTracks {
                guard let path = result.files[stem] else {
                    if stem == .click { continue }
                    throw CocoaError(.fileNoSuchFile)
                }
                let saved = folder.appending(path: names(stem))
                if stem == .click, clickSound != .standard, let beats = result.beats, !beats.isEmpty {
                    let partial = folder.appending(path: ".\(saved.lastPathComponent)\(StemFiles.partialSuffix)")
                    written.append(partial)
                    try writeClick(beats: beats, bars: result.bars, eighths: result.eighths, meter: clickMeter,
                                   sound: clickSound, like: URL(fileURLWithPath: path), speed: speed, to: partial)
                    guard let free = freeName(for: partial, at: saved) else {
                        try fm.removeItem(at: partial)
                        continue
                    }
                    try fm.moveItem(at: partial, to: free)
                    written.append(free)
                    continue
                }
                if fm.fileExists(atPath: saved.path) { continue }
                written.append(saved)
                let cents = stem.followsDrums ? 0 : PitchShift(transpose: transpose, offset: pitchOffset).cents
                if stem == .click, let beats = result.beats, !beats.isEmpty {
                    try writeClick(beats: beats, bars: result.bars, eighths: result.eighths, meter: clickMeter,
                                   sound: .standard, like: URL(fileURLWithPath: path), speed: speed, to: saved)
                } else if cents == 0 && speed.isNormal {
                    try fm.copyItem(at: URL(fileURLWithPath: path), to: saved)
                } else {
                    shifted.append(Shift(source: URL(fileURLWithPath: path), saved: saved, cents: cents))
                }
            }
            if !shifted.isEmpty {
                try transposeAll(shifted, speed: speed, cancel: cancel, progress: progress)
            }
            if let provenance {
                for stem in Stem.studio where written.contains(folder.appending(path: names(stem))) {
                    try WavInfo.append(software: provenance.software, comment: provenance.comment,
                                       to: folder.appending(path: names(stem)))
                }
            }
            let savedRecording = folder.appending(path: recordingName)
            if let recording, !fm.fileExists(atPath: savedRecording.path) {
                written.append(savedRecording)
                try fm.copyItem(at: recording, to: savedRecording)
            }
        } catch {
            if existing == nil {
                try? fm.removeItem(at: folder)
            } else {
                for url in written { try? fm.removeItem(at: url) }
            }
            throw error
        }
        return folder
    }

    /// The click for `meter` at `speed`: every click `1 ÷ factor` later, as long as a stretched stem
    /// (`round(frames ÷ factor)`).
    private static func writeClick(beats: [Double], bars: [Double]?, eighths: Int?, meter: ClickMeter, sound: ClickSound,
                                   like source: URL, speed: Speed, to saved: URL) throws {
        let file = try AVAudioFile(forReading: source)
        let rate = file.processingFormat.sampleRate
        let frames = Int((Double(file.length) / speed.factor).rounded())
        let hits = ClickTrack.hits(beats: beats, bars: bars, meter: meter, duration: Double(file.length) / rate,
                                   sampleRate: rate, eighths: eighths).map {
            ClickTrack.Hit(frame: Int((Double($0.frame) / speed.factor).rounded()), accent: $0.accent)
        }
        try StemFiles.writeWAV(ClickTrack.render(hits, frames: frames, sampleRate: rate, sound: sound), frames: frames,
                               sampleRate: rate, to: saved)
    }

    /// `wanted`, or with the first free number; `nil` if one of those names already has the same file.
    private static func freeName(for file: URL, at wanted: URL) -> URL? {
        let fm = FileManager.default
        let base = wanted.deletingPathExtension().lastPathComponent
        var name = wanted, number = 2
        while fm.fileExists(atPath: name.path) {
            if fm.contentsEqual(atPath: file.path, andPath: name.path) { return nil }
            name = wanted.deletingLastPathComponent().appending(path: "\(base) \(number).\(wanted.pathExtension)")
            number += 1
        }
        return name
    }

    private struct Shift {
        let source: URL
        let saved: URL
        let cents: Double
    }

    /// One time pitch per stem, all together. The first error stops the others and is thrown.
    private static func transposeAll(_ stems: [Shift], speed: Speed, cancel: SaveCancel?,
                                     progress: (@Sendable (Double) -> Void)?) throws {
        let total = stems.reduce(0) { sum, stem in
            sum + Int((try? AVAudioFile(forReading: stem.source).length) ?? 0)
        }
        let stop = SaveCancel(parent: cancel)
        let state = Mutex<(done: [Int], reported: Double, error: (any Error)?)>(
            (Array(repeating: 0, count: stems.count), -1, nil))
        DispatchQueue.concurrentPerform(iterations: stems.count) { index in
            do {
                try StemTransposer.transpose(stems[index].source, to: stems[index].saved,
                                             cents: stems[index].cents, speed: speed, cancel: stop) { frames in
                    state.withLock { state in
                        state.done[index] = frames
                        let fraction = total > 0 ? Double(state.done.reduce(0, +)) / Double(total) : 1
                        guard fraction == 1 || fraction - state.reported >= 0.01 else { return }
                        state.reported = fraction
                        progress?(fraction)
                    }
                }
            } catch {
                state.withLock { if $0.error == nil { $0.error = error } }
                stop.cancel()
            }
        }
        if let error = state.withLock({ $0.error }) { throw error }
        state.withLock { state in
            if state.reported < 1 { progress?(1) }
        }
    }

    /// The disk has no room left: Foundation says it as `fileWriteOutOfSpace` (with `ENOSPC` underneath),
    /// a raw write as `ENOSPC`.
    public static func isOutOfSpace(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain, e.code == NSFileWriteOutOfSpaceError { return true }
        if e.domain == NSPOSIXErrorDomain, e.code == Int(ENOSPC) { return true }
        if let underlying = e.userInfo[NSUnderlyingErrorKey] as? Error { return isOutOfSpace(underlying) }
        return false
    }
}
