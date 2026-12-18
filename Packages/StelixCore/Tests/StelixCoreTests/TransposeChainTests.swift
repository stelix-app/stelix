// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

struct TransposeChainTests {
    /// The chain over `drums` and `rest`, in blocks of 512 frames.
    private static func run(_ chain: TransposeChain, drums: [Float], rest: [Float]) -> [Float] {
        let frames = drums.count / 2
        var out = [Float](repeating: 0, count: frames * 2)
        drums.withUnsafeBufferPointer { d in
            rest.withUnsafeBufferPointer { r in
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

    @Test func silentForTheLatencyThenRampsIn() {
        let rate = 48_000.0
        let chain = TransposeChain(shifter: FakeShifter(latency: 300), sampleRate: rate, pitch: PitchShift(tenths: 3000))
        let frames = 6000
        let rest = [Float](repeating: 0.5, count: frames * 2)
        let out = Self.run(chain, drums: [Float](repeating: 0, count: frames * 2), rest: rest)
        let left = stride(from: 0, to: out.count, by: 2).map { out[$0] }
        #expect(left[0..<300].allSatisfy { $0 == 0 })
        #expect(left[310] > 0 && left[310] < 0.1)                       // the 40 ms ramp has just started
        #expect(zip(left, left.dropFirst()).allSatisfy { $0 <= $1 + 1e-7 })
        #expect(abs(left[300 + 1920 + 10] - 0.5) < 1e-6)                // ramp over: full level
    }

    @Test func drumsAndRestStayAligned() {
        let rate = 48_000.0, frames = 10_000
        let click = AudioTestSignals.click(frames: frames, at: 5000, rate: rate)
        let silence = [Float](repeating: 0, count: frames * 2)
        let drumsOnly = Self.run(TransposeChain(shifter: FakeShifter(latency: 300), sampleRate: rate, pitch: PitchShift(tenths: 3000)),
                                 drums: click, rest: silence)
        let restOnly = Self.run(TransposeChain(shifter: FakeShifter(latency: 300), sampleRate: rate, pitch: PitchShift(tenths: 3000)),
                                drums: silence, rest: click)
        #expect(AudioTestSignals.onset(drumsOnly, rate: rate) == AudioTestSignals.onset(restOnly, rate: rate))
        #expect(AudioTestSignals.onset(drumsOnly, rate: rate) == AudioTestSignals.onset(click, rate: rate).map { $0 + 300 })
    }

    private static func appleAlignment(rate: Double, semitones: Int) throws -> Int {
        let frames = Int(rate * 2)
        let click = AudioTestSignals.click(frames: frames, at: Int(rate), rate: rate)
        let silence = [Float](repeating: 0, count: frames * 2)
        let pitch = PitchShift(tenths: semitones * 1000)
        let drumsOnly = Self.run(try TransposeChain(sampleRate: rate, pitch: pitch), drums: click, rest: silence)
        let restOnly = Self.run(try TransposeChain(sampleRate: rate, pitch: pitch), drums: silence, rest: click)
        let d = try #require(AudioTestSignals.onset(drumsOnly, rate: rate))
        let r = try #require(AudioTestSignals.onset(restOnly, rate: rate))
        return abs(d - r)
    }

    @Test(arguments: [3, -5])
    func appleKeepsDrumsAlignedWithin1ms(semitones: Int) throws {
        #expect(try Self.appleAlignment(rate: 48_000, semitones: semitones) <= 48)
    }

    @Test func appleKeepsDrumsAlignedAt24k() throws {
        #expect(try Self.appleAlignment(rate: 24_000, semitones: 3) <= 24)
    }

    @Test func retuneReachesTheShifter() {
        let fake = FakeShifter(latency: 300)
        let chain = TransposeChain(shifter: fake, sampleRate: 48_000, pitch: PitchShift(tenths: 3000))
        chain.setPitch(PitchShift(tenths: 5000))
        chain.setPitch(PitchShift(tenths: 5000))
        #expect(fake.calls == [300, 500])
    }

    @Test func setPitchPassesCents() {
        let fake = FakeShifter(latency: 300)
        let chain = TransposeChain(shifter: fake, sampleRate: 48_000, pitch: .off)
        chain.setPitch(PitchShift(tenths: 3318))
        chain.setPitch(PitchShift(tenths: 3318))
        #expect(fake.calls == [0, 331.8])
    }

    @Test func offsetAloneEnters() {
        #expect(TransposeTransition(from: .off, to: PitchShift(tenths: 320)) == .enter(PitchShift(tenths: 320)))
        #expect(TransposeTransition(from: PitchShift(tenths: 320), to: .off) == .leave)
        #expect(TransposeTransition(from: PitchShift(tenths: 3000), to: PitchShift(tenths: 3320))
                == .retune(PitchShift(tenths: 3320)))
        #expect(TransposeTransition(from: PitchShift(tenths: 320), to: PitchShift(tenths: 320)) == .none)
    }
}

struct TransposeTransitionTests {
    private static func semitones(_ value: Int) -> PitchShift {
        PitchShift(transpose: Transpose(semitones: value), offset: .zero)
    }

    @Test func fromZeroEnters() {
        #expect(TransposeTransition(from: .off, to: Self.semitones(3)) == .enter(Self.semitones(3)))
    }
    @Test func toZeroLeaves() { #expect(TransposeTransition(from: Self.semitones(3), to: .off) == .leave) }
    @Test func betweenValuesRetunes() {
        #expect(TransposeTransition(from: Self.semitones(3), to: Self.semitones(-2)) == .retune(Self.semitones(-2)))
    }
    @Test func sameValueDoesNothing() {
        #expect(TransposeTransition(from: Self.semitones(3), to: Self.semitones(3)) == TransposeTransition.none)
        #expect(TransposeTransition(from: .off, to: .off) == TransposeTransition.none)
    }
    @Test func quickClicksEndOnTheLastValue() {
        var current = PitchShift.off
        var steps: [TransposeTransition] = []
        for value in [1, 0, -1] {
            let next = Self.semitones(value)
            steps.append(TransposeTransition(from: current, to: next))
            current = next
        }
        #expect(steps == [.enter(Self.semitones(1)), .leave, .enter(Self.semitones(-1))])
        #expect(current == Self.semitones(-1))
    }
}
