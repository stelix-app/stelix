// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
@testable import StelixCore

/// Test signals and measures for the transpose DSP. Stereo interleaved, 2 channels.
enum AudioTestSignals {
    /// A 2 ms burst of noise under a Hann window, deterministic, at `frame`.
    static func click(frames: Int, at frame: Int, rate: Double, amplitude: Float = 0.5) -> [Float] {
        var out = [Float](repeating: 0, count: frames * 2)
        let length = Int(rate * 0.002)
        var seed: UInt32 = 12345
        for i in 0..<length where frame + i < frames {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Float(seed >> 8) / Float(1 << 24) * 2 - 1
            let window = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(length - 1)))
            out[(frame + i) * 2] = amplitude * window * noise
            out[(frame + i) * 2 + 1] = amplitude * window * noise
        }
        return out
    }

    /// Hits far enough from one another to be told apart at any speed, and never at the same point of a block.
    static let hitTimes: [Double] = [0.5, 0.914, 1.355, 1.727, 2.127, 2.555, 2.914, 3.3]

    /// Hits like a snare's, at `times` in seconds: white noise decaying in 40 ms, interleaved.
    static func snares(at times: [Double], frames: Int, rate: Double) -> [Float] {
        var out = [Float](repeating: 0, count: frames * 2)
        var seed: UInt32 = 99
        for time in times {
            let start = Int(rate * time)
            for i in 0..<Int(rate * 0.2) where start + i < frames {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Float(seed >> 8) / Float(1 << 24) * 2 - 1
                let v = 0.8 * noise * Float(exp(-Double(i) / rate / 0.04))
                out[(start + i) * 2] = v
                out[(start + i) * 2 + 1] = v
            }
        }
        return out
    }

    /// The onset of each sound within `window` seconds of the `times` (seconds, after `after` frames of delay).
    static func onsets(_ interleaved: [Float], at times: [Double], after: Int, window: Double, rate: Double) -> [Int] {
        let frames = interleaved.count / 2
        return times.compactMap { time in
            let middle = after + Int(time * rate)
            let low = max(0, middle - Int(window * rate)), high = min(frames, middle + Int(window * rate))
            guard low < high else { return nil }
            return onset(Array(interleaved[low * 2..<high * 2]), rate: rate).map { $0 + low }
        }
    }

    /// First frame where the 1 ms moving average of |left| reaches half of its maximum.
    /// Hz of a steady tone in the left channel from `from` on: upward zero crossings placed between samples, so
    /// a second gives a fraction of a hertz.
    static func frequency(_ interleaved: [Float], rate: Double, from: Int) -> Double {
        var first: Double?, last = 0.0, count = 0
        for f in (from + 1)..<(interleaved.count / 2) {
            let a = Double(interleaved[(f - 1) * 2]), b = Double(interleaved[f * 2])
            guard a < 0, b >= 0 else { continue }
            let t = Double(f - 1) + a / (a - b)
            if first == nil { first = t } else { count += 1 }
            last = t
        }
        guard let first, count > 0 else { return 0 }
        return Double(count) / ((last - first) / rate)
    }

    static func onset(_ interleaved: [Float], rate: Double) -> Int? {
        let frames = interleaved.count / 2
        let width = max(1, Int(rate * 0.001))
        var envelope = [Float](repeating: 0, count: frames)
        var sum: Float = 0
        for f in 0..<frames {
            sum += abs(interleaved[f * 2])
            if f >= width { sum -= abs(interleaved[(f - width) * 2]) }
            envelope[f] = sum / Float(width)
        }
        guard let peak = envelope.max(), peak > 1e-6 else { return nil }
        return envelope.firstIndex { $0 >= peak / 2 }
    }

    /// Passes `input` through `body` in blocks of `block` frames.
    static func blocks(_ input: [Float], block: Int,
                       _ body: (UnsafePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) -> [Float] {
        let frames = input.count / 2
        var output = [Float](repeating: 0, count: input.count)
        input.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst in
                var done = 0
                while done < frames {
                    let n = min(block, frames - done)
                    body(src.baseAddress! + done * 2, dst.baseAddress! + done * 2, n)
                    done += n
                }
            }
        }
        return output
    }
}

/// A shifter that only delays: latency without any pitch change, to test the chain around it.
final class FakeShifter: PitchShifter, @unchecked Sendable {
    let latencyFrames: Int
    private(set) var calls: [Double] = []
    private var line: [Float]
    private var position = 0

    init(latency: Int) {
        latencyFrames = latency
        line = [Float](repeating: 0, count: max(1, latency) * 2)
    }

    func setCents(_ cents: Double) { calls.append(cents) }

    func process(_ input: UnsafePointer<Float>, _ output: UnsafeMutablePointer<Float>, frames: Int) {
        guard latencyFrames > 0 else {
            output.update(from: input, count: frames * 2)
            return
        }
        for f in 0..<frames {
            for c in 0..<2 {
                output[f * 2 + c] = line[position * 2 + c]
                line[position * 2 + c] = input[f * 2 + c]
            }
            position = (position + 1) % latencyFrames
        }
    }
}
