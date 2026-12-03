// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AudioToolbox
import AVFoundation

/// The Studio player's nodes and connections, apart from its clock, fades and outputs (`StudioPlayer`
/// in the engine), so they can be rendered offline in the tests.
///
/// Three shapes (`Shape`):
/// - off, 0 semitones at 100%: every stem goes to the main mixer, as in 1.0.0;
/// - transposed at 100%: every stem but the drums → `restMixer` → `AVAudioUnitTimePitch` (AUNewTimePitch,
///   the Live's algorithm) → `sumMixer`; the drums → `sumMixer` directly, never transposed; then Apple's
///   peak limiter, since the transposed sum can peak above the original, and the main mixer. Playing in
///   real time the time pitch delays the stems through it by its latency, about 4096 frames, as in the
///   Live: the drums start that much later (`play(at:)`);
/// - stretched, any other speed: the same, but the drums go through a time pitch of their own, `drumsPitch`,
///   with the same rate and no pitch: the two have the same latency, so the drums start with the rest.
///
/// The click (`Stem.click`, when the track has beats) goes wherever the drums go (`Stem.followsDrums`): never
/// transposed. With its clicks (`clicks`, for the meter chosen) its node plays them one by one rather than the
/// file, so a new meter is heard at the next scheduling. At another speed a time pitch would smear them:
/// it goes through a varispeed of its own instead, `clickSpeed`, which runs at the same rate and so lives in
/// the same time as the drums, and its node plays clicks made for that speed (`ClickTrack.sound`), as late as
/// the time pitch delays the drums more than the varispeed (`clickShiftFrames`). Without the beats it is
/// stretched with the drums: a time pitch has one input, so the two meet in `drumsMixer` first.
///
/// The click node plays every click alike; the first of a bar is accented by a node of its own, `accentNode`, that
/// plays with it what the accent's sound has more than the other's. So the accent goes on and off with a volume,
/// and the music plays on: the one `accentMixer`, a mixer kept busy like the click's (below), has in `clickSum`, since
/// the volume of a node with nothing to play rises only during its next sound (measured).
///
/// Between two clicks the click node has nothing to play, and a mixer skips such an input together with the
/// change of its volume, until the next click: muted between two clicks, the next one was still heard
/// (measured with the microphone). So the click goes first through a mixer of its own, `clickMixer`, kept
/// busy by `clickKeeper`, a node looping silence: there the node's volume takes effect at once.
///
/// Offline, in manual rendering, the time pitch pulls its input ahead instead and hides the delay: the tests
/// render in real-time mode.
public final class StudioGraph {
    public enum Shape: Sendable, Equatable {
        case off, transposed, stretched

        public init(transpose: Transpose, speed: Speed) {
            self = !speed.isNormal ? .stretched : transpose.isOff ? .off : .transposed
        }
    }

    public let engine: AVAudioEngine
    public let nodes: [Stem: AVAudioPlayerNode]
    public let lengthFrames: AVAudioFramePosition
    public let sampleRate: Double
    public private(set) var transpose: Transpose = .off
    public private(set) var speed: Speed = .normal
    public var shape: Shape { Shape(transpose: transpose, speed: speed) }

    private let files: [Stem: AVAudioFile]
    private let restMixer = AVAudioMixerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let drumsMixer = AVAudioMixerNode()
    private let drumsPitch = AVAudioUnitTimePitch()
    private let clickSpeed = AVAudioUnitVarispeed()
    /// The click's own mixer and the node that keeps it busy with silence (see above).
    private let clickMixer = AVAudioMixerNode()
    private let clickKeeper = AVAudioPlayerNode()
    private let accentNode = AVAudioPlayerNode()
    private let accentMixer = AVAudioMixerNode()
    private let clickSum = AVAudioMixerNode()
    private let accentKeeper = AVAudioPlayerNode()
    private lazy var keeperSilence: AVAudioPCMBuffer? = {
        guard let format = files[.click]?.processingFormat,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { return nil }
        buffer.frameLength = 4096
        return buffer
    }()
    /// The clicks the click node plays; empty without beats: then it plays its file.
    private var clicks: [ClickTrack.Hit]
    private var clickSound: ClickSound
    /// The sound of a click for the current speed and what the accent adds to it, made at the first scheduling at
    /// that speed; as buffers by length, whole or closed by the next click (`ClickTrack.audible`).
    private var clickSounds: ClickSounds?
    private struct ClickSounds {
        let factor: Double
        let tone: [Float]
        let accent: [Float]
        var buffers: [Int: (tone: AVAudioPCMBuffer, accent: AVAudioPCMBuffer)] = [:]
    }
    private let sumMixer = AVAudioMixerNode()
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))

    /// Attaches a player node per stem file (the click's too) and connects them for 0 semitones. `clicks`: the
    /// clicks of the click file (`ClickTrack.hits`), played one by one at another speed.
    public init(engine: AVAudioEngine, files: [Stem: AVAudioFile], clicks: [ClickTrack.Hit] = [],
                clickSound: ClickSound = .standard) throws(EngineFailure) {
        self.engine = engine
        self.clickSound = clickSound
        self.files = files
        self.clicks = files[.click] == nil ? [] : clicks
        var nodes: [Stem: AVAudioPlayerNode] = [:]
        var length: AVAudioFramePosition = .max
        var rate = 44_100.0
        for stem in Stem.studioTracks {
            guard let file = files[stem] else { continue }
            let node = AVAudioPlayerNode()
            engine.attach(node)
            nodes[stem] = node
            length = min(length, file.length)
            rate = file.processingFormat.sampleRate
        }
        guard !nodes.isEmpty, length > 0, length != .max else { throw EngineFailure(.noStems) }
        self.nodes = nodes
        lengthFrames = length
        sampleRate = rate
        for node in processors { engine.attach(node) }
        connect()
    }

    /// The new values change the shape of the graph (`Shape`): then it must be rewired, with the engine stopped.
    public func needsRewire(transpose: Transpose, speed: Speed) -> Bool {
        Shape(transpose: transpose, speed: speed) != shape
    }

    /// Only when the shape changes the graph is rewired, and then the engine must be stopped; otherwise only
    /// the pitch changes, playing.
    public func setTranspose(_ value: Transpose) {
        let rewire = needsRewire(transpose: value, speed: speed)
        transpose = value
        timePitch.pitch = Float(value.semitones * 100)
        if rewire { connect() }
    }

    /// Like `setTranspose`. Between two speeds the rate changes, but the two time pitches would take it at
    /// different render cycles, and the drums would drift from the rest: the player reschedules
    /// (`schedule(from:)`) after setting it while playing.
    public func setSpeed(_ value: Speed) {
        let rewire = needsRewire(transpose: transpose, speed: value)
        speed = value
        timePitch.rate = Float(value.factor)
        drumsPitch.rate = Float(value.factor)
        clickSpeed.rate = Float(value.factor)
        if rewire { connect() }
    }

    /// From a sound in the stems to it in the output, past the clock node: the limiter's lookahead, after
    /// the sum; 0 at 0 semitones and 100%.
    public var latencyFrames: Int {
        shape == .off ? 0 : Self.latencyFrames(of: limiter.audioUnit, rate: sampleRate)
    }

    /// How much later than the others the drums start: the time pitch's latency, so they reach the sum
    /// with the transposed stems; 0 at 0 semitones, and at another speed, where the drums have a time
    /// pitch of their own.
    public var drumsDelayFrames: Int {
        shape == .transposed ? Self.latencyFrames(of: timePitch.audioUnit, rate: sampleRate) : 0
    }

    /// Output frames from the start of the nodes to the first sound: for the fade-in.
    public var startDelayFrames: Int {
        switch shape {
        case .off: 0
        case .transposed: drumsDelayFrames + latencyFrames
        case .stretched: Self.latencyFrames(of: timePitch.audioUnit, rate: sampleRate) + latencyFrames
        }
    }

    /// How many frames of the files have been heard since the nodes started, from the clock node's sample
    /// time (`playerTime`), never below 0. Stretched, the drums' node counts the file frames its time pitch
    /// has pulled, `factor` per output frame (measured): what is still inside the time pitch and the
    /// limiter is their output delay in file frames. The time pitch's reported latency is off by about 11 ms
    /// at 50% and 3 ms at 125% (measured): enough for a cursor.
    public func heardFrames(clockSampleTime: AVAudioFramePosition) -> AVAudioFramePosition {
        switch shape {
        case .off, .transposed:
            return max(0, clockSampleTime - AVAudioFramePosition(latencyFrames))
        case .stretched:
            return max(0, clockSampleTime - AVAudioFramePosition((Double(startDelayFrames) * speed.factor).rounded()))
        }
    }

    /// Other clicks (another meter): heard from the next `schedule(from:)`, `true` if they need one. Never empty once
    /// there are clicks, the graph's shape stays the same: nothing to rewire, playing. `accented`: whether the first of a
    /// bar is accented, at once.
    @discardableResult
    public func setClicks(_ hits: [ClickTrack.Hit], accented: Bool = true) -> Bool {
        guard nodes[.click] != nil, !clicks.isEmpty, !hits.isEmpty else { return false }
        accentMixer.volume = accented ? 1 : Self.accentOff
        guard hits != clicks else { return false }
        clicks = hits
        return true
    }

    /// Another sound for the click: heard from the next `schedule(from:)`, `true` if there are clicks to schedule again.
    @discardableResult
    public func setClickSound(_ sound: ClickSound) -> Bool {
        guard sound != clickSound else { return false }
        clickSound = sound
        clickSounds = nil
        return nodes[.click] != nil && !clicks.isEmpty
    }

    /// The accent's volume when it is off: at 0 the mixer skips its input at once, a jump in the middle of a click; just
    /// above, it ramps to it (about 25 ms). −140 dB.
    private static let accentOff: Float = 1e-7

    /// The gain of a stem; of the click, with its accent.
    public func setVolume(_ volume: Float, of stem: Stem) {
        nodes[stem]?.volume = volume
        if stem == .click { accentNode.volume = volume }
    }

    /// Stops what plays.
    public func stop() {
        for node in nodes.values { node.stop() }
        accentNode.stop()
    }

    /// Starts every node at `time`, the drums and the click `drumsDelayFrames` later.
    public func play(at time: AVAudioTime) {
        let drums = time.offset(by: Double(drumsDelayFrames) / sampleRate)
        for (stem, node) in nodes { node.play(at: stem.followsDrums ? drums : time) }
        guard nodes[.click] != nil else { return }
        for node in [accentNode, accentKeeper, clickKeeper] { node.play(at: drums) }
    }

    /// Stops the nodes, empties the time pitch and the limiter (no sound from before), schedules every stem
    /// from `frame` to the end; at another speed with the beats, the click one click at a time.
    public func schedule(from frame: AVAudioFramePosition) {
        stop()
        for keeper in [clickKeeper, accentKeeper] {
            keeper.stop()
            if nodes[.click] != nil, let keeperSilence {
                keeper.scheduleBuffer(keeperSilence, at: nil, options: .loops, completionHandler: nil)
            }
        }
        timePitch.reset()
        drumsPitch.reset()
        clickSpeed.reset()
        limiter.reset()
        let start = min(max(0, frame), lengthFrames)
        let count = AVAudioFrameCount(lengthFrames - start)
        guard count > 0 else { return }
        for (stem, node) in nodes {
            guard let file = files[stem] else { continue }
            if stem == .click, !clicks.isEmpty {
                scheduleClicks(on: node, from: start)
            } else {
                node.scheduleSegment(file, startingFrame: start, frameCount: count, at: nil)
            }
        }
    }

    /// The click plays clicks made for the speed through `clickSpeed`, not its file through the time pitch.
    private var clicksAtSpeed: Bool { shape == .stretched && !clicks.isEmpty }

    /// File frames by which the clicks are scheduled later than in the file, so they come out of the varispeed
    /// with the drums out of their time pitch: the difference of the two latencies, which are in output frames,
    /// times the speed (the node's time runs `factor` per output frame). The time pitch's reported latency,
    /// 2048 + 2048 ÷ speed, is off: the drums start about 2560 + 1536 ÷ speed frames later at 44.1 kHz (measured,
    /// also on a snare-like hit), 11 ms less at 50%; corrected here, the click starts within
    /// 3 ms of a drum hit at every speed.
    public var clickShiftFrames: Int {
        let factor = speed.factor
        let correction = (512 / factor - 512) * sampleRate / 44_100
        let latency = Double(Self.latencyFrames(of: drumsPitch.audioUnit, rate: sampleRate)
            - Self.latencyFrames(of: clickSpeed.audioUnit, rate: sampleRate)) - correction
        return Int((max(0, latency) * factor).rounded())
    }

    private func scheduleClicks(on node: AVAudioPlayerNode, from start: AVAudioFramePosition) {
        let shift = AVAudioFramePosition(shape == .stretched ? clickShiftFrames : 0)
        let end = AVAudioFramePosition(lengthFrames)
        for (index, hit) in clicks.enumerated() where hit.frame >= start && hit.frame < end {
            let gap = index + 1 < clicks.count ? clicks[index + 1].frame - hit.frame : nil
            guard let sounds = clickBuffers(for: speed.factor, before: gap) else { continue }
            let at = AVAudioTime(sampleTime: AVAudioFramePosition(hit.frame) - start + shift, atRate: sampleRate)
            node.scheduleBuffer(sounds.tone, at: at, options: [], completionHandler: nil)
            if hit.accent { accentNode.scheduleBuffer(sounds.accent, at: at, options: [], completionHandler: nil) }
        }
    }

    /// A click for the speed `factor`, closed if the next one comes `gap` frames later; `nil` if nothing of it is heard.
    private func clickBuffers(for factor: Double, before gap: Int?) -> (tone: AVAudioPCMBuffer, accent: AVAudioPCMBuffer)? {
        if clickSounds?.factor != factor {
            let sounds = clickSound.sounds(sampleRate: sampleRate, factor: factor)
            // As long as the longer one: the accent's node takes away what is left of the beat's tail.
            let length = max(sounds.tone.count, sounds.accent.count)
            func padded(_ sound: [Float]) -> [Float] { sound + [Float](repeating: 0, count: length - sound.count) }
            let tone = padded(sounds.tone)
            clickSounds = ClickSounds(factor: factor, tone: tone, accent: zip(padded(sounds.accent), tone).map { $0 - $1 })
        }
        guard let sounds = clickSounds, let format = files[.click]?.processingFormat else { return nil }
        let length = ClickTrack.audible(sounds.tone.count, before: gap, sampleRate: sampleRate)
        guard length > 0 else { return nil }
        if let buffers = sounds.buffers[length] { return buffers }
        func closed(_ sound: [Float]) -> AVAudioPCMBuffer? {
            Self.buffer(ClickTrack.closed(sound, at: length, sampleRate: sampleRate), format: format)
        }
        guard let tone = closed(sounds.tone), let accent = closed(sounds.accent) else { return nil }
        clickSounds?.buffers[length] = (tone, accent)
        return (tone, accent)
    }

    /// The same mono samples in every channel of `format`.
    private static func buffer(_ mono: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(mono.count)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(mono.count)
        for c in 0..<Int(format.channelCount) {
            mono.withUnsafeBufferPointer { channels[c].update(from: $0.baseAddress!, count: mono.count) }
        }
        return buffer
    }

    /// The node whose time gives the position: the drums, which never go through the transposing time pitch
    /// and start as late as it delays the rest; any node at 0 semitones and 100%.
    public var clockNode: AVAudioPlayerNode {
        nodes[.drums] ?? nodes.values.first!
    }

    // MARK: - Support

    private func connect() {
        for node in nodes.values { engine.disconnectNodeOutput(node) }
        for node in processors { engine.disconnectNodeOutput(node) }
        let main = engine.mainMixerNode
        let shape = shape
        guard shape != .off, let format = files.values.first?.processingFormat else {
            for (stem, node) in nodes { connect(stem, node, to: main) }
            return
        }
        for (stem, node) in nodes {
            let target: AVAudioNode
            if stem == .click, clicksAtSpeed {
                target = clickSpeed
            } else {
                target = !stem.followsDrums ? restMixer : shape == .stretched ? drumsMixer : sumMixer
            }
            connect(stem, node, to: target)
        }
        if clicksAtSpeed { engine.connect(clickSpeed, to: sumMixer, format: format) }
        if shape == .stretched {
            engine.connect(drumsMixer, to: drumsPitch, format: format)
            engine.connect(drumsPitch, to: sumMixer, format: format)
        }
        engine.connect(restMixer, to: timePitch, format: format)
        engine.connect(timePitch, to: sumMixer, format: format)
        engine.connect(sumMixer, to: limiter, format: format)
        engine.connect(limiter, to: main, format: format)
    }

    /// A stem's node to `target`; the click's through `clickMixer`, with `accentNode` and `clickKeeper`.
    private func connect(_ stem: Stem, _ node: AVAudioPlayerNode, to target: AVAudioNode) {
        let format = files[stem]?.processingFormat
        guard stem == .click else { return engine.connect(node, to: target, format: format) }
        engine.connect(node, to: clickMixer, format: format)
        engine.connect(clickKeeper, to: clickMixer, format: format)
        engine.connect(accentNode, to: accentMixer, format: format)
        engine.connect(accentKeeper, to: accentMixer, format: format)
        engine.connect(clickMixer, to: clickSum, format: format)
        engine.connect(accentMixer, to: clickSum, format: format)
        engine.connect(clickSum, to: target, format: format)
    }

    private var processors: [AVAudioNode] {
        [restMixer, timePitch, drumsMixer, drumsPitch, clickSpeed, clickMixer, clickKeeper, accentMixer, accentNode, accentKeeper,
         clickSum, sumMixer, limiter]
    }

    private static func latencyFrames(of unit: AudioUnit, rate: Double) -> Int {
        var latency: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &latency, &size) == noErr
        else { return 0 }
        return Int((latency * rate).rounded())
    }
}

private extension AVAudioTime {
    /// The same instant `seconds` later, on the host clock if the time has it, otherwise in samples.
    func offset(by seconds: Double) -> AVAudioTime {
        guard seconds != 0 else { return self }
        if isHostTimeValid { return AVAudioTime(hostTime: hostTime + AVAudioTime.hostTime(forSeconds: seconds)) }
        return AVAudioTime(sampleTime: sampleTime + AVAudioFramePosition((seconds * sampleRate).rounded()), atRate: sampleRate)
    }
}
