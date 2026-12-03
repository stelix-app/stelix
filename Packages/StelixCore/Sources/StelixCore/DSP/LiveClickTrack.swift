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
/// lasts longer than a callback). A click starting within `sameClickSeconds` of it is the same click planned again,
/// and is left out; a later one closes it, with a short fade.
///
/// The sounds are in two banks as well: `setSound` fills the one no click sounds from, and the next click takes it.
public final class LiveClickTrack: @unchecked Sendable {
    public static let capacity = 256

    static let sameClickSeconds = ClickTrack.lengthSeconds

    /// Four sounds of at most `soundCapacity` frames: the beat's and the accent's of each bank (`bank * 2 + accent`).
    private let sounds: UnsafeMutablePointer<Float>
    private let lengths: UnsafeMutablePointer<Int>
    private let soundCapacity: Int
    private let sampleRate: Double
    private let sameClickFrames: Int64
    private let closingFrames: Int64
    /// The bank of the next click.
    private let bank = Atomic<Int>(0)
    /// The banks the IOProc plays from or may be about to, one bit each.
    private let banksInUse = Atomic<Int>(0)
    /// The control queue's: what `bank` holds.
    private var sound: ClickSound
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

    // The IOProc's own: the click sounding (its first frame, its sound) and the one it closed, from its start on.
    private var soundingStart: Int64 = .min
    private var soundingSound = 0
    private var closingStart: Int64 = .min
    private var closingSound = 0

    public init(sampleRate: Double, sound: ClickSound = .standard) {
        self.sampleRate = sampleRate
        self.sound = sound
        sameClickFrames = Int64((Self.sameClickSeconds * sampleRate).rounded())
        closingFrames = max(1, Int64((ClickTrack.closingSeconds * sampleRate).rounded()))
        soundCapacity = Int((max(ClickSample.maxSeconds, ClickTrack.lengthSeconds) * sampleRate).rounded(.up)) + 1
        sounds = .allocate(capacity: soundCapacity * 4)
        sounds.initialize(repeating: 0, count: soundCapacity * 4)
        lengths = .allocate(capacity: 4)
        lengths.initialize(repeating: 0, count: 4)
        firstFrames = .allocate(capacity: Self.capacity)
        secondFrames = .allocate(capacity: Self.capacity)
        firstAccents = .allocate(capacity: Self.capacity)
        secondAccents = .allocate(capacity: Self.capacity)
        for list in [firstFrames, secondFrames] { list.initialize(repeating: 0, count: Self.capacity) }
        for list in [firstAccents, secondAccents] { list.initialize(repeating: false, count: Self.capacity) }
        fill(bank: 0, with: sound)
    }

    deinit {
        sounds.deallocate()
        lengths.deallocate()
        firstFrames.deallocate()
        secondFrames.deallocate()
        firstAccents.deallocate()
        secondAccents.deallocate()
    }

    /// From the next click the IOProc plays `sound`. Not from the IOProc; one caller at a time, the one of `publish`. A
    /// second change while a click of the sound before the last one is still heard waits for its end; without an
    /// IOProc running to end it, no longer than a sound lasts.
    public func setSound(_ sound: ClickSound) {
        guard sound != self.sound else { return }
        self.sound = sound
        let target = 1 - bank.load(ordering: .sequentiallyConsistent)
        var waits = 0
        while banksInUse.load(ordering: .sequentiallyConsistent) & (1 << target) != 0,
              waits < Int(ClickSample.maxSeconds * 1000) + 50 {
            waits += 1
            usleep(1000)
        }
        fill(bank: target, with: sound)
        bank.store(target, ordering: .sequentiallyConsistent)
    }

    private func fill(bank: Int, with sound: ClickSound) {
        let made = sound.sounds(sampleRate: sampleRate)
        for (index, samples) in [made.tone, made.accent].enumerated() {
            let count = min(samples.count, soundCapacity)
            samples.withUnsafeBufferPointer {
                guard let base = $0.baseAddress else { return }
                (sounds + (bank * 2 + index) * soundCapacity).update(from: base, count: count)
            }
            lengths[bank * 2 + index] = count
        }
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
        var bank = self.bank.load(ordering: .sequentiallyConsistent)
        banksInUse.store(banksSounding(at: start) | 1 << bank, ordering: .sequentiallyConsistent)
        while self.bank.load(ordering: .sequentiallyConsistent) != bank {
            bank = self.bank.load(ordering: .sequentiallyConsistent)
            banksInUse.store(banksSounding(at: start) | 1 << bank, ordering: .sequentiallyConsistent)
        }
        let end = start + Int64(count)
        // Up to where the frames are written.
        var done = start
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
            if first < soundingStart + sameClickFrames { continue }
            add(from: done, to: first, blockStart: start, into: out)
            done = first
            closingStart = soundingStart
            closingSound = soundingSound
            soundingStart = first
            soundingSound = bank * 2 + (isAccent ? 1 : 0)
        }
        add(from: done, to: end, blockStart: start, into: out)
        banksInUse.store(banksSounding(at: end), ordering: .sequentiallyConsistent)
        reading.store(-1, ordering: .sequentiallyConsistent)
    }

    /// The banks of the clicks that still sound at `frame`.
    @inline(__always)
    private func banksSounding(at frame: Int64) -> Int {
        var banks = 0
        if soundingStart != .min, soundingStart + Int64(lengths[soundingSound]) > frame { banks |= 1 << (soundingSound / 2) }
        if closingStart != .min, soundingStart + closingFrames > frame { banks |= 1 << (closingSound / 2) }
        return banks
    }

    /// What sounds in the frames `[from, to)`: the click sounding and the fade of the one it closed.
    @inline(__always)
    private func add(from: Int64, to: Int64, blockStart: Int64, into out: UnsafeMutablePointer<Float>) {
        guard soundingStart != .min else { return }
        let sound = sounds + soundingSound * soundCapacity
        let last = min(to, soundingStart + Int64(lengths[soundingSound]))
        var frame = max(from, soundingStart)
        while frame < last {
            write(sound[Int(frame - soundingStart)], at: Int(frame - blockStart), into: out)
            frame += 1
        }
        guard closingStart != .min else { return }
        let closing = sounds + closingSound * soundCapacity
        let closed = min(to, soundingStart + closingFrames, closingStart + Int64(lengths[closingSound]))
        frame = max(from, soundingStart)
        while frame < closed {
            let gain = 1 - Float(frame - soundingStart) / Float(closingFrames)
            write(closing[Int(frame - closingStart)] * gain, at: Int(frame - blockStart), into: out)
            frame += 1
        }
    }

    @inline(__always)
    private func write(_ sample: Float, at frame: Int, into out: UnsafeMutablePointer<Float>) {
        out[frame * 2] += sample
        out[frame * 2 + 1] += sample
    }
}
