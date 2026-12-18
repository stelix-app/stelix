// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AVFoundation
import CoreAudio
import Foundation
import StelixCore
import Synchronization

/// The Studio player: one `AVAudioPlayerNode` per stem, connected by `StudioGraph` (all on the main mixer at pitch
/// 0 and 100%; the stems but the drums through the time pitch when transposed; at another speed the drums
/// through one of their own too), rendered by `StudioRenderer` inside the `AVAudioEngine` of the output. Pause, seek
/// and a new speed stop all the nodes; they are started together again from the right frame, so they stay in
/// sync. Positions are frames of the files: the track's time, whatever the speed.
/// Every load starts at pitch 0 and 100%: the app sends the transpose, the tuning offset and the speed after the stems
/// (`StudioSession`).
///
/// - `.setMix` → `node.volume = effectiveGain`;
/// - `.player(position:duration:playing:)` at 10 Hz while it plays, and at every state change;
/// - `.levels` at 20 Hz with telemetry on, from the `installTap` on each node's output
///   (before the volume, like the Live levels).
final class StudioPlayer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.stelix-app.stelix.engine.player", qos: .userInitiated)
    private let emit: @Sendable (Event) -> Void

    // On the `queue` queue.
    /// The output's: the renderer's graph is in one of its own.
    private var engine: AVAudioEngine?
    private var renderer: StudioRenderer?
    private var graph: StudioGraph? { renderer?.graph }
    private var nodes: [Stem: AVAudioPlayerNode] = [:]
    private var files: [Stem: AVAudioFile] = [:]
    private var lengthFrames: AVAudioFramePosition = 0
    private var sampleRate = 44_100.0
    /// Frame from which the last scheduling started; the position is this plus the node's time.
    private var startFrame: AVAudioFramePosition = 0
    /// The last position read from a playing node, updated at every tick: before the first slice of a start there is
    /// none, and we are here.
    private var lastPosition: AVAudioFramePosition = 0
    private var playing = false
    private var mix = StemMix.allOn(Stem.studio)
    /// The beats and bars of the loaded stems, for the clicks of another meter.
    private var beats: [Double] = []
    /// `StemsResult.eighths` of the loaded stems.
    private var eighths: Int?
    private var bars: [Double]?
    /// Kept for the stems still to come.
    private var clickSound = ClickSound.standard
    /// The transpose and the tuning offset the app sent for the loaded stems: the graph plays their sum. Back to 0 with
    /// every load, like the graph; the app sends them again after the stems.
    private var transpose = Transpose.off
    private var pitchOffset = PitchOffset.zero
    private var telemetry = false
    private var timer: DispatchSourceTimer?
    private var ticks = 0
    private var configObserver: NSObjectProtocol?
    /// Listens to macOS's default output device. AVAudioEngine follows it by itself and does not
    /// always send `AVAudioEngineConfigurationChange`: without this the player would continue on the
    /// new output, jumping forward by the duration of the switch (and, if the headphones are unplugged,
    /// would play from the speakers).
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private let rms = Mutex<[Stem: Float]>([:])
    /// Play, pause and seek fade the whole player in and out instead of cutting the waves mid-way: a cut
    /// is a click, like a jack pulled out of an audio interface. The mix is not touched.
    static let fadeSeconds = 0.025
    private static let fadeSteps = 10
    /// Changes at every fade: the steps of a fade-in still to come stop when a pause arrives. On `queue`.
    private var fadeGeneration = 0

    init(emit: @escaping @Sendable (Event) -> Void) {
        self.emit = emit
    }

    // MARK: Comandi

    /// Loads the stems, stopped at `position` (the start for freshly separated ones).
    func load(_ result: StemsResult, at position: Double = 0) {
        queue.async { [self] in
            teardown()
            do throws(EngineFailure) {
                try build(result)
                if position > 0 { seek(to: position) }
                emitState()
            } catch {
                teardown()
                emit(.failure(error))
            }
        }
    }

    func handle(_ command: PlayerCommand) {
        queue.async { [self] in
            guard engine != nil else {
                emit(.failure(EngineFailure(.noStems)))
                return
            }
            switch command {
            case .play: play()
            case .pause: pause()
            case .seek(let seconds): seek(to: seconds)
            }
            emitState()
        }
    }

    func setMix(_ mix: StemMix) {
        queue.async { [self] in
            self.mix = mix
            applyMix()
        }
    }

    func setTelemetry(_ on: Bool) {
        queue.async { [self] in telemetry = on }
    }

    func setTranspose(_ value: Transpose) {
        queue.async { [self] in
            transpose = value
            applyPitch()
        }
    }

    func setPitchOffset(_ value: PitchOffset) {
        queue.async { [self] in
            pitchOffset = value
            applyPitch()
        }
    }

    /// The transpose and the offset together. Between two values only the pitch changes, playing. A change of the
    /// graph's shape (crossing 0 at 100%) rewires it: a pause with its fade, then on from the same point if it was
    /// playing. Without stems: nothing.
    private func applyPitch() {
        guard let graph else { return }
        let pitch = PitchShift(transpose: transpose, offset: pitchOffset)
        guard graph.needsRewire(pitch: pitch, speed: graph.speed) else {
            graph.setPitch(pitch)
            return
        }
        rewire { $0.setPitch(pitch) }
    }

    /// Crossing 100% rewires the graph, like the transpose crossing 0. Between two other speeds, playing,
    /// a short restart from the same point: the two time pitches take the new rate at the same sample, and
    /// the drums stay in time with the rest. Without stems: nothing.
    func setSpeed(_ value: Speed) {
        queue.async { [self] in
            guard let graph else { return }
            graph.prepare(speed: value)
            guard !graph.needsRewire(pitch: graph.pitch, speed: value) else {
                rewire { $0.setSpeed(value) }
                return
            }
            guard playing else {
                graph.setSpeed(value)
                return
            }
            fadeOut()
            let here = position
            stopNodes()
            graph.setSpeed(value)
            startFrame = here
            play()
            emitState()
        }
    }

    /// The clicks of another meter. Playing, a short restart from the same point, like a new speed: the node
    /// plays clicks scheduled ahead. The accent alone goes on or off playing on. Without stems or a click: nothing.
    func setClickMeter(_ meter: ClickMeter) {
        queue.async { [self] in
            guard let graph, graph.nodes[.click] != nil else { return }
            let accented = ClickMeter(meter: meter.meter, bpm: meter.bpm)
            let others = graph.setClicks(ClickTrack.hits(beats: beats, bars: bars, meter: accented,
                                                         duration: Double(graph.lengthFrames) / sampleRate,
                                                         sampleRate: sampleRate, eighths: eighths),
                                         accented: meter.accent)
            if others { restartClicks() }
        }
    }

    /// The click's sound, for these stems and the next ones. Playing, a short restart from the same point.
    func setClickSound(_ sound: ClickSound) {
        queue.async { [self] in
            clickSound = sound
            if graph?.setClickSound(sound) == true { restartClicks() }
        }
    }

    /// Playing, schedules again from the same point: the node plays clicks scheduled ahead.
    private func restartClicks() {
        guard playing else { return }
        fadeOut()
        let here = position
        stopNodes()
        startFrame = here
        play()
        emitState()
    }

    /// Applies `change` to the graph, its engine stopped, and starts again from the same point, playing if it was.
    private func rewire(_ change: (StudioGraph) -> Void) {
        guard let renderer else { return }
        let wasPlaying = playing
        let here = position
        fadeOut()
        stopNodes()
        do throws(EngineFailure) {
            try renderer.change(change)
        } catch {
            emit(.failure(error))
        }
        installTaps()
        startFrame = here
        if wasPlaying { play() }
        emitState()
    }

    func stopAndWait() {
        queue.sync {
            fadeOut()
            teardown()
        }
    }

    // MARK: On the `queue` queue

    private func build(_ result: StemsResult) throws(EngineFailure) {
        var files: [Stem: AVAudioFile] = [:]
        for stem in Stem.studioTracks {
            guard let path = result.files[stem] else { continue }
            guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)) else {
                throw EngineFailure(.stemUnreadable, detail: stem.rawValue)
            }
            files[stem] = file
        }
        // A new graph plays at pitch 0: so do the values, until the app sends them.
        transpose = .off
        pitchOffset = .zero
        // The click plays these one by one, made for the speed (`StudioGraph`); Auto until the app sends a meter.
        beats = result.beats ?? []
        bars = result.bars
        eighths = result.eighths
        let clicks = ClickTrack.hits(beats: beats, bars: bars, sampleRate: files[.click]?.processingFormat.sampleRate ?? 44_100)
        let renderer = try StudioRenderer(files: files, clicks: clicks, clickSound: clickSound)
        let graph = renderer.graph
        let length = graph.lengthFrames
        sampleRate = graph.sampleRate
        self.renderer = renderer
        self.nodes = graph.nodes
        installTaps()
        let source = AVAudioSourceNode(format: renderer.format) { isSilence, _, frames, list in
            isSilence.pointee = ObjCBool(!renderer.render(frames, into: list))
            return noErr
        }
        let engine = AVAudioEngine()
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: renderer.format)
        engine.prepare()
        do { try engine.start() } catch {
            throw EngineFailure(.outputUnplayable)
        }
        self.engine = engine
        self.files = files
        lengthFrames = length
        startFrame = 0
        playing = false
        applyMix()

        // Output change: AVAudioEngine stops by itself. Restart paused where it was.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async { self?.configurationChanged() }
        }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.outputDeviceChanged() }
        var address = CoreAudioProperty.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener) == noErr {
            deviceListener = listener
        }
        startTimer()
        engineLog(String(format: "player: %d stems, %.1f s at %.0f Hz", nodes.count, Double(length) / sampleRate, sampleRate))
    }

    /// The levels of each stem, before the volume, like the Live ones. Again after a rewiring.
    private func installTaps() {
        for (stem, node) in nodes {
            node.removeTap(onBus: 0)
            node.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, _ in
                let value = Self.rms(buffer)
                self?.rms.withLock { $0[stem] = value }
            }
        }
    }

    private func teardown() {
        timer?.cancel()
        timer = nil
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        if let deviceListener {
            var address = CoreAudioProperty.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, deviceListener)
        }
        deviceListener = nil
        for node in nodes.values {
            node.removeTap(onBus: 0)
        }
        stopNodes()
        engine?.stop()
        engine = nil
        renderer = nil
        nodes = [:]
        files = [:]
        playing = false
        startFrame = 0
        lastPosition = 0
        rms.withLock { $0 = [:] }
    }

    private func applyMix() {
        for stem in nodes.keys { graph?.setVolume(mix.effectiveGain(stem), of: stem) }
    }

    /// From the renderer (`StudioRenderer.heardFrames`), in frames of the files.
    private var position: AVAudioFramePosition {
        guard playing else { return startFrame }
        guard let heard = renderer?.heardFrames else { return max(startFrame, lastPosition) }
        return min(lengthFrames, startFrame + heard)
    }

    private func play() {
        guard !playing, let engine else { return }
        if startFrame >= lengthFrames { startFrame = 0 }
        if !engine.isRunning {
            do { try engine.start() } catch {
                emit(.failure(EngineFailure(.outputUnplayable)))
                return
            }
        }
        guard let renderer else { return }
        // Silent before the first slice: `fadeIn` brings it up.
        engine.mainMixerNode.outputVolume = 0
        // Also empties the time pitch: nothing from before a pause or a seek comes out.
        do throws(EngineFailure) {
            try renderer.start(from: startFrame)
        } catch {
            emit(.failure(error))
            return
        }
        fadeIn(after: Double(renderer.graph.startDelayFrames) / sampleRate)
        lastPosition = startFrame
        playing = true
    }

    private func pause() {
        guard playing else { return }
        fadeOut()
        let here = position
        stopNodes()
        startFrame = here
    }

    /// The output gets silence from here on, at once.
    private func stopNodes() {
        renderer?.freeze()
        graph?.stop()
        playing = false
    }

    private func seek(to seconds: Double) {
        let target = AVAudioFramePosition((max(0, seconds) * sampleRate).rounded())
        let wasPlaying = playing
        if playing {
            fadeOut()
            stopNodes()
        }
        startFrame = min(target, lengthFrames)
        // A seek all the way to the end during play stops there, like at the end of the track: play()
        // ripartirebbe da 0.
        if wasPlaying, startFrame < lengthFrames { play() }
    }

    /// The default device has changed: pause where it was (the last position read by the tick, if
    /// the engine has already stopped). The next play restarts on the new output.
    private func outputDeviceChanged() {
        guard engine != nil else { return }
        engineLog("player: output device changed")
        guard playing else { return }
        // At most 50 ms earlier: better to hear a moment again than to lose what was played into the void
        // during the switch.
        let here = max(startFrame, min(lastPosition, position))
        stopNodes()
        startFrame = here
        emitState()
    }

    private func configurationChanged() {
        guard let engine else { return }
        engineLog("player: output changed")
        pause()
        // The new output may have another rate or other channels: the mixer reconnects with the device
        // format, as AVAudioEngine does by itself at the first start.
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        if hardware.sampleRate > 0, hardware.channelCount > 0 {
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: hardware)
        }
        engine.prepare()
        do { try engine.start() } catch {
            emit(.failure(EngineFailure(.outputUnplayable)))
        }
        emitState()
    }

    /// Blocks the queue for `fadeSeconds`, while the nodes keep playing. Nothing if they are not playing.
    private func fadeOut() {
        guard playing, let mixer = engine?.mainMixerNode else { return }
        fadeGeneration += 1
        let from = mixer.outputVolume
        for step in 1...Self.fadeSteps {
            mixer.outputVolume = from * Float(Self.fadeSteps - step) / Float(Self.fadeSteps)
            Thread.sleep(forTimeInterval: Self.fadeSeconds / Double(Self.fadeSteps))
        }
    }

    /// From silence to full volume, starting `delay` from now (when the nodes start), without blocking.
    private func fadeIn(after delay: Double) {
        guard let mixer = engine?.mainMixerNode else { return }
        fadeGeneration += 1
        let generation = fadeGeneration
        mixer.outputVolume = 0
        for step in 1...Self.fadeSteps {
            let at = DispatchTime.now() + delay + Self.fadeSeconds * Double(step) / Double(Self.fadeSteps)
            queue.asyncAfter(deadline: at) { [weak self] in
                guard let self, self.fadeGeneration == generation, let mixer = self.engine?.mainMixerNode else { return }
                mixer.outputVolume = Float(step) / Float(Self.fadeSteps)
            }
        }
    }

    private func emitState() {
        emit(.player(position: Double(position) / sampleRate, duration: Double(lengthFrames) / sampleRate, playing: playing))
    }

    /// 20 Hz: levels every turn (with telemetry), position every other turn.
    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.05, repeating: 0.05)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    private func tick() {
        guard playing else { return }
        ticks += 1
        let here = position
        lastPosition = here
        if here >= lengthFrames {
            // End of the track: stopped, and the next play restarts from the beginning.
            stopNodes()
            startFrame = lengthFrames
            emitState()
            return
        }
        if telemetry {
            let levels = rms.withLock { $0 }
            if !levels.isEmpty { emit(.levels(levels)) }
        }
        if ticks % 2 == 0 { emitState() }
    }

    private static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        var sum: Float = 0
        for c in 0..<channels {
            for f in 0..<frames { sum += data[c][f] * data[c][f] }
        }
        return (sum / Float(frames * channels)).squareRoot()
    }
}
