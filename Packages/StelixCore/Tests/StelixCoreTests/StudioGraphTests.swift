// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AVFoundation
import Foundation
import Testing
@testable import StelixCore

/// The Studio player's graph, rendered by hand (manual rendering) in real-time mode, as the player plays:
/// nothing comes out of the speakers. Offline the time pitch pulls its input ahead and hides its delay.
struct StudioGraphTests {
    static let rate = 44_100.0

    /// A folder with two stems, vocals and drums, 2 s each, and the click if given.
    private final class Fixture {
        let folder = FileManager.default.temporaryDirectory.appending(path: "StudioGraphTests-\(UUID().uuidString)")
        let engine = AVAudioEngine()
        let graph: StudioGraph
        /// Frames per render call: 4096 offline, as small as the output's IO buffer in the real player.
        let slice: Int

        init(vocals: [Float], drums: [Float], click: [Float]? = nil, clicks: [ClickTrack.Hit] = [],
             slice: Int = 4096) throws {
            self.slice = slice
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var files: [Stem: AVAudioFile] = [:]
            for (stem, interleaved) in [(Stem.vocals, vocals), (.drums, drums)] + (click.map { [(Stem.click, $0)] } ?? []) {
                let frames = interleaved.count / 2
                var planar = [Float](repeating: 0, count: frames * 2)
                for f in 0..<frames {
                    planar[f] = interleaved[f * 2]
                    planar[frames + f] = interleaved[f * 2 + 1]
                }
                let url = folder.appending(path: stem.fileName)
                try StemFiles.writeWAV(planar, frames: frames, sampleRate: StudioGraphTests.rate, to: url)
                files[stem] = try AVAudioFile(forReading: url)
            }
            try engine.enableManualRenderingMode(.realtime, format: AVAudioFormat(standardFormatWithSampleRate: StudioGraphTests.rate, channels: 2)!,
                                                 maximumFrameCount: AVAudioFrameCount(slice))
            graph = try StudioGraph(engine: engine, files: files, clicks: clicks)
        }

        deinit {
            engine.stop()
            try? FileManager.default.removeItem(at: folder)
        }

        /// `lead`: frames in the future at which the graph starts, as the real player does (50 ms).
        func start(from frame: AVAudioFramePosition = 0, lead: AVAudioFramePosition = 0) throws {
            if !engine.isRunning { try engine.start() }
            graph.schedule(from: frame)
            graph.play(at: AVAudioTime(sampleTime: engine.manualRenderingSampleTime + lead, atRate: StudioGraphTests.rate))
            // The players read their files on another thread: give them time to fill, as the real output does.
            Thread.sleep(forTimeInterval: 0.3)
        }

        /// `frames` of output, stereo interleaved. The players read ahead about 50 000 frames of their files and
        /// refill on another thread; a render in one go outruns it when the Mac is busy, and the missing frames come
        /// out as silence. A pause every 4096 frames keeps it about nine times faster than the real output, and no more.
        func render(_ frames: Int) throws -> [Float] {
            let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: AVAudioFrameCount(slice))!
            var out: [Float] = []
            var unpaced = 0
            while out.count / 2 < frames {
                if unpaced >= 4096 {
                    Thread.sleep(forTimeInterval: 0.01)
                    unpaced = 0
                }
                let n = AVAudioFrameCount(min(slice, frames - out.count / 2))
                var status = OSStatus(noErr)
                buffer.frameLength = n
                _ = engine.manualRenderingBlock(n, buffer.mutableAudioBufferList, &status)
                let l = buffer.floatChannelData![0], r = buffer.floatChannelData![1]
                for f in 0..<Int(buffer.frameLength) { out.append(l[f]); out.append(r[f]) }
                unpaced += Int(n)
            }
            return out
        }

        func rewire(_ transpose: Transpose) throws {
            engine.stop()
            graph.setPitch(StudioGraphTests.pitch(transpose))
        }

        func rewire(_ transpose: Transpose, _ speed: Speed) throws {
            engine.stop()
            graph.setPitch(StudioGraphTests.pitch(transpose))
            graph.setSpeed(speed)
        }
    }

    static func pitch(_ transpose: Transpose) -> PitchShift { PitchShift(transpose: transpose, offset: .zero) }

    private static func constant(_ value: Float) -> [Float] { [Float](repeating: value, count: Int(rate) * 2 * 2) }

    @Test func offGraphIsTheDirectSum() throws {
        let fixture = try Fixture(vocals: Self.constant(0.1), drums: Self.constant(0.2))
        #expect(fixture.graph.latencyFrames == 0)
        try fixture.start()
        let out = try fixture.render(8192)
        #expect(abs(out[8000 * 2] - 0.3) < 1e-6)
    }

    /// The limiter's lookahead, 2 ms, after the sum; the time pitch's own delay, about 93 ms, before it on
    /// the transposed stems only, and so on the drums too.
    @Test func transposedLatencies() throws {
        let fixture = try Fixture(vocals: Self.constant(0.1), drums: Self.constant(0.2))
        #expect(fixture.graph.drumsDelayFrames == 0)
        try fixture.rewire(Transpose(semitones: 3))
        try fixture.start()
        #expect(fixture.graph.latencyFrames > 0 && fixture.graph.latencyFrames < 441)
        #expect(fixture.graph.drumsDelayFrames > 3000 && fixture.graph.drumsDelayFrames < 5000)
    }

    /// The position comes from the drums, which start `drumsDelayFrames` late, as late as the transposed
    /// stems come out of the time pitch.
    @Test func clockNodeFollowsWhatIsHeard() throws {
        let fixture = try Fixture(vocals: Self.constant(0.1), drums: Self.constant(0.2))
        try fixture.rewire(Transpose(semitones: 3))
        try fixture.start()
        _ = try fixture.render(44_100)
        let node = fixture.graph.clockNode
        let time = try #require(node.lastRenderTime.flatMap { node.playerTime(forNodeTime: $0) })
        let expected = 44_100 - fixture.graph.drumsDelayFrames
        #expect(abs(Int(time.sampleTime) - expected) < 1024, "\(time.sampleTime), expected \(expected)")
    }

    /// At once and with the real player's start 50 ms ahead; in big slices and in slices as small as a real
    /// output's IO buffer: the drums and the transposed stems come out together.
    @Test(arguments: [0, 2205] as [AVAudioFramePosition], [4096, 512, 256])
    func transposedDrumsAlignWithTheRest(lead: AVAudioFramePosition, slice: Int) throws {
        let frames = Int(Self.rate) * 2
        let click = AudioTestSignals.click(frames: frames, at: Int(Self.rate / 2), rate: Self.rate)
        let fixture = try Fixture(vocals: click, drums: click, slice: slice)
        try fixture.rewire(Transpose(semitones: 3))
        var onsets: [Stem: Int] = [:]
        var delays = 0
        for solo in [Stem.vocals, .drums] {
            for (stem, node) in fixture.graph.nodes { node.volume = stem == solo ? 1 : 0 }
            try fixture.start(lead: lead)
            // The time pitch gives its latency only while the engine runs.
            delays = fixture.graph.drumsDelayFrames + fixture.graph.latencyFrames
            onsets[solo] = AudioTestSignals.onset(try fixture.render(Int(Self.rate * 1.5)), rate: Self.rate)
            fixture.engine.stop()
            fixture.engine.reset()
        }
        let vocals = try #require(onsets[.vocals]), drums = try #require(onsets[.drums])
        #expect(abs(vocals - drums) <= 44, "vocals \(vocals), drums \(drums)")
        let expected = (AudioTestSignals.onset(click, rate: Self.rate) ?? 0) + delays + Int(lead)
        #expect(abs(vocals - expected) <= 44, "vocals \(vocals), expected \(expected)")
    }

    @Test func crossingZeroRewiresAndBack() throws {
        let fixture = try Fixture(vocals: Self.constant(0.1), drums: Self.constant(0.2))
        try fixture.rewire(Transpose(semitones: 3))
        try fixture.rewire(.off)
        #expect(fixture.graph.latencyFrames == 0)
        try fixture.start()
        let out = try fixture.render(8192)
        #expect(abs(out[8000 * 2] - 0.3) < 1e-6)
    }

    @Test func seekDoesNotReplayOldAudio() throws {
        let frames = Int(Self.rate) * 2
        // The time pitch holds about 4096 frames: at the seek (1.0 s) it has read the click at 0.97 s and not
        // given it out yet; it must not come out after the seek.
        let click = AudioTestSignals.click(frames: frames, at: Int(Self.rate * 0.97), rate: Self.rate)
        let fixture = try Fixture(vocals: click, drums: [Float](repeating: 0, count: frames * 2))
        try fixture.rewire(Transpose(semitones: 3))
        try fixture.start()
        _ = try fixture.render(Int(Self.rate))
        for node in fixture.graph.nodes.values { node.stop() }
        try fixture.start(from: AVAudioFramePosition(Self.rate * 1.5))
        let after = try fixture.render(fixture.graph.drumsDelayFrames + fixture.graph.latencyFrames + 4096)
        #expect(after.map(abs).max()! < 1e-4)
    }

    // MARK: Speed

    /// The time pitch smears a short sound: its start is checked within 15 ms, or 5 ms of the music when that is more
    /// (below 33%).
    static func speedTolerance(_ speed: Speed) -> Int { Int(rate * max(0.015, 0.005 / speed.factor)) }

    /// Vocals and drums, the same click at 0.5 s of the file, one at a time, in slices as small as a real
    /// output's: they come out together, at the stretched time after the start delay.
    @Test(arguments: [20, 25, 50, 75, 125, 150, 200], [0, 3])
    func drumsAlignWithTheRestAtSpeed(percent: Int, semitones: Int) throws {
        let frames = Int(Self.rate) * 3
        let click = AudioTestSignals.click(frames: frames, at: Int(Self.rate / 2), rate: Self.rate)
        let fixture = try Fixture(vocals: click, drums: click, slice: 512)
        let speed = Speed(percent: percent)
        try fixture.rewire(Transpose(semitones: semitones), speed)
        #expect(fixture.graph.drumsDelayFrames == 0)
        var onsets: [Stem: Int] = [:]
        var delay = 0
        for solo in [Stem.vocals, .drums] {
            for (stem, node) in fixture.graph.nodes { node.volume = stem == solo ? 1 : 0 }
            try fixture.start(lead: 2205)
            delay = fixture.graph.startDelayFrames
            onsets[solo] = AudioTestSignals.onset(try fixture.render(Int(Self.rate * 0.85 / min(1, speed.factor))), rate: Self.rate)
            fixture.engine.stop()
            fixture.engine.reset()
        }
        let vocals = try #require(onsets[.vocals]), drums = try #require(onsets[.drums])
        #expect(abs(vocals - drums) <= 44, "vocals \(vocals), drums \(drums)")
        let clickAt = AudioTestSignals.onset(click, rate: Self.rate) ?? 0
        // The start time is in the nodes' own time, which runs `factor` per output frame: the lead is
        // stretched too.
        let expected = Int((Double(2205 + clickAt) / speed.factor).rounded()) + delay
        #expect(abs(vocals - expected) <= Self.speedTolerance(speed), "vocals \(vocals), expected \(expected)")
    }

    /// The speed never changes the pitch: 440 Hz stays 440 Hz at 75%, and +3 semitones is still 523 Hz.
    @Test(arguments: [(0, 440.0), (3, 523.25)])
    func pitchUnchangedAtSpeed(semitones: Int, hertz: Double) throws {
        let frames = Int(Self.rate) * 3
        var sine = [Float](repeating: 0, count: frames * 2)
        for f in 0..<frames {
            let v = Float(0.3 * sin(2 * Double.pi * 440 * Double(f) / Self.rate))
            sine[f * 2] = v
            sine[f * 2 + 1] = v
        }
        let fixture = try Fixture(vocals: sine, drums: [Float](repeating: 0, count: frames * 2))
        try fixture.rewire(Transpose(semitones: semitones), Speed(percent: 75))
        try fixture.start()
        let out = try fixture.render(Int(Self.rate * 1.5))
        let measured = Self.frequency(Array(out[Int(Self.rate) * 2..<Int(Self.rate * 1.5) * 2]), rate: Self.rate)
        #expect(abs(measured - hertz) < 4, "\(measured) Hz")
    }

    /// The clock counts file frames: after a second of output, about (a second − the start delay) × speed.
    @Test(arguments: [20, 50, 150, 200])
    func clockNodeCountsFileFramesAtSpeed(percent: Int) throws {
        let fixture = try Fixture(vocals: Self.constant(0.1), drums: Self.constant(0.2))
        let speed = Speed(percent: percent)
        try fixture.rewire(.off, speed)
        try fixture.start()
        _ = try fixture.render(44_100)
        let node = fixture.graph.clockNode
        let time = try #require(node.lastRenderTime.flatMap { node.playerTime(forNodeTime: $0) })
        let heard = fixture.graph.heardFrames(clockSampleTime: time.sampleTime)
        let expected = Int((Double(44_100 - fixture.graph.startDelayFrames) * speed.factor).rounded())
        #expect(abs(Int(heard) - expected) < 1024, "\(heard), expected \(expected)")
    }

    /// A seek at 75%: nothing from before it comes out, and a click after it comes at its stretched time.
    @Test func seekAtSpeedStartsAtTheRightFrame() throws {
        let frames = Int(Self.rate) * 3
        var signal = AudioTestSignals.click(frames: frames, at: Int(Self.rate * 0.97), rate: Self.rate)
        let later = AudioTestSignals.click(frames: frames, at: Int(Self.rate * 2), rate: Self.rate)
        for i in signal.indices { signal[i] += later[i] }
        let fixture = try Fixture(vocals: signal, drums: [Float](repeating: 0, count: frames * 2))
        let speed = Speed(percent: 75)
        try fixture.rewire(Transpose(semitones: 3), speed)
        try fixture.start()
        _ = try fixture.render(Int(Self.rate * 1.2))
        for node in fixture.graph.nodes.values { node.stop() }
        try fixture.start(from: AVAudioFramePosition(Self.rate * 1.5))
        let delay = fixture.graph.startDelayFrames
        let after = try fixture.render(delay + Int(Self.rate))
        let quiet = after[0..<(delay + 4096) * 2]
        #expect(quiet.map(abs).max()! < 1e-4)
        let onset = try #require(AudioTestSignals.onset(after, rate: Self.rate))
        let expected = delay + Int((Self.rate * 0.5 / speed.factor).rounded())
        #expect(abs(onset - expected) <= Self.speedTolerance(speed), "\(onset), expected \(expected)")
    }

    @Test func needsRewireOnlyWhenTheShapeChanges() throws {
        let fixture = try Fixture(vocals: Self.constant(0.1), drums: Self.constant(0.2))
        let graph = fixture.graph
        #expect(graph.needsRewire(pitch: Self.pitch(Transpose(semitones: 3)), speed: .normal))
        try fixture.rewire(Transpose(semitones: 3), .normal)
        #expect(!graph.needsRewire(pitch: Self.pitch(Transpose(semitones: 5)), speed: .normal))
        #expect(graph.needsRewire(pitch: Self.pitch(Transpose(semitones: 3)), speed: Speed(percent: 75)))
        try fixture.rewire(Transpose(semitones: 3), Speed(percent: 75))
        #expect(!graph.needsRewire(pitch: .off, speed: Speed(percent: 50)))
        try fixture.rewire(.off, Speed(percent: 50))
        #expect(graph.needsRewire(pitch: .off, speed: .normal))
        #expect(graph.shape == .stretched)
    }

    @Test func offsetAloneIsTransposed() {
        #expect(StudioGraph.Shape(pitch: PitchShift(tenths: 320), speed: .normal) == .transposed)
        #expect(StudioGraph.Shape(pitch: .off, speed: .normal) == .off)
        #expect(StudioGraph.Shape(pitch: PitchShift(tenths: 320), speed: Speed(percent: 75)) == .stretched)
    }

    /// Back to 0 semitones and 100%: the direct sum of 1.0.0 again.
    @Test func backToNormalIsTheDirectSum() throws {
        let fixture = try Fixture(vocals: Self.constant(0.1), drums: Self.constant(0.2))
        try fixture.rewire(Transpose(semitones: 3), Speed(percent: 75))
        try fixture.rewire(.off, .normal)
        #expect(fixture.graph.latencyFrames == 0 && fixture.graph.startDelayFrames == 0)
        try fixture.start()
        let out = try fixture.render(8192)
        #expect(abs(out[8000 * 2] - 0.3) < 1e-6)
    }

    // MARK: The click

    /// Off, the click is one more stem on the main mixer.
    @Test func offGraphSumsTheClick() throws {
        let fixture = try Fixture(vocals: Self.constant(0.1), drums: Self.constant(0.2), click: Self.constant(0.05))
        #expect(fixture.graph.nodes.count == 3)
        try fixture.start()
        let out = try fixture.render(8192)
        #expect(abs(out[8000 * 2] - 0.35) < 1e-6)
    }

    /// The same click at 0.5 s in the drums and in the click track, one at a time: transposed, or at another
    /// speed, the click comes out with the drums, never through the transposing time pitch.
    @Test(arguments: [(100, 3), (20, 0), (50, 0), (75, 3), (150, 3), (200, 3)], [4096, 512])
    func clickComesOutWithTheDrums(shape: (percent: Int, semitones: Int), slice: Int) throws {
        let frames = Int(Self.rate) * 3
        let click = AudioTestSignals.click(frames: frames, at: Int(Self.rate / 2), rate: Self.rate)
        let fixture = try Fixture(vocals: click, drums: click, click: click, slice: slice)
        try fixture.rewire(Transpose(semitones: shape.semitones), Speed(percent: shape.percent))
        var onsets: [Stem: Int] = [:]
        for solo in [Stem.vocals, .drums, .click] {
            for (stem, node) in fixture.graph.nodes { node.volume = stem == solo ? 1 : 0 }
            try fixture.start(lead: 2205)
            onsets[solo] = AudioTestSignals.onset(try fixture.render(Int(Self.rate * 0.85 / min(1, Speed(percent: shape.percent).factor))), rate: Self.rate)
            fixture.engine.stop()
            fixture.engine.reset()
        }
        let drums = try #require(onsets[.drums]), clickAt = try #require(onsets[.click]), vocals = try #require(onsets[.vocals])
        #expect(abs(clickAt - drums) <= 44, "click \(clickAt), drums \(drums)")
        #expect(abs(clickAt - vocals) <= 44, "click \(clickAt), vocals \(vocals)")
    }

    /// Transposed by 3 semitones, at 100% and 75%: a 440 Hz click track stays 440 Hz.
    @Test(arguments: [100, 75])
    func clickIsNeverTransposed(percent: Int) throws {
        let frames = Int(Self.rate) * 3
        var sine = [Float](repeating: 0, count: frames * 2)
        for f in 0..<frames {
            let v = Float(0.3 * sin(2 * Double.pi * 440 * Double(f) / Self.rate))
            sine[f * 2] = v
            sine[f * 2 + 1] = v
        }
        let silence = [Float](repeating: 0, count: frames * 2)
        let fixture = try Fixture(vocals: silence, drums: silence, click: sine)
        try fixture.rewire(Transpose(semitones: 3), Speed(percent: percent))
        try fixture.start()
        let out = try fixture.render(Int(Self.rate * 1.5))
        let measured = Self.frequency(Array(out[Int(Self.rate) * 2..<Int(Self.rate * 1.5) * 2]), rate: Self.rate)
        #expect(abs(measured - 440) < 4, "\(measured) Hz")
    }

    /// A click track made by `ClickTrack` on one beat at 0.5 s, interleaved, and its hits.
    private static func clickTrack(frames: Int) -> (interleaved: [Float], hits: [ClickTrack.Hit]) {
        let planar = ClickTrack.render(beats: [0.5], bars: nil, frames: frames, sampleRate: rate)
        var interleaved = [Float](repeating: 0, count: frames * 2)
        for f in 0..<frames {
            interleaved[f * 2] = planar[f]
            interleaved[f * 2 + 1] = planar[frames + f]
        }
        return (interleaved, ClickTrack.hits(beats: [0.5], bars: nil, sampleRate: rate))
    }

    /// A drum hit at 0.5 s, like a snare: white noise decaying in 40 ms, interleaved.
    private static func snare(frames: Int) -> [Float] {
        var out = [Float](repeating: 0, count: frames * 2)
        var seed: UInt32 = 7
        let start = Int(rate / 2)
        for i in 0..<Int(rate * 0.2) where start + i < frames {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Float(seed >> 8) / Float(1 << 24) * 2 - 1
            let v = 0.8 * noise * Float(exp(-Double(i) / rate / 0.04))
            out[(start + i) * 2] = v
            out[(start + i) * 2 + 1] = v
        }
        return out
    }

    /// The output frame of the loudest sample: where a click is heard, also when the time pitch smears it.
    private static func peakFrame(_ interleaved: [Float]) -> Int {
        var best = 0
        for f in 0..<(interleaved.count / 2) where abs(interleaved[f * 2]) > abs(interleaved[best * 2]) { best = f }
        return best
    }

    /// At another speed the click plays its own clicks as they are (through the time
    /// pitch they would be smeared) and still starts with a drum hit (decaying noise, like a snare) that goes through
    /// the time pitch, within 3 ms (measured: 2.3 ms at most, at 150%; a pure sine through the time
    /// pitch smears over 17 ms at 50% and is no measure of a drum).
    @Test(arguments: [50, 75, 100, 125, 150], [0, 3])
    func clicksComeOutWithTheDrums(percent: Int, semitones: Int) throws {
        let frames = Int(Self.rate) * 3
        let track = Self.clickTrack(frames: frames)
        let fixture = try Fixture(vocals: [Float](repeating: 0, count: frames * 2), drums: Self.snare(frames: frames),
                                  click: track.interleaved, clicks: track.hits, slice: 512)
        try fixture.rewire(Transpose(semitones: semitones), Speed(percent: percent))
        var heard: [Stem: (onset: Int, peak: Int)] = [:]
        for solo in [Stem.drums, .click] {
            for (stem, node) in fixture.graph.nodes { node.volume = stem == solo ? 1 : 0 }
            try fixture.start()
            let out = try fixture.render(Int(Self.rate / min(1, Speed(percent: percent).factor)))
            heard[solo] = (try #require(AudioTestSignals.onset(out, rate: Self.rate)), Self.peakFrame(out))
            fixture.engine.stop()
            fixture.engine.reset()
        }
        let drums = try #require(heard[.drums]), click = try #require(heard[.click])
        #expect(abs(click.onset - drums.onset) <= 132, "click \(click.onset), drums \(drums.onset)")
    }

    /// Over the whole range the time pitch places every hit a little differently (up to about 10 ms of output at 20%),
    /// so no single hit can be exact: the click is in time with the drums on average, within 5 ms, or
    /// 3 ms of the music when that is more (below 60%). Three hits, inside
    /// what the players read ahead of their files; a longer render would outrun them (`Fixture.render`).
    @Test(.serialized, arguments: [20, 25, 30, 38, 60, 90, 110, 150, 200])
    func clicksComeOutWithTheDrumsOnAverage(percent: Int) throws {
        let beats = [0.3, 0.65, 1.0]
        let frames = Int(Self.rate * 1.1)
        let planar = ClickTrack.render(beats: beats, bars: nil, frames: frames, sampleRate: Self.rate)
        var click = [Float](repeating: 0, count: frames * 2)
        for f in 0..<frames {
            click[f * 2] = planar[f]
            click[f * 2 + 1] = planar[frames + f]
        }
        let fixture = try Fixture(vocals: [Float](repeating: 0, count: frames * 2),
                                  drums: AudioTestSignals.snares(at: beats, frames: frames, rate: Self.rate), click: click,
                                  clicks: ClickTrack.hits(beats: beats, bars: nil, sampleRate: Self.rate), slice: 512)
        let speed = Speed(percent: percent)
        try fixture.rewire(.off, speed)
        var heard: [Stem: [Int]] = [:]
        for solo in [Stem.drums, .click] {
            for (stem, node) in fixture.graph.nodes { node.volume = stem == solo ? 1 : 0 }
            try fixture.start()
            let out = try fixture.render(Int(Double(frames) / speed.factor) + fixture.graph.startDelayFrames)
            heard[solo] = AudioTestSignals.onsets(out, at: beats.map { $0 / speed.factor }, after: fixture.graph.startDelayFrames,
                                                  window: 0.17 / speed.factor, rate: Self.rate)
            fixture.engine.stop()
            fixture.engine.reset()
        }
        let drums = try #require(heard[.drums]), clicks = try #require(heard[.click])
        #expect(drums.count == beats.count && clicks.count == beats.count)
        let late = zip(clicks, drums).map { $0 - $1 }.reduce(0, +) / beats.count
        #expect(abs(late) <= Int(Self.rate * max(0.005, 0.003 / speed.factor)), "click \(late) frames after the drums")
    }

    /// Another meter: the node plays the new clicks from the next scheduling, the file no more.
    @Test(arguments: [100, 75])
    func newClicksAreHeardAtTheNextScheduling(percent: Int) throws {
        let frames = Int(Self.rate) * 3
        let track = Self.clickTrack(frames: frames)
        let silence = [Float](repeating: 0, count: frames * 2)
        let fixture = try Fixture(vocals: silence, drums: silence, click: track.interleaved, clicks: track.hits, slice: 512)
        try fixture.rewire(.off, Speed(percent: percent))
        fixture.graph.setClicks([ClickTrack.Hit(frame: Int(Self.rate * 0.25), accent: true)])
        try fixture.start()
        let out = try fixture.render(Int(Self.rate * 1.5))
        let onset = try #require(AudioTestSignals.onset(out, rate: Self.rate))
        let expected = Int((Self.rate * 0.25 / Speed(percent: percent).factor).rounded()) + fixture.graph.startDelayFrames
        #expect(abs(onset - expected) <= Self.speedTolerance(Speed(percent: percent)), "\(onset), expected \(expected)")
        // Nothing at the old click, 0.5 s of the file.
        let old = Int((Self.rate * 0.5 / Speed(percent: percent).factor).rounded()) + fixture.graph.startDelayFrames
        #expect(out[(old + 200) * 2..<(old + 2000) * 2].map(abs).max()! < 1e-4)
    }

    /// Muted between two clicks, the click is silent from the next one on (before, after the mute one more
    /// click was heard, measured with the microphone 200–300 ms after the mute had reached the engine).
    @Test(arguments: [100, 75])
    func muteSilencesTheNextClick(percent: Int) throws {
        let frames = Int(Self.rate) * 3
        let beats = [0.25, 0.75, 1.25]
        let planar = ClickTrack.render(beats: beats, bars: nil, frames: frames, sampleRate: Self.rate)
        var click = [Float](repeating: 0, count: frames * 2)
        for f in 0..<frames {
            click[f * 2] = planar[f]
            click[f * 2 + 1] = planar[frames + f]
        }
        let silence = [Float](repeating: 0, count: frames * 2)
        let fixture = try Fixture(vocals: silence, drums: silence, click: click,
                                  clicks: ClickTrack.hits(beats: beats, bars: nil, sampleRate: Self.rate), slice: 512)
        try fixture.rewire(.off, Speed(percent: percent))
        try fixture.start()
        let factor = Speed(percent: percent).factor
        let before = try fixture.render(Int(Self.rate * 0.5 / factor) + fixture.graph.startDelayFrames)
        #expect(before.map(abs).max()! > 0.5, "the first click")
        fixture.graph.nodes[.click]?.volume = 0
        let after = try fixture.render(Int(Self.rate * 1.0 / factor))
        #expect(after.map(abs).max()! < 1e-4, "\(after.map(abs).max()!) after the mute")
    }

    /// Three clicks, at 0.25, 0.75 and 1.25 s, the first and the last accented.
    private static func accentedFixture(percent: Int) throws -> (Fixture, [ClickTrack.Hit]) {
        let frames = Int(rate) * 3
        let hits = [(0.25, true), (0.75, false), (1.25, true)].map { ClickTrack.Hit(frame: Int(rate * $0.0), accent: $0.1) }
        let click = ClickTrack.render(hits, frames: frames, sampleRate: rate)
        var interleaved = [Float](repeating: 0, count: frames * 2)
        for f in 0..<frames {
            interleaved[f * 2] = click[f]
            interleaved[f * 2 + 1] = click[frames + f]
        }
        let fixture = try Fixture(vocals: [Float](repeating: 0, count: frames * 2),
                                  drums: [Float](repeating: 0, count: frames * 2),
                                  click: interleaved, clicks: hits, slice: 512)
        try fixture.rewire(.off, Speed(percent: percent))
        return (fixture, hits)
    }

    /// The largest difference between two renders, over the frames of the first.
    private static func difference(_ a: some Collection<Float>, _ b: some Collection<Float>) -> Float {
        zip(a, b).map { abs($0 - $1) }.max() ?? 0
    }

    /// An accented click is the accent's sound, as in the file.
    @Test func anAccentedClickSoundsAsInTheFile() throws {
        let (fixture, hits) = try Self.accentedFixture(percent: 100)
        try fixture.start()
        let out = try fixture.render(Int(Self.rate * 1.5))
        let file = ClickTrack.render(hits, frames: Int(Self.rate * 1.5), sampleRate: Self.rate)
        #expect(Self.difference(stride(from: 0, to: out.count, by: 2).map { out[$0] }, file) < 1e-4)
    }

    /// The accent turned off playing, the first beats are like the others from the next one on, and back on they are
    /// whole: nothing is scheduled again.
    @Test(arguments: [100, 75])
    func theAccentTurnsOffWithoutARestart(percent: Int) throws {
        let factor = Speed(percent: percent).factor
        func render(accented: [Bool]) throws -> [Float] {
            let (fixture, hits) = try Self.accentedFixture(percent: percent)
            fixture.graph.setClicks(hits, accented: accented[0])
            try fixture.start()
            var out = try fixture.render(Int(Self.rate * 1.0 / factor) + fixture.graph.startDelayFrames)
            if accented[1] != accented[0] { #expect(!fixture.graph.setClicks(hits, accented: accented[1])) }
            out += try fixture.render(Int(Self.rate * 0.6 / factor))
            return out
        }
        let on = try render(accented: [true, true]), off = try render(accented: [false, false])
        let turnedOff = try render(accented: [true, false]), turnedOn = try render(accented: [false, true])
        let change = on.count / 2 - Int(Self.rate * 0.6 / factor)
        #expect(Self.difference(on, off) > 0.1)
        #expect(Self.difference(turnedOff[..<(change * 2)], on[..<(change * 2)]) < 1e-4)
        #expect(Self.difference(turnedOff[(change * 2)...], off[(change * 2)...]) < 1e-4)
        #expect(Self.difference(turnedOn[..<(change * 2)], off[..<(change * 2)]) < 1e-4)
        #expect(Self.difference(turnedOn[(change * 2)...], on[(change * 2)...]) < 1e-4)
    }

    /// Off, the accent stays off when the graph is rewired for another speed or the transpose.
    @Test(arguments: [(75, 0), (100, 3)])
    func theAccentStaysOffWhenRewired(shape: (percent: Int, semitones: Int)) throws {
        func render(_ accented: Bool, before: Bool) throws -> [Float] {
            let (fixture, hits) = try Self.accentedFixture(percent: 100)
            if before { fixture.graph.setClicks(hits, accented: accented) }
            try fixture.rewire(Transpose(semitones: shape.semitones), Speed(percent: shape.percent))
            if !before { fixture.graph.setClicks(hits, accented: accented) }
            try fixture.start()
            return try fixture.render(Int(Self.rate * 1.0))
        }
        let before = try render(false, before: true)
        #expect(Self.difference(before, try render(false, before: false)) < 1e-4)
        #expect(Self.difference(before, try render(true, before: true)) > 0.1)
    }

    /// Turned off or on in the middle of an accented click, wherever its wave is: no sample jumps more than the click
    /// itself does.
    @Test(arguments: [true, false], [100, 350, 400, 500])
    func theAccentTurnsInTheMiddleOfAClickWithoutAJump(_ from: Bool, frame: Int) throws {
        func render(_ changes: Bool, accented: Bool) throws -> [Float] {
            let (fixture, hits) = try Self.accentedFixture(percent: 100)
            fixture.graph.setClicks(hits, accented: accented)
            try fixture.start()
            var out = try fixture.render(Int(Self.rate * 0.25) + frame)
            if changes { fixture.graph.setClicks(hits, accented: !accented) }
            out += try fixture.render(4096)
            return stride(from: 0, to: out.count, by: 2).map { out[$0] }
        }
        func jump(_ out: [Float]) -> Float { zip(out, out.dropFirst()).map { abs($1 - $0) }.max() ?? 0 }
        let alone = max(jump(try render(false, accented: true)), jump(try render(false, accented: false)))
        let turned = try render(true, accented: from)
        #expect(jump(turned) <= alone * 1.05, "\(jump(turned)) against \(alone)")
    }

    /// Other clicks are to be scheduled again; the same ones, or only the accent, are not.
    @Test func onlyOtherClicksAreScheduledAgain() throws {
        let (fixture, hits) = try Self.accentedFixture(percent: 100)
        #expect(!fixture.graph.setClicks(hits, accented: true))
        #expect(!fixture.graph.setClicks(hits, accented: false))
        #expect(fixture.graph.setClicks([hits[0]], accented: false))
        #expect(!fixture.graph.setClicks([], accented: false))
    }

    /// Muted, or stopped, an accented click is silent as any other.
    @Test(arguments: [true, false])
    func anAccentedClickIsSilentMutedOrStopped(_ mute: Bool) throws {
        let (fixture, _) = try Self.accentedFixture(percent: 100)
        try fixture.start()
        #expect(try fixture.render(Int(Self.rate * 1.0)).map(abs).max()! > 0.5)
        if mute { fixture.graph.setVolume(0, of: .click) } else { fixture.graph.stop() }
        #expect(try fixture.render(Int(Self.rate * 0.5)).map(abs).max()! < 1e-4)
    }

    /// The click at half volume: the accent too.
    @Test func theAccentFollowsTheVolume() throws {
        let (fixture, hits) = try Self.accentedFixture(percent: 100)
        fixture.graph.setVolume(0.5, of: .click)
        try fixture.start()
        let out = try fixture.render(Int(Self.rate * 1.5))
        let file = ClickTrack.render(hits, frames: Int(Self.rate * 1.5), sampleRate: Self.rate).map { $0 * 0.5 }
        #expect(Self.difference(stride(from: 0, to: out.count, by: 2).map { out[$0] }, file) < 1e-4)
    }

    /// At 75% the click keeps its pitch and its sharpness: the same frequency as at 100%, and silent again as
    /// soon after its start as at 100%.
    @Test func clicksAtSpeedKeepTheirSound() throws {
        let frames = Int(Self.rate) * 3
        let track = Self.clickTrack(frames: frames)
        let silence = [Float](repeating: 0, count: frames * 2)
        var shapes: [Int: (frequency: Double, length: Int)] = [:]
        for percent in [100, 75] {
            let fixture = try Fixture(vocals: silence, drums: silence, click: track.interleaved, clicks: track.hits, slice: 512)
            try fixture.rewire(.off, Speed(percent: percent))
            fixture.graph.nodes[.click]?.volume = 1
            try fixture.start()
            let out = try fixture.render(Int(Self.rate * 1.5))
            let start = try #require(AudioTestSignals.onset(out, rate: Self.rate))
            let window = Array(out[start * 2..<(start + Int(Self.rate * 0.02)) * 2])
            let loud = (start..<(out.count / 2)).filter { abs(out[$0 * 2]) > 0.01 }
            shapes[percent] = (Self.frequency(window, rate: Self.rate), (loud.last ?? start) - start)
            fixture.engine.stop()
        }
        let normal = try #require(shapes[100]), slow = try #require(shapes[75])
        #expect(abs(slow.frequency - normal.frequency) < 30, "\(slow.frequency) Hz against \(normal.frequency)")
        #expect(abs(slow.length - normal.length) < Int(Self.rate * 0.005), "\(slow.length) frames against \(normal.length)")
    }

    // MARK: A sound of the user's

    /// A loud start and a low steady tail of 300 ms: the starts can be counted under the tails.
    private static func longSound(accent: ClickSample? = nil) -> ClickSound {
        let attack = Int(0.004 * rate)
        return ClickSound(beat: ClickSample(samples: (0..<Int(0.3 * rate)).map { i in
            let wave = Float(sin(2 * Double.pi * 900 * Double(i) / rate))
            return i < attack ? wave : wave * 0.1
        }), accent: accent)
    }

    /// Clicks 150 ms apart (400 BPM), one in four accented.
    private static func fastFixture(percent: Int) throws -> (Fixture, [ClickTrack.Hit]) {
        let frames = Int(rate) * 3
        let hits = (0..<16).map { ClickTrack.Hit(frame: Int(rate * 0.15) * $0 + 1000, accent: $0 % 4 == 0) }
        let silence = [Float](repeating: 0, count: frames * 2)
        let fixture = try Fixture(vocals: silence, drums: silence, click: silence, clicks: hits, slice: 512)
        try fixture.rewire(.off, Speed(percent: percent))
        return (fixture, hits)
    }

    private static func left(_ interleaved: [Float]) -> [Float] { stride(from: 0, to: interleaved.count, by: 2).map { interleaved[$0] } }

    /// Long sounds close to each other: the player gives what the saved file has.
    @Test(arguments: [true, false])
    func aLongSoundSoundsAsInTheFile(accentFile: Bool) throws {
        let (fixture, hits) = try Self.fastFixture(percent: 100)
        let sound = Self.longSound(accent: accentFile ? ClickSample(samples: ClickSampleTests.hit(amplitude: 1)) : nil)
        #expect(fixture.graph.setClickSound(sound))
        try fixture.start()
        let out = try fixture.render(Int(Self.rate * 2))
        let file = ClickTrack.render(hits, frames: Int(Self.rate * 2), sampleRate: Self.rate, sound: sound)
        #expect(Self.difference(Self.left(out), file) < 1e-4)
        #expect(out.map(abs).max()! > 0.8)
    }

    /// At another speed too, every click starts.
    @Test(arguments: [20, 50, 75, 150, 200])
    func everyLongClickStartsAtSpeed(percent: Int) throws {
        let (fixture, hits) = try Self.fastFixture(percent: percent)
        fixture.graph.setClickSound(Self.longSound())
        try fixture.start()
        let factor = Speed(percent: percent).factor
        let out = Self.left(try fixture.render(Int(Self.rate * 2.4 / factor) + fixture.graph.startDelayFrames))
        var starts: [Int] = []
        for f in out.indices where abs(out[f]) > 0.4 && f - (starts.last ?? -100_000) > Int(Self.rate * 0.05) { starts.append(f) }
        #expect(starts.count == hits.count, "\(starts.count)")
        for (a, b) in zip(starts, starts.dropFirst()) {
            #expect(abs(Double(b - a) - Self.rate * 0.15 / factor) < Self.rate * 0.003)
        }
    }

    /// With the accent off the first beats are like the others, whatever the accent's sound.
    @Test func theAccentOffIsTheBeatsSound() throws {
        let (fixture, hits) = try Self.fastFixture(percent: 100)
        let sound = Self.longSound(accent: ClickSample(samples: ClickSampleTests.hit(amplitude: 1)))
        fixture.graph.setClickSound(sound)
        fixture.graph.setClicks(hits, accented: false)
        try fixture.start()
        let out = try fixture.render(Int(Self.rate * 2))
        let plain = hits.map { ClickTrack.Hit(frame: $0.frame, accent: false) }
        let file = ClickTrack.render(plain, frames: Int(Self.rate * 2), sampleRate: Self.rate, sound: sound)
        #expect(Self.difference(Self.left(out), file) < 1e-4)
    }

    /// Another sound is scheduled again; the same one is not. Back to Stelix's own, it is as it was.
    @Test func onlyAnotherSoundIsScheduledAgain() throws {
        let (fixture, hits) = try Self.fastFixture(percent: 100)
        #expect(!fixture.graph.setClickSound(.standard))
        #expect(fixture.graph.setClickSound(Self.longSound()))
        #expect(!fixture.graph.setClickSound(Self.longSound()))
        try fixture.start()
        _ = try fixture.render(4096)
        #expect(fixture.graph.setClickSound(.standard))
        try fixture.start()
        let out = try fixture.render(Int(Self.rate))
        #expect(Self.difference(Self.left(out), ClickTrack.render(hits, frames: Int(Self.rate), sampleRate: Self.rate)) < 1e-4)
    }

    /// Without beats there are no clicks to schedule: the sound waits.
    @Test func withoutClicksNothingIsScheduledAgain() throws {
        let silence = [Float](repeating: 0, count: Int(Self.rate) * 2)
        let fixture = try Fixture(vocals: silence, drums: silence)
        #expect(!fixture.graph.setClickSound(Self.longSound()))
    }

    /// From the zero crossings going up, between the first and the last.
    private static func frequency(_ interleaved: [Float], rate: Double) -> Double {
        var crossings: [Int] = []
        for f in 1..<(interleaved.count / 2) where interleaved[(f - 1) * 2] < 0 && interleaved[f * 2] >= 0 {
            crossings.append(f)
        }
        guard let first = crossings.first, let last = crossings.last, crossings.count > 1 else { return 0 }
        return Double(crossings.count - 1) * rate / Double(last - first)
    }
}
