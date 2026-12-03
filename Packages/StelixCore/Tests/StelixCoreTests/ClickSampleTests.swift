// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AVFoundation
import Foundation
import Testing
@testable import StelixCore

/// A sound of the user's, made ready to be a click. Every signal is made here.
struct ClickSampleTests {
    static let rate = ClickSample.sampleRate

    /// A decaying sine of `seconds`, `amplitude` at its start.
    static func hit(seconds: Double = 0.05, frequency: Double = 1000, decay: Double = 0.01, amplitude: Float = 0.8) -> [Float] {
        (0..<Int(seconds * rate)).map { i in
            let t = Double(i) / rate
            return amplitude * Float(cos(2 * .pi * frequency * t) * exp(-t / decay))
        }
    }

    static func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * rate)) }

    /// White noise, the same at every run.
    static func noise(_ seconds: Double, amplitude: Float) -> [Float] {
        var state: UInt64 = 88_172_645_463_325_252
        return (0..<Int(seconds * rate)).map { _ in
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return amplitude * (Float(state % 20_001) / 10_000 - 1)
        }
    }

    static func add(_ a: [Float], _ b: [Float]) -> [Float] {
        (0..<max(a.count, b.count)).map { ($0 < a.count ? a[$0] : 0) + ($0 < b.count ? b[$0] : 0) }
    }

    static func prepare(_ mono: [Float]) throws(ClickSample.Problem) -> ClickSample.Prepared {
        try ClickSample.prepare(planarStereo: mono + mono)
    }

    static func peak(_ samples: some Sequence<Float>) -> Float { samples.map(abs).max() ?? 0 }
    static func milliseconds(_ frames: Int) -> Double { Double(frames) / rate * 1000 }

    /// Where the sound first reaches half its peak, in milliseconds.
    static func attack(_ sample: ClickSample) -> Double {
        sample.samples.firstIndex { abs($0) >= 0.5 }.map(milliseconds) ?? .infinity
    }

    @Test(arguments: [0, 0.2, 1, 2.5])
    func theSilenceBeforeTheHitGoes(seconds: Double) throws {
        let prepared = try Self.prepare(Self.silence(seconds) + Self.hit())
        #expect(Self.attack(prepared.sample) < 0.1)
        #expect(!prepared.cut)
    }

    /// A noise a threshold below the peak would take for the sound: the hit is found, not the noise.
    @Test(arguments: [0.004, 0.015, 0.05] as [Float])
    func theNoiseBeforeTheHitGoes(amplitude: Float) throws {
        let noisy = Self.add(Self.noise(1.5, amplitude: amplitude), Self.silence(1) + Self.hit())
        let prepared = try Self.prepare(noisy)
        #expect(Self.attack(prepared.sample) < 2)
    }

    /// The noise after the hit, known from the one before it, is not part of the click.
    @Test func theNoiseAfterTheHitGoes() throws {
        let prepared = try Self.prepare(Self.add(Self.noise(2, amplitude: 0.015), Self.silence(1) + Self.hit()))
        #expect(prepared.sample.samples.count < Int(0.08 * Self.rate))
        #expect(!prepared.cut)
    }

    /// A breath or a step before the hit, weaker than it.
    @Test func aWeakerSoundWellBeforeTheHitGoes() throws {
        let prepared = try Self.prepare(Self.hit(amplitude: 0.1) + Self.silence(0.3) + Self.hit())
        #expect(Self.attack(prepared.sample) < 0.1)
    }

    /// A sound that swells starts at most 20 ms before its loud point: not late on the beat.
    @Test func aSlowAttackIsNotLate() throws {
        let swell = (0..<Int(0.5 * Self.rate)).map { i in
            let t = Double(i) / Self.rate
            return Float(min(1, t / 0.2) * sin(2 * .pi * 300 * t))
        }
        let sample = try Self.prepare(Self.silence(0.1) + swell).sample
        let loud = sample.samples.firstIndex { abs($0) >= 0.25 }.map(Self.milliseconds) ?? .infinity
        #expect(loud > 10 && loud < 25)
        // Cut into the sound: it starts from nothing, without a jump.
        #expect(abs(sample.samples[0]) < 0.01)
    }

    @Test func atMostThreeTenthsWithAFadeAndItSays() throws {
        let long = Self.hit(seconds: 1.5, frequency: 400, decay: 2)
        let prepared = try Self.prepare(long)
        #expect(prepared.cut)
        #expect(prepared.sample.samples.count == Int(0.3 * Self.rate))
        #expect(abs(prepared.sample.samples.last!) < 0.01)
        #expect(prepared.sample.samples.count > 2000)
        #expect(Self.peak(prepared.sample.samples.suffix(40)) < Self.peak(prepared.sample.samples.suffix(2000)) * 0.2)
        #expect(Self.attack(prepared.sample) < 0.1)
    }

    /// Two hits far apart: the first; the silence after it does not count as a sound cut.
    @Test func theTailOfSilenceGoes() throws {
        let prepared = try Self.prepare(Self.hit() + Self.silence(2))
        #expect(!prepared.cut)
        #expect(Self.attack(prepared.sample) < 0.1)
        #expect(prepared.sample.samples.count <= Int(0.08 * Self.rate))
    }

    @Test(arguments: [0.01, 0.2, 0.9] as [Float])
    func thePeakIsAlwaysOne(amplitude: Float) throws {
        #expect(abs(Self.peak(try Self.prepare(Self.hit(amplitude: amplitude)).sample.samples) - 1) < 0.001)
    }

    /// The two channels in opposite phase would cancel out in the sum.
    @Test func oppositeChannelsDoNotCancel() throws {
        let hit = Self.hit()
        let sample = try ClickSample.prepare(planarStereo: hit + hit.map { -$0 }).sample
        #expect(abs(Self.peak(sample.samples) - 1) < 0.001)
    }

    @Test func aSoundInOneChannelIsTaken() throws {
        let hit = Self.hit()
        let sample = try ClickSample.prepare(planarStereo: hit + [Float](repeating: 0, count: hit.count)).sample
        #expect(Self.attack(sample) < 0.1)
    }

    @Test func noSoundIsRefused() {
        #expect(throws: ClickSample.Problem.silent) { try Self.prepare(Self.silence(1)) }
        #expect(throws: ClickSample.Problem.silent) { try Self.prepare(Self.noise(1, amplitude: 0.0005)) }
        #expect(throws: ClickSample.Problem.silent) { try Self.prepare([]) }
        #expect(throws: ClickSample.Problem.silent) { try Self.prepare([.nan, .infinity]) }
    }

    @Test func tooShortASoundIsRefused() {
        #expect(throws: ClickSample.Problem.tooShort) {
            try Self.prepare(Self.silence(0.5) + [Float](repeating: 0.5, count: Int(0.003 * Self.rate)) + Self.silence(0.5))
        }
    }

    // MARK: - From a file

    static func file(_ mono: [Float], rate: Double, name: String = "sound.wav") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ClickSampleTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try StemFiles.writeWAV(mono + mono, frames: mono.count, sampleRate: rate, to: url)
        return url
    }

    @Test func aFileAtAnotherRateIsRead() throws {
        let rate = 48_000.0
        let mono = [Float](repeating: 0, count: Int(rate)) + (0..<Int(0.05 * rate)).map { i in
            let t = Double(i) / rate
            return 0.5 * Float(cos(2 * .pi * 1000 * t) * exp(-t / 0.01))
        }
        let url = try Self.file(mono, rate: rate)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let prepared = try ClickSample.read(url)
        #expect(Self.attack(prepared.sample) < 1)
        #expect(abs(Self.milliseconds(prepared.sample.samples.count) - 50) < 25)
    }

    @Test func overThreeSecondsIsRefused() throws {
        let url = try Self.file(Self.hit() + Self.silence(3.2), rate: Self.rate)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(throws: ClickSample.Problem.tooLong) { try ClickSample.read(url) }
    }

    @Test func threeSecondsAreTaken() throws {
        let url = try Self.file(Self.silence(2.9) + Self.hit(seconds: 0.1), rate: Self.rate)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(Self.attack(try ClickSample.read(url).sample) < 0.1)
    }

    @Test func whatIsNotAudioIsRefused() throws {
        let url = try Self.file(Self.hit(), rate: Self.rate)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let text = url.deletingLastPathComponent().appending(path: "text.wav")
        try Data("not audio".utf8).write(to: text)
        #expect(throws: ClickSample.Problem.unreadable) { try ClickSample.read(text) }
        #expect(throws: ClickSample.Problem.unreadable) { try ClickSample.read(URL(fileURLWithPath: "/nowhere/x.wav")) }
    }
}
