// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import StelixCore

/// The Studio's player as the output pulls it, without an output.
@Suite(.serialized)
struct StudioRendererTests {
    static let rate = 44_100.0

    private final class Fixture {
        let folder = FileManager.default.temporaryDirectory.appending(path: "StudioRendererTests-\(UUID().uuidString)")
        let renderer: StudioRenderer

        /// Vocals, drums and bass with a hit each at 0.3 s; the click, accented, at 0.3 s too.
        init(hits: [ClickTrack.Hit] = [ClickTrack.Hit(frame: Int(StudioRendererTests.rate * 0.3), accent: true)]) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let frames = Int(StudioRendererTests.rate * 2)
            let snare = AudioTestSignals.snares(at: [0.3], frames: frames, rate: StudioRendererTests.rate)
            var files: [Stem: AVAudioFile] = [:]
            for stem in [Stem.vocals, .drums, .bass, .click] {
                var planar = [Float](repeating: 0, count: frames * 2)
                if stem != .click {
                    for f in 0..<frames {
                        planar[f] = snare[f * 2]
                        planar[frames + f] = snare[f * 2 + 1]
                    }
                }
                let url = folder.appending(path: stem.fileName)
                try StemFiles.writeWAV(planar, frames: frames, sampleRate: StudioRendererTests.rate, to: url)
                files[stem] = try AVAudioFile(forReading: url)
            }
            renderer = try StudioRenderer(files: files, clicks: hits)
        }

        deinit {
            renderer.freeze()
            try? FileManager.default.removeItem(at: folder)
        }

        func solo(_ only: Stem?) {
            for stem in renderer.graph.nodes.keys { renderer.graph.setVolume(only == nil || stem == only ? 1 : 0, of: stem) }
        }

        /// The left channel, in slices of `slice` frames.
        func render(_ frames: Int, slice: Int = 512) -> [Float] {
            let buffer = AVAudioPCMBuffer(pcmFormat: renderer.format, frameCapacity: AVAudioFrameCount(slice))!
            var out: [Float] = []
            while out.count < frames {
                buffer.frameLength = AVAudioFrameCount(slice)
                _ = renderer.render(AVAudioFrameCount(slice), into: buffer.mutableAudioBufferList)
                out.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: slice))
                if out.count % 4096 < slice { Thread.sleep(forTimeInterval: 0.01) }
            }
            return Array(out[..<frames])
        }
    }

    private static func setSpeed(_ percent: Int, _ fixture: Fixture) throws {
        try fixture.renderer.change { $0.setSpeed(Speed(percent: percent)) }
    }

    @Test func frozenItIsSilentAndStill() throws {
        let fixture = try Fixture()
        #expect(fixture.render(2048).allSatisfy { $0 == 0 })
        try fixture.renderer.start(from: 0)
        #expect(fixture.render(Int(Self.rate * 0.4)).contains { abs($0) > 0.1 })
        fixture.renderer.freeze()
        #expect(fixture.render(4096).allSatisfy { $0 == 0 })
    }

    /// Every start, also after others and from a running graph, gives the same samples: nothing of it depends on when
    /// the commands arrive.
    @Test(arguments: [20, 75, 100, 200])
    func everyStartIsTheSame(percent: Int) throws {
        let fixture = try Fixture()
        try Self.setSpeed(percent, fixture)
        let frames = Int(Self.rate * 0.4 / Speed(percent: percent).factor) + fixture.renderer.graph.startDelayFrames
        func play() throws -> [Float] {
            try fixture.renderer.start(from: 0)
            return fixture.render(frames)
        }
        let first = try play()
        #expect(first.contains { abs($0) > 0.1 })
        for _ in 0..<3 {
            _ = fixture.render(1000)
            #expect(try play() == first)
        }
    }

    /// An accented click is the beat and what the accent adds, on two nodes: at any speed they are one sound.
    @Test(arguments: [20, 50, 75, 150])
    func anAccentedClickIsOneSound(percent: Int) throws {
        let fixture = try Fixture()
        fixture.solo(.click)
        try Self.setSpeed(percent, fixture)
        let frames = Int(Self.rate * 0.6 / Speed(percent: percent).factor) + fixture.renderer.graph.startDelayFrames
        for _ in 0..<2 {
            try fixture.renderer.start(from: 0)
            let out = fixture.render(frames)
            let onset = try #require(out.firstIndex { abs($0) > 0.3 })
            var attacks = 1
            var last = onset
            for i in onset..<out.count where abs(out[i]) > 0.1 {
                if i - last > Int(Self.rate * 0.03) { attacks += 1 }
                last = i
            }
            #expect(attacks == 1)
        }
    }

    /// The click is no part of the track: at any speed its sound is the same, sample by sample, only its time changes.
    /// Against the transposed one at 100%, which goes through the same limiter.
    @Test(arguments: [20, 75, 150], [true, false])
    func theClickSoundsTheSameAtAnySpeed(percent: Int, accent: Bool) throws {
        func click(_ percent: Int, _ semitones: Int) throws -> [Float] {
            let fixture = try Fixture(hits: [ClickTrack.Hit(frame: Int(Self.rate * 0.3), accent: accent)])
            fixture.solo(.click)
            try fixture.renderer.change {
                $0.setSpeed(Speed(percent: percent))
                $0.setPitch(PitchShift(transpose: Transpose(semitones: semitones), offset: .zero))
            }
            try fixture.renderer.start(from: 0)
            let out = fixture.render(Int(Self.rate * 0.5 / Speed(percent: percent).factor) + fixture.renderer.graph.startDelayFrames)
            let start = try #require(out.firstIndex { abs($0) > 0.01 })
            return Array(out[start..<min(out.count, start + 4000)])
        }
        let usual = try click(100, 3), slow = try click(percent, 0)
        #expect(usual.count == slow.count)
        let difference = zip(usual, slow).map { abs($0 - $1) }.max() ?? 1
        #expect(difference < 1e-3, "\(difference)")
    }

    /// The stems start together at every speed, also from the second start on.
    @Test(arguments: [20, 50, 75, 150, 200])
    func stemsStartTogether(percent: Int) throws {
        let fixture = try Fixture()
        try Self.setSpeed(percent, fixture)
        let frames = Int(Self.rate * 0.5 / Speed(percent: percent).factor) + fixture.renderer.graph.startDelayFrames
        for _ in 0..<2 {
            var onsets: [Stem: Int] = [:]
            for stem in [Stem.vocals, .drums, .bass] {
                fixture.solo(stem)
                try fixture.renderer.start(from: 0)
                let out = fixture.render(frames)
                onsets[stem] = AudioTestSignals.onset(out.flatMap { [$0, $0] }, rate: Self.rate)
            }
            let drums = try #require(onsets[.drums])
            for stem in [Stem.vocals, .bass] {
                #expect(abs(try #require(onsets[stem]) - drums) <= 1, "\(stem) \(onsets[stem]!), drums \(drums)")
            }
        }
    }

    /// A slice longer than the graph renders at once is rendered in pieces, without a gap.
    @Test func longSlicesAreRenderedInPieces() throws {
        let fixture = try Fixture()
        try fixture.renderer.start(from: 0)
        let short = fixture.render(16_384)
        try fixture.renderer.start(from: 0)
        #expect(fixture.render(16_384, slice: 16_384) == short)
    }

    /// The position counts what has come out, and starts again from the frame given.
    @Test func thePositionIsWhatIsHeard() throws {
        let fixture = try Fixture()
        try Self.setSpeed(50, fixture)
        try fixture.renderer.start(from: 0)
        _ = fixture.render(44_100)
        let heard = try #require(fixture.renderer.heardFrames)
        let expected = (44_100 - fixture.renderer.graph.startDelayFrames) / 2
        #expect(abs(Int(heard) - expected) < 1024, "\(heard), expected \(expected)")
    }

    /// Before the first slice of a start there is no position yet: the node's time is not valid then, and asking the node
    /// with it raises an exception.
    @Test func noPositionBeforeTheFirstSlice() throws {
        let fixture = try Fixture()
        #expect(fixture.renderer.heardFrames == nil)
        for percent in [100, 75] {
            try Self.setSpeed(percent, fixture)
            for _ in 0..<2 {
                try fixture.renderer.start(from: 0)
                #expect((fixture.renderer.heardFrames ?? 0) == 0)
                _ = fixture.render(22_050)
                #expect(try #require(fixture.renderer.heardFrames) > 0)
            }
            fixture.renderer.freeze()
            fixture.renderer.graph.stop()
            #expect((fixture.renderer.heardFrames ?? 0) >= 0)
        }
    }

    /// The output keeps pulling on its own thread while the player starts and freezes.
    @Test func startingAndFreezingWhileTheOutputPulls() throws {
        let fixture = try Fixture()
        let renderer = fixture.renderer
        let stop = Mutex(false)
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let buffer = AVAudioPCMBuffer(pcmFormat: renderer.format, frameCapacity: 512)!
            while !stop.withLock({ $0 }) {
                buffer.frameLength = 512
                _ = renderer.render(512, into: buffer.mutableAudioBufferList)
                usleep(2000)
            }
            done.signal()
        }
        // As the player does: every command is followed at once by a look at the position.
        for i in 0..<40 {
            let speed = Speed(percent: [75, 100, 20, 200, 100, 51][i % 6]), pitch = PitchShift(tenths: [0, 2000, 0, -3000][i % 4])
            if i % 3 == 0 { renderer.freeze(); renderer.graph.stop() }
            if renderer.graph.needsRewire(pitch: pitch, speed: speed) {
                try renderer.change { $0.setSpeed(speed); $0.setPitch(pitch) }
            } else {
                renderer.freeze()
                renderer.graph.setSpeed(speed)
                renderer.graph.setPitch(pitch)
            }
            #expect((renderer.heardFrames ?? 0) >= 0)
            try renderer.start(from: AVAudioFramePosition(i * 1000))
            #expect((renderer.heardFrames ?? 0) < 22_050, "start \(i)")
            usleep(useconds_t(i % 5) * 8_000)
            #expect((renderer.heardFrames ?? 0) < 22_050, "start \(i)")
        }
        stop.withLock { $0 = true }
        #expect(done.wait(timeout: .now() + 5) == .success)
    }
}
