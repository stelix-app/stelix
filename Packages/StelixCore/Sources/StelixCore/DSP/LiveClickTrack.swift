// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Synchronization

/// The Live click as one more track of the mixer: the IOProc asks for the frames it is about to play and gets the
/// click's sound where the planned clicks fall, the same in both channels.
///
/// The control queue `publish`es the planned clicks (input frames, in order); the IOProc reads them without locks
/// or allocations. Two preallocated lists: the control queue fills the one the IOProc is not reading and then
/// makes it the active one; it waits (a few milliseconds at most, one callback) if the IOProc might still be
/// reading the one it is about to fill.
///
/// A click sounds only if its first frame falls in a block the IOProc plays: one planned in the past is not
/// started halfway. The one sounding is remembered and finished even if the next list no longer has it (a click
/// lasts 50 ms, longer than a callback); a click of the new list starting while it still sounds is the same click
/// planned again, and is left out.
public final class LiveClickTrack: @unchecked Sendable {
    public static let capacity = 256

    private let tone: UnsafeMutablePointer<Float>
    private let accent: UnsafeMutablePointer<Float>
    private let toneLength: Int
    private let accentLength: Int
    // The two lists, apart rather than in arrays: the IOProc reads them without reference counting.
    private let firstFrames: UnsafeMutablePointer<Int64>
    private let secondFrames: UnsafeMutablePointer<Int64>
    private let firstAccents: UnsafeMutablePointer<Bool>
    private let secondAccents: UnsafeMutablePointer<Bool>
    private let firstCount = Atomic<Int>(0)
    private let secondCount = Atomic<Int>(0)
    private let active = Atomic<Int>(0)
    /// The list the IOProc reads in this callback, -1 between callbacks.
    private let reading = Atomic<Int>(-1)

    // The IOProc's own: the click sounding (its first frame, whether accented).
    private var soundingStart: Int64 = .min
    private var soundingAccent = false

    public init(sampleRate: Double) {
        let toneSound = ClickTrack.sound(accent: false, sampleRate: sampleRate)
        let accentSound = ClickTrack.sound(accent: true, sampleRate: sampleRate)
        toneLength = toneSound.count
        accentLength = accentSound.count
        tone = .allocate(capacity: max(1, toneLength))
        tone.initialize(from: toneSound, count: toneLength)
        accent = .allocate(capacity: max(1, accentLength))
        accent.initialize(from: accentSound, count: accentLength)
        firstFrames = .allocate(capacity: Self.capacity)
        secondFrames = .allocate(capacity: Self.capacity)
        firstAccents = .allocate(capacity: Self.capacity)
        secondAccents = .allocate(capacity: Self.capacity)
        for list in [firstFrames, secondFrames] { list.initialize(repeating: 0, count: Self.capacity) }
        for list in [firstAccents, secondAccents] { list.initialize(repeating: false, count: Self.capacity) }
    }

    deinit {
        tone.deallocate()
        accent.deallocate()
        firstFrames.deallocate()
        secondFrames.deallocate()
        firstAccents.deallocate()
        secondAccents.deallocate()
    }

    /// From now on the IOProc plays `clicks` (in order; past `capacity`, the later ones are left out). Not from the
    /// IOProc; one caller at a time.
    public func publish(_ clicks: [LiveClickPlanner.Click]) {
        let target = 1 - active.load(ordering: .sequentiallyConsistent)
        // The IOProc may have taken `target` as the active list just before the last swap: wait for it to finish.
        var spins = 0
        while reading.load(ordering: .sequentiallyConsistent) == target, spins < 1000 {
            spins += 1
            usleep(100)
        }
        let count = min(clicks.count, Self.capacity)
        let list = target == 0 ? firstFrames : secondFrames
        let accented = target == 0 ? firstAccents : secondAccents
        for index in 0..<count {
            list[index] = clicks[index].frame
            accented[index] = clicks[index].accent
        }
        if target == 0 {
            firstCount.store(count, ordering: .sequentiallyConsistent)
        } else {
            secondCount.store(count, ordering: .sequentiallyConsistent)
        }
        active.store(target, ordering: .sequentiallyConsistent)
    }

    /// The IOProc: the click of input frames `[start, start + count)`, stereo interleaved, into `out` (written
    /// whole, zeros where no click sounds).
    public func render(from start: Int64, frames count: Int, into out: UnsafeMutablePointer<Float>) {
        out.update(repeating: 0, count: count * 2)
        guard count > 0 else { return }
        var slot = active.load(ordering: .sequentiallyConsistent)
        reading.store(slot, ordering: .sequentiallyConsistent)
        while active.load(ordering: .sequentiallyConsistent) != slot {
            slot = active.load(ordering: .sequentiallyConsistent)
            reading.store(slot, ordering: .sequentiallyConsistent)
        }
        let end = start + Int64(count)
        // The click already sounding: its tail.
        add(from: soundingStart, accent: soundingAccent, start: start, end: end, into: out)
        let list = slot == 0 ? firstFrames : secondFrames
        let accented = slot == 0 ? firstAccents : secondAccents
        let listCount = slot == 0 ? firstCount.load(ordering: .sequentiallyConsistent)
                                  : secondCount.load(ordering: .sequentiallyConsistent)
        // The first click of the block: a binary search, the list is in order.
        var low = 0, high = listCount
        while low < high {
            let middle = (low + high) / 2
            if list[middle] < start { low = middle + 1 } else { high = middle }
        }
        var index = low
        while index < listCount, list[index] < end {
            let first = list[index]
            let isAccent = accented[index]
            index += 1
            if first < soundingStart + Int64(length(soundingAccent)) { continue }
            soundingStart = first
            soundingAccent = isAccent
            add(from: first, accent: isAccent, start: start, end: end, into: out)
        }
        reading.store(-1, ordering: .sequentiallyConsistent)
    }

    @inline(__always)
    private func length(_ isAccent: Bool) -> Int { isAccent ? accentLength : toneLength }

    /// The part of the click starting at `first` that falls in `[start, end)`.
    @inline(__always)
    private func add(from first: Int64, accent isAccent: Bool, start: Int64, end: Int64,
                     into out: UnsafeMutablePointer<Float>) {
        guard first != .min else { return }
        let sound = isAccent ? accent : tone
        let length = Int64(length(isAccent))
        let from = max(first, start), to = min(first + length, end)
        guard from < to else { return }
        for frame in from..<to {
            let sample = sound[Int(frame - first)]
            let offset = Int(frame - start) * 2
            out[offset] += sample
            out[offset + 1] += sample
        }
    }
}
