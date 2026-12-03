// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AVFoundation
import Synchronization

/// How late a hit comes out of Apple's time pitch at another speed, measured. The latency it reports,
/// 2048 + 2048 ÷ speed at 44.1 kHz, is off by up to tens of milliseconds at the slowest speeds. So a few hits go through a
/// time pitch of their own, off real time, once for each speed and sample rate. Each hit is placed a little
/// differently, so this is the average.
enum StretchLatency {
    private static let seconds = 0.25
    private static let hits = 24
    private static let block = 512

    private struct Key: Hashable {
        let percent: Int
        let rate: Double
    }

    private static let known = Mutex<[Key: Int]>([:])

    /// In output frames; `nil` if the time pitch cannot be made.
    static func frames(speed: Speed, sampleRate: Double) -> Int? {
        let key = Key(percent: speed.percent, rate: sampleRate)
        if let frames = known.withLock({ $0[key] }) { return frames }
        guard let frames = measure(factor: speed.factor, rate: sampleRate) else { return nil }
        known.withLock { $0[key] = frames }
        return frames
    }

    private static func measure(factor: Double, rate: Double) -> Int? {
        let spacing = Int(rate * seconds)
        // Never at the same point of the unit's step.
        let starts = (0..<hits).map { spacing / 2 + $0 * spacing + $0 * 173 }
        var input = [Float](repeating: 0, count: starts.last! + spacing)
        var seed: UInt32 = 7
        for start in starts {
            for i in 0..<Int(rate * 0.1) {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Float(seed >> 8) / Float(1 << 24) * 2 - 1
                input[start + i] = 0.8 * noise * Float(exp(-Double(i) / rate / 0.04))
            }
        }
        // The last hit may come out this late, more than the unit reports at any speed of `Speed.range`.
        let late = 4096 + Int(4096 / factor)
        guard let output = stretch(input, factor: factor, rate: rate, frames: Int(Double(input.count) / factor) + late)
        else { return nil }
        // Each hit is looked for from halfway to the one before it, moved by the latency, to halfway to the next.
        let expected = 2048 + 2048 / factor
        var total = 0.0
        for start in starts {
            let middle = Double(start) / factor + expected
            let half = Double(spacing) / 2 / factor
            let low = max(0, Int(middle - half)), high = min(output.count, Int(middle + half))
            guard low < high, let out = onset(output[low..<high], rate: rate),
                  let source = onset(input[start..<min(input.count, start + spacing / 2)], rate: rate) else { return nil }
            total += Double(out) - Double(source) / factor
        }
        return Int((total / Double(hits)).rounded())
    }

    /// The index where the 1 ms moving average reaches half of its maximum.
    private static func onset(_ samples: ArraySlice<Float>, rate: Double) -> Int? {
        let width = max(1, Int(rate * 0.001))
        var envelope: [Float] = []
        envelope.reserveCapacity(samples.count)
        var sum: Float = 0
        for i in samples.indices {
            sum += abs(samples[i])
            if i - samples.startIndex >= width { sum -= abs(samples[i - width]) }
            envelope.append(sum)
        }
        guard let peak = envelope.max(), peak > 1e-3 else { return nil }
        return envelope.firstIndex { $0 >= peak / 2 }.map { $0 + samples.startIndex }
    }

    private final class Source {
        let samples: [Float]
        var position = 0
        init(_ samples: [Float]) { self.samples = samples }
    }

    /// The left channel of `input` through a time pitch, from its first sample out.
    private static func stretch(_ input: [Float], factor: Double, rate: Double, frames: Int) -> [Float]? {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_FormatConverter, componentSubType: kAudioUnitSubType_NewTimePitch,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        var instance: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &description),
              AudioComponentInstanceNew(component, &instance) == noErr, let unit = instance else { return nil }
        defer {
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block)) else { return nil }
        let source = Source(input)
        var stream = format.streamDescription.pointee
        let streamSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var maxSlice = UInt32(block)
        var callback = AURenderCallbackStruct(
            inputProc: { context, _, _, _, frames, list in
                guard let list else { return noErr }
                let source = Unmanaged<Source>.fromOpaque(context).takeUnretainedValue()
                for buffer in UnsafeMutableAudioBufferListPointer(list) {
                    guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    for i in 0..<Int(frames) {
                        let at = source.position + i
                        data[i] = at < source.samples.count ? source.samples[at] : 0
                    }
                }
                source.position += Int(frames)
                return noErr
            },
            inputProcRefCon: Unmanaged.passUnretained(source).toOpaque())
        let statuses = [
            AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &stream, streamSize),
            AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &stream, streamSize),
            AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxSlice, 4),
            AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback,
                                 UInt32(MemoryLayout<AURenderCallbackStruct>.size)),
            AudioUnitInitialize(unit),
            AudioUnitSetParameter(unit, kNewTimePitchParam_Rate, kAudioUnitScope_Global, 0, Float(factor), 0),
        ]
        guard statuses.allSatisfy({ $0 == noErr }) else { return nil }
        var output: [Float] = []
        output.reserveCapacity(frames + block)
        var time = AudioTimeStamp()
        time.mFlags = .sampleTimeValid
        let status = withExtendedLifetime(source) {
            while output.count < frames {
                buffer.frameLength = AVAudioFrameCount(block)
                var flags = AudioUnitRenderActionFlags()
                let status = AudioUnitRender(unit, &flags, &time, 0, UInt32(block), buffer.mutableAudioBufferList)
                guard status == noErr else { return status }
                time.mSampleTime += Double(block)
                output.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: block))
            }
            return noErr
        }
        return status == noErr ? output : nil
    }
}
