// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

/// Mends Apple's beats where it lost count for a moment (heard on 30/11: in a steady track it put 6 wider beats
/// where there were 8, the BPM dropped and the click went off the beat). A short stretch of gaps far from the
/// tempo just before it, which then comes back (the beats after it at that same tempo), and which adds up to a whole
/// number of beats at that tempo but not to the beats Apple put there, gets that many beats, evenly spaced. Anything
/// else stays as Apple heard it: a real slowing down that does not come back, a change of tempo, a stretch that is
/// not whole beats, the rubato of a track played without a click (30/11: a slower passage after a faster one,
/// then a tempo near the slower one, got a beat more and a bar of 5 clicks).
public enum BeatRepair {
    /// A gap more than this far from the tempo (as a fraction of it) is off.
    static let offBy = 0.15
    /// How far from a whole number of beats a stretch may add up to.
    static let wholeTolerance = 0.25
    /// The longest stretch mended, in gaps.
    static let longestStretch = 8
    /// The tempo is the median of this many gaps before; the one after the stretch, of as many after it.
    static let context = 8
    /// How close the tempo after the stretch must be to the one before it: measured on 30/11, within 2% after
    /// beats Apple lost, 10% and more after a real slowing down.
    static let comesBack = 0.05
    /// A gap this far from the tempo, but not off, right before or after a stretch: Apple getting into it and out of
    /// it (heard on 30/11: 72 BPM, then 65, 52, 48, 48, 52, 65 and 72 again, where the track stayed at 72).
    static let ramp = 0.07

    public static func repair(_ beats: [Double]) -> [Double] {
        guard beats.count > context + 2, beats.allSatisfy(\.isFinite), zip(beats, beats.dropFirst()).allSatisfy({ $0 < $1 })
        else { return beats }
        let gaps = zip(beats, beats.dropFirst()).map { $1 - $0 }
        var out = [beats[0]]
        var index = 0
        while index < gaps.count {
            guard index >= context / 2 else {
                out.append(beats[index + 1])
                index += 1
                continue
            }
            let tempo = median(gaps[max(0, index - context)..<index])
            func isOff(_ gap: Double) -> Bool { abs(gap / tempo - 1) > offBy }
            guard isOff(gaps[index]) else {
                out.append(beats[index + 1])
                index += 1
                continue
            }
            var end = index
            while end < gaps.count, isOff(gaps[end]), end - index < longestStretch { end += 1 }
            // How far from a whole number of beats `first` to `last` add up to, if they can be mended: they come back
            // to the tempo after `last`, and that whole number is not Apple's.
            func miss(_ first: Int, _ last: Int) -> Double? {
                let span = beats[last] - beats[first]
                let whole = (span / tempo).rounded()
                let after = gaps[last..<min(last + context, gaps.count)]
                guard last < gaps.count, !isOff(gaps[last]), abs(median(after) / tempo - 1) <= comesBack,
                      whole >= 1, abs(span / tempo - whole) <= wholeTolerance, Int(whole) != last - first else { return nil }
                return abs(span / tempo - whole)
            }
            func isRamp(_ gap: Double) -> Bool { abs(gap / tempo - 1) > ramp && !isOff(gap) }
            // The stretch alone, or with the ramps on either side (the one before only if it is still Apple's beat,
            // not one of a stretch mended just before): the one that adds up closer to whole beats.
            let rampBefore = index > 0 && out.count > 1 && out[out.count - 2] == beats[index - 1] && isRamp(gaps[index - 1])
            let rampAfter = end < gaps.count && isRamp(gaps[end])
            let candidates = [(index, end), (rampBefore ? index - 1 : index, rampAfter ? end + 1 : end)]
            let best = candidates.compactMap { pair in miss(pair.0, pair.1).map { (pair, $0) } }.min { $0.1 < $1.1 }?.0
            if let (first, last) = best {
                if first < index { out.removeLast() }
                let span = beats[last] - beats[first]
                let whole = (span / tempo).rounded()
                for part in 1..<Int(whole) { out.append(beats[first] + Double(part) * span / whole) }
                out.append(beats[last])
                index = last
                continue
            }
            // The whole stretch stays: a part of it adding up to whole beats would be chance.
            let last = max(end, index + 1)
            out.append(contentsOf: beats[(index + 1)...last])
            index = last
        }
        return out
    }

    /// Apple's bars on the mended beats: a bar no beat is near any more (it was inside a mended stretch) moves to
    /// the nearest beat, if that is closer than half the gap around it.
    public static func bars(_ bars: [Double], on beats: [Double]) -> [Double] {
        guard beats.count > 1 else { return bars }
        return bars.map { bar in
            var low = 0, high = beats.count - 1
            while low < high {
                let middle = (low + high) / 2
                if beats[middle] < bar { low = middle + 1 } else { high = middle }
            }
            let near = [low - 1, low].filter { beats.indices.contains($0) }
                .min { abs(beats[$0] - bar) < abs(beats[$1] - bar) }!
            let distance = abs(beats[near] - bar)
            let gap = near + 1 < beats.count ? beats[near + 1] - beats[near] : beats[near] - beats[near - 1]
            return distance <= ClickTrack.barTolerance || distance > gap / 2 ? bar : beats[near]
        }
    }

    private static func median(_ values: ArraySlice<Double>) -> Double {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}
