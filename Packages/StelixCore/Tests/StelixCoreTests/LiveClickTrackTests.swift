// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

/// The Live click rendered as the IOProc does it: blocks of frames, the list swapped between them.
struct LiveClickTrackTests {
    static let rate = 48_000.0
    typealias Click = LiveClickPlanner.Click

    /// The left channel of `frames` input frames from `start`, in blocks of `block`; `between(blockStart)` runs
    /// before each block (a publish, as the control queue would).
    static func render(_ track: LiveClickTrack, from start: Int64 = 0, frames: Int, block: Int = 512,
                       between: (Int64) -> Void = { _ in }) -> (left: [Float], right: [Float]) {
        var left: [Float] = [], right: [Float] = []
        var buffer = [Float](repeating: 0, count: block * 2)
        var done = 0
        while done < frames {
            let n = min(block, frames - done)
            between(start + Int64(done))
            buffer.withUnsafeMutableBufferPointer { track.render(from: start + Int64(done), frames: n, into: $0.baseAddress!) }
            for f in 0..<n {
                left.append(buffer[f * 2])
                right.append(buffer[f * 2 + 1])
            }
            done += n
        }
        return (left, right)
    }

    /// The first frame of each click: sound after at least 1000 frames of silence (a click's first sample is
    /// sin 0, so a frame followed by sound counts).
    static func onsets(_ samples: [Float]) -> [Int] {
        var onsets: [Int] = []
        var lastSound = -10_000
        for f in samples.indices where samples[f] != 0 || (f + 1 < samples.count && samples[f + 1] != 0) {
            if f - lastSound > 1000 { onsets.append(f) }
            lastSound = f
        }
        return onsets
    }

    @Test func eachClickSoundsAtItsFrameWithTheStudioSound() {
        let track = LiveClickTrack(sampleRate: Self.rate)
        track.publish([Click(frame: 1000, accent: true), Click(frame: 13_000, accent: false), Click(frame: 25_100, accent: false)])
        let out = Self.render(track, frames: 30_000)
        #expect(Self.onsets(out.left) == [1000, 13_000, 25_100])
        #expect(out.left == out.right)
        let accent = ClickTrack.sound(accent: true, sampleRate: Self.rate)
        let tone = ClickTrack.sound(accent: false, sampleRate: Self.rate)
        #expect(Array(out.left[1000..<(1000 + accent.count)]) == accent)
        // A click across two callbacks (13 000 is inside the block from 12 800) is whole.
        #expect(Array(out.left[13_000..<(13_000 + tone.count)]) == tone)
        #expect(out.left[(13_000 + tone.count)..<25_100].allSatisfy { $0 == 0 })
        #expect(out.left[0..<1000].allSatisfy { $0 == 0 })
    }

    /// A new list without the click sounding (planned again from a later now): its tail still plays; the same click
    /// planned again a few frames off is not played twice.
    @Test func aSwapInTheMiddleOfAClickFinishesIt() {
        let track = LiveClickTrack(sampleRate: Self.rate)
        track.publish([Click(frame: 1000, accent: false), Click(frame: 6000, accent: false)])
        let tone = ClickTrack.sound(accent: false, sampleRate: Self.rate)
        let out = Self.render(track, frames: 10_000, block: 256) { blockStart in
            if blockStart == 1024 { track.publish([Click(frame: 1030, accent: false), Click(frame: 6100, accent: false)]) }
            if blockStart == 1280 { track.publish([Click(frame: 6100, accent: false)]) }
        }
        #expect(Array(out.left[1000..<(1000 + tone.count)]) == tone)
        #expect(Self.onsets(out.left) == [1000, 6100])
    }

    /// A click planned before the block being played is not started halfway; one at the block's first frame is.
    @Test func aClickInThePastIsLeftOut() {
        let track = LiveClickTrack(sampleRate: Self.rate)
        track.publish([Click(frame: 9_900, accent: false), Click(frame: 10_000, accent: true), Click(frame: 20_000, accent: false)])
        let out = Self.render(track, from: 10_000, frames: 15_000)
        #expect(Self.onsets(out.left) == [0, 10_000])
        #expect(Array(out.left[0..<10]) == Array(ClickTrack.sound(accent: true, sampleRate: Self.rate)[0..<10]))
    }

    @Test func anEmptyListIsSilence() {
        let track = LiveClickTrack(sampleRate: Self.rate)
        #expect(Self.render(track, frames: 4000).left.allSatisfy { $0 == 0 })
        track.publish([Click(frame: 100, accent: false)])
        track.publish([])
        #expect(Self.render(track, frames: 4000).left.allSatisfy { $0 == 0 })
    }

    /// Past the capacity the later clicks are left out, the earlier ones play.
    @Test func moreThanTheCapacityKeepsTheFirst() {
        let track = LiveClickTrack(sampleRate: Self.rate)
        track.publish((0..<(LiveClickTrack.capacity + 10)).map { Click(frame: Int64($0) * 4800, accent: false) })
        let onsets = Self.onsets(Self.render(track, frames: (LiveClickTrack.capacity + 10) * 4800).left)
        #expect(onsets.count == LiveClickTrack.capacity)
    }

    // MARK: - A sound of the user's

    /// A loud start and a low steady tail of 300 ms.
    static let long = ClickSound(beat: ClickSample(samples: (0..<Int(0.3 * ClickSample.sampleRate)).map { i in
        let wave = Float(sin(2 * Double.pi * 900 * Double(i) / ClickSample.sampleRate))
        return i < 200 ? wave : wave * 0.1
    }), accent: nil)

    static func starts(_ samples: [Float]) -> [Int] {
        var starts: [Int] = []
        for f in samples.indices where abs(samples[f]) > 0.4 && f - (starts.last ?? -100_000) > 2400 { starts.append(f) }
        return starts
    }

    @Test func aSoundOfTheUsersIsHeard() {
        let track = LiveClickTrack(sampleRate: Self.rate, sound: Self.long)
        track.publish([Click(frame: 1000, accent: true), Click(frame: 25_000, accent: false)])
        let out = Self.render(track, frames: 50_000)
        let sounds = Self.long.sounds(sampleRate: Self.rate)
        #expect(Array(out.left[1000..<(1000 + sounds.accent.count)]) == sounds.accent)
        #expect(Array(out.left[25_000..<(25_000 + sounds.tone.count)]) == sounds.tone)
    }

    /// Clicks closer than their sound lasts: every one starts, the one before fades out under it.
    @Test func aClickClosesTheOneBefore() {
        let track = LiveClickTrack(sampleRate: Self.rate, sound: Self.long)
        let step = 7200
        track.publish((0..<10).map { Click(frame: Int64($0 * step + 500), accent: false) })
        let out = Self.render(track, frames: 10 * step + 20_000)
        let tone = Self.long.sounds(sampleRate: Self.rate).tone
        let fade = Int(ClickTrack.closingSeconds * Self.rate)
        #expect(Self.starts(out.left).count == 10)
        for index in 1..<10 {
            let at = index * step + 500
            // Past the fade the new click is alone; before it, the old one ends under it without a jump.
            #expect(Array(out.left[(at + fade)..<(at + step)]) == Array(tone[fade..<step]))
            #expect(abs(out.left[at - 1] + out.left[at + 1] - 2 * out.left[at]) < 0.2)
        }
        #expect(Array(out.left[(9 * step + 500 + fade)..<(9 * step + 500 + tone.count)]) == Array(tone[fade...]))
    }

    /// The same click planned again a few frames off, in the middle of a long sound, is not played twice; the next
    /// one, a whole beat later, is.
    @Test func aLongClickPlannedAgainIsNotPlayedTwice() {
        let track = LiveClickTrack(sampleRate: Self.rate, sound: Self.long)
        track.publish([Click(frame: 1000, accent: false), Click(frame: 13_000, accent: false)])
        let out = Self.render(track, frames: 40_000, block: 256) { blockStart in
            if blockStart == 1024 { track.publish([Click(frame: 2000, accent: false), Click(frame: 8200, accent: false)]) }
        }
        #expect(Self.starts(out.left).count == 2)
        #expect(abs(Self.starts(out.left)[1] - 8200) < 100)
    }

    /// Another sound while the Live plays: the click sounding ends as it began, the next one has the new sound.
    @Test func anotherSoundIsHeardFromTheNextClick() {
        let track = LiveClickTrack(sampleRate: Self.rate)
        track.publish([Click(frame: 1000, accent: false), Click(frame: 20_000, accent: false), Click(frame: 50_000, accent: false)])
        let own = ClickTrack.sound(accent: false, sampleRate: Self.rate), tone = Self.long.sounds(sampleRate: Self.rate).tone
        let out = Self.render(track, frames: 70_000) { blockStart in
            if blockStart == 1536 { track.setSound(Self.long) }
            if blockStart == 30_208 { track.setSound(.standard) }
        }
        #expect(Array(out.left[1000..<(1000 + own.count)]) == own)
        #expect(Array(out.left[20_000..<(20_000 + tone.count)]) == tone)
        #expect(Array(out.left[50_000..<(50_000 + own.count)]) == own)
    }

    /// Two changes within one sound: the second waits for the bank the sound plays from, and with nothing to wait for
    /// (no IOProc) it goes through.
    @Test func twoChangesWithinASoundGoThrough() {
        let track = LiveClickTrack(sampleRate: Self.rate, sound: Self.long)
        track.publish([Click(frame: 0, accent: false), Click(frame: 30_000, accent: false)])
        _ = Self.render(track, frames: 1000)
        let other = ClickSound(beat: ClickSample(samples: ClickSampleTests.hit(amplitude: 1)), accent: nil)
        track.setSound(other)
        track.setSound(.standard)
        let out = Self.render(track, from: 29_000, frames: 5000)
        let own = ClickTrack.sound(accent: false, sampleRate: Self.rate)
        #expect(Array(out.left[1000..<(1000 + own.count)]) == own)
    }

    // MARK: - In the mixer

    static let tracks = Stem.live + [.click]

    /// The four stems silent and the click in its slot, through the mixer as the Live IOProc does it.
    static func mix(_ track: LiveClickTrack, frames: Int, block: Int = 480, mix: (Int) -> StemMix?) -> [Float] {
        let mixer = StemMixer(stems: tracks, sampleRate: rate)
        mixer.setMaster(1)
        var stems = [Float](repeating: 0, count: tracks.count * block * 2)
        var out = [Float](repeating: 0, count: block * 2)
        var left: [Float] = []
        var done = 0
        while done < frames {
            if let change = mix(done) { mixer.apply(change) }
            let n = min(block, frames - done)
            stems.withUnsafeMutableBufferPointer { s in
                track.render(from: Int64(done), frames: n, into: s.baseAddress! + Stem.live.count * n * 2)
                out.withUnsafeMutableBufferPointer {
                    mixer.render(stemFrames: s.baseAddress!, frames: n, channels: 2, out: $0.baseAddress!, outChannels: 2)
                }
            }
            for f in 0..<n { left.append(out[f * 2]) }
            done += n
        }
        return left
    }

    /// Muting the click: silent within the stems' 15 ms ramp, even in the middle of a click.
    @Test func muteTakesTheClickAwayWithin15ms() {
        let track = LiveClickTrack(sampleRate: Self.rate)
        // A click every 50 ms (each lasts 50 ms), so there is always one sounding.
        track.publish((0..<40).map { Click(frame: Int64($0) * 2400, accent: false) })
        var on = StemMix.allOn(Self.tracks)
        let off: StemMix = {
            var mix = on
            mix.controls[.click]?.enabled = false
            return mix
        }()
        let muteAt = 48_000
        let out = Self.mix(track, frames: 96_000) { frame in
            if frame == 0 { return on }
            return frame == muteAt ? off : nil
        }
        // The master's own 40 ms ramp is over well before the mute.
        #expect(out[20_000..<muteAt].contains { abs($0) > 0.1 })
        let ramp = Int(0.015 * Self.rate)
        #expect(out[(muteAt + ramp)...].allSatisfy { $0 == 0 })
        #expect(out[muteAt..<(muteAt + 10)].contains { $0 != 0 })
        on.controls[.click]?.volume = 0
        #expect(on.effectiveGain(.click) == 0)
    }

    /// Transposed, the click goes with the drums: never through the time pitch, delayed by the same latency.
    @Test func transposedTheClickFollowsTheDrums() {
        let frames = 9600
        let mixer = StemMixer(stems: Self.tracks, sampleRate: Self.rate)
        mixer.apply(StemMix.allOn(Self.tracks))
        var stems = [Float](repeating: 0, count: Self.tracks.count * frames * 2)
        let track = LiveClickTrack(sampleRate: Self.rate)
        track.publish([Click(frame: 4000, accent: false)])
        stems.withUnsafeMutableBufferPointer {
            track.render(from: 0, frames: frames, into: $0.baseAddress! + Stem.live.count * frames * 2)
        }
        var split = [Float](repeating: 0, count: frames * 2)
        var rest = [Float](repeating: 1, count: frames * 2)
        stems.withUnsafeBufferPointer { s in
            split.withUnsafeMutableBufferPointer { sp in
                rest.withUnsafeMutableBufferPointer { r in
                    mixer.renderSplit(stemFrames: s.baseAddress!, frames: frames, channels: 2,
                                      split: sp.baseAddress!, rest: r.baseAddress!)
                }
            }
        }
        #expect(rest.allSatisfy { $0 == 0 })
        #expect(Self.onsets(stride(from: 0, to: split.count, by: 2).map { split[$0] }) == [4000])
        // Through the chain: delayed by the latency, as the drums are (the rest's time pitch has the same latency),
        // and as it was, not transposed.
        func chained(_ drums: [Float]) -> [Float] {
            let chain = TransposeChain(shifter: FakeShifter(latency: 300), sampleRate: Self.rate, pitch: PitchShift(tenths: 3000))
            var out = [Float](repeating: 0, count: frames * 2)
            let silence = [Float](repeating: 0, count: frames * 2)
            drums.withUnsafeBufferPointer { d in
                silence.withUnsafeBufferPointer { r in
                    out.withUnsafeMutableBufferPointer { o in
                        var done = 0
                        while done < frames {
                            let n = min(512, frames - done)
                            chain.process(drums: d.baseAddress! + done * 2, rest: r.baseAddress! + done * 2, frames: n,
                                          into: o.baseAddress! + done * 2)
                            done += n
                        }
                    }
                }
            }
            return out
        }
        let out = chained(split)
        #expect(AudioTestSignals.onset(out, rate: Self.rate) == AudioTestSignals.onset(split, rate: Self.rate).map { $0 + 300 })
        #expect(Array(out[(300 * 2)...]) == Array(split[0..<(split.count - 300 * 2)]))
    }
}
