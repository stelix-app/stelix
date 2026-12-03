// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AVFoundation
import Synchronization

/// The Studio's graph rendered by hand, a slice at a time, when the output asks for it (`render`), and frozen while a start
/// is prepared. At another speed each chain of the graph lives in its own time, behind its time pitch. With
/// the graph running, a node asked to start at a host time works it out from its own clock when it is asked, so nodes asked
/// one after the other start up to 150 ms apart, the farther the slower. Frozen and started over, every clock is at 0.
public final class StudioRenderer: @unchecked Sendable {
    /// Frames per slice of the graph; a longer one is rendered in pieces.
    static let maxFrames: AVAudioFrameCount = 4096
    /// The players read their files on other threads: how long they get to fill before the first slice.
    static let fillSeconds = 0.05

    public let graph: StudioGraph
    /// Stereo, at the files' rate.
    public let format: AVAudioFormat
    private let engine = AVAudioEngine()
    private let block: AVAudioEngineManualRenderingBlock
    /// Open, the output pulls the graph; shut, silence.
    private let open = Atomic<Bool>(false)
    /// The output is inside the graph now.
    private let busy = Atomic<Bool>(false)
    /// A slice has come out of the graph since the last start: before, the nodes' times are none or the old ones.
    private let rendered = Atomic<Bool>(false)

    public init(files: [Stem: AVAudioFile], clicks: [ClickTrack.Hit] = [],
                clickSound: ClickSound = .standard) throws(EngineFailure) {
        guard let rate = files.values.first?.processingFormat.sampleRate,
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
            throw EngineFailure(.noStems)
        }
        self.format = format
        do {
            try engine.enableManualRenderingMode(.realtime, format: format, maximumFrameCount: Self.maxFrames)
        } catch {
            throw EngineFailure(.outputUnplayable)
        }
        graph = try StudioGraph(engine: engine, files: files, clicks: clicks, clickSound: clickSound)
        block = engine.manualRenderingBlock
        try startEngine()
    }

    /// The next `frames` of the mix, on the output's thread; `false`, and silence, while frozen.
    public func render(_ frames: AVAudioFrameCount, into list: UnsafeMutablePointer<AudioBufferList>) -> Bool {
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        busy.store(true, ordering: .sequentiallyConsistent)
        defer { busy.store(false, ordering: .sequentiallyConsistent) }
        guard open.load(ordering: .sequentiallyConsistent) else {
            Self.silence(buffers)
            return false
        }
        defer { rendered.store(true, ordering: .releasing) }
        guard frames > Self.maxFrames else {
            var status = OSStatus(noErr)
            _ = block(frames, list, &status)
            if status != noErr { Self.silence(buffers) }
            return true
        }
        // Piece by piece, each further into the buffers, which are put back at the end. No allocation here.
        let size = UInt32(MemoryLayout<Float>.size)
        var done: AVAudioFrameCount = 0
        while done < frames {
            let count = min(Self.maxFrames, frames - done)
            for i in buffers.indices { buffers[i].mDataByteSize = count * size }
            var status = OSStatus(noErr)
            _ = block(count, list, &status)
            if status != noErr { Self.silence(buffers) }
            for i in buffers.indices { buffers[i].mData = buffers[i].mData.map { $0 + Int(count * size) } }
            done += count
        }
        for i in buffers.indices {
            buffers[i].mData = buffers[i].mData.map { $0 - Int(frames * size) }
            buffers[i].mDataByteSize = frames * size
        }
        return true
    }

    private static func silence(_ buffers: UnsafeMutableAudioBufferListPointer) {
        for buffer in buffers {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
    }

    /// Silence from here on; when it returns the output is out of the graph.
    public func freeze() {
        open.store(false, ordering: .sequentiallyConsistent)
        while busy.load(ordering: .sequentiallyConsistent) { Thread.sleep(forTimeInterval: 0.0002) }
    }

    /// Frozen, stops the engine, changes the graph's shape and starts it again, still frozen.
    public func change(_ body: (StudioGraph) -> Void) throws(EngineFailure) {
        freeze()
        engine.stop()
        body(graph)
        try startEngine()
    }

    /// Every stem from `frame`, together. Blocks for `fillSeconds`.
    public func start(from frame: AVAudioFramePosition) throws(EngineFailure) {
        freeze()
        engine.stop()
        engine.reset()
        try startEngine()
        rendered.store(false, ordering: .releasing)
        graph.schedule(from: frame)
        graph.play(at: AVAudioTime(sampleTime: engine.manualRenderingSampleTime, atRate: format.sampleRate))
        Thread.sleep(forTimeInterval: Self.fillSeconds)
        open.store(true, ordering: .sequentiallyConsistent)
    }

    /// How many frames of the files have been heard since the last start; `nil` before its first slice.
    public var heardFrames: AVAudioFramePosition? {
        let node = graph.clockNode
        // `playerTime` raises an exception with a time that is not valid.
        guard rendered.load(ordering: .acquiring), let nodeTime = node.lastRenderTime, nodeTime.isSampleTimeValid,
              let time = node.playerTime(forNodeTime: nodeTime) else { return nil }
        return graph.heardFrames(clockSampleTime: time.sampleTime)
    }

    private func startEngine() throws(EngineFailure) {
        do { try engine.start() } catch { throw EngineFailure(.outputUnplayable) }
    }
}
