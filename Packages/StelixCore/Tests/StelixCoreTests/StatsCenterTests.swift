// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Synchronization
import Testing
@testable import StelixCore

@MainActor @Suite(.timeLimit(.minutes(1))) struct StatsCenterTests {
    nonisolated static let start = Date(timeIntervalSince1970: 1_796_292_000)
    nonisolated static let hour: TimeInterval = 3600
    nonisolated static let day: TimeInterval = 24 * hour

    final class Sender: StatsSender, @unchecked Sendable {
        let bodies = Mutex<[Data]>([])
        let fails = Mutex(false)
        /// While true the answer does not arrive, not even to a cancelled send, as a server that hangs.
        let hangs = Mutex(false)
        let cancelled = Mutex(0)
        var count: Int { bodies.withLock { $0.count } }

        func send(_ body: Data) async throws {
            bodies.withLock { $0.append(body) }
            await withTaskCancellationHandler {
                while hangs.withLock({ $0 }) { await Self.pause() }
            } onCancel: {
                cancelled.withLock { $0 += 1 }
            }
            if fails.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
        }

        /// A pause that cancelling does not cut short.
        private static func pause() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.002) { continuation.resume() }
            }
        }
    }

    @MainActor final class Bench {
        let defaults: UserDefaults = MemoryDefaults()
        let sender = Sender()
        var time = StatsCenterTests.start
        var facts = StatsReportTests.facts

        func make() -> StatsCenter {
            StatsCenter(sender: sender, facts: { self.facts }, defaults: defaults, now: { self.time }, salt: { 7 })
        }
    }

    @Test func withoutAnAnswerNothingIsSent() async {
        let bench = Bench()
        let stats = bench.make()
        await stats.sendIfDue()
        #expect(bench.sender.count == 0)
        #expect(!stats.isOn)
        #expect(!stats.answered)
        #expect(bench.defaults.object(forKey: StatsCenter.lastTryKey) == nil)
    }

    @Test func noSendsNothing() async {
        let bench = Bench()
        let stats = bench.make()
        stats.answer(false)
        bench.time += 30 * Self.day
        await stats.sendIfDue()
        #expect(bench.sender.count == 0)
        #expect(!stats.isOn)
        #expect(stats.answered)
    }

    @Test func yesSendsAtOnce() async {
        let bench = Bench()
        let stats = bench.make()
        stats.answer(true)
        await stats.settled()
        #expect(stats.isOn)
        #expect(stats.answered)
        #expect(bench.sender.bodies.withLock { $0 }
            == [StatsReport(facts: StatsReportTests.facts, date: Self.start, salt: 7).json()])
        #expect(bench.defaults.object(forKey: StatsCenter.lastSentKey) as? Date == Self.start)
    }

    @Test func neverTwiceInSevenDays() async {
        let bench = Bench()
        let stats = bench.make()
        stats.answer(true)
        await stats.settled()
        bench.time = Self.start + 7 * Self.day - Self.hour
        await stats.sendIfDue()
        #expect(bench.sender.count == 1)
        bench.time = Self.start + 7 * Self.day
        await stats.sendIfDue()
        #expect(bench.sender.count == 2)
    }

    @Test func aFailureWaitsADay() async {
        let bench = Bench()
        let stats = bench.make()
        bench.sender.fails.withLock { $0 = true }
        stats.answer(true)
        await stats.settled()
        #expect(bench.sender.count == 1)
        #expect(bench.defaults.object(forKey: StatsCenter.lastSentKey) == nil)
        bench.sender.fails.withLock { $0 = false }
        bench.time = Self.start + Self.day - Self.hour
        await stats.sendIfDue()
        #expect(bench.sender.count == 1)
        bench.time = Self.start + Self.day
        await stats.sendIfDue()
        #expect(bench.sender.count == 2)
        #expect(bench.defaults.object(forKey: StatsCenter.lastSentKey) as? Date == bench.time)
    }

    /// A clock that was ahead when the message left would stop them until then.
    @Test func aClockThatWentBackIsDue() async {
        let bench = Bench()
        let stats = bench.make()
        stats.answer(true)
        await stats.settled()
        bench.time = Self.start - 30 * Self.day
        await stats.sendIfDue()
        #expect(bench.sender.count == 2)
    }

    @Test func revokingStopsAndForgetsTheDates() async {
        let bench = Bench()
        let stats = bench.make()
        stats.answer(true)
        await stats.settled()
        stats.answer(false)
        #expect(!stats.isOn)
        #expect(bench.defaults.object(forKey: StatsCenter.lastSentKey) == nil)
        #expect(bench.defaults.object(forKey: StatsCenter.lastTryKey) == nil)
        bench.time += 30 * Self.day
        await stats.sendIfDue()
        #expect(bench.sender.count == 1)
    }

    @Test func revokingMidSendLeavesNothing() async {
        let bench = Bench()
        let stats = bench.make()
        bench.sender.hangs.withLock { $0 = true }
        stats.answer(true)
        while bench.sender.count == 0 { await Task.yield() }
        stats.answer(false)
        #expect(bench.sender.cancelled.withLock { $0 } == 1)
        // The answer arrives anyway, and late.
        bench.sender.hangs.withLock { $0 = false }
        await stats.settled()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(bench.defaults.object(forKey: StatsCenter.lastSentKey) == nil)
        #expect(bench.defaults.object(forKey: StatsCenter.lastTryKey) == nil)
    }

    /// Off before the message had time to leave.
    @Test func revokingAtOnceSendsNothing() async {
        let bench = Bench()
        let stats = bench.make()
        stats.answer(true)
        stats.answer(false)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(bench.sender.count == 0)
    }

    @Test func yesAgainSendsAtOnce() async {
        let bench = Bench()
        let stats = bench.make()
        stats.answer(true)
        await stats.settled()
        stats.answer(false)
        stats.answer(true)
        await stats.settled()
        #expect(bench.sender.count == 2)
    }

    /// Off and on while the first message hangs: the second one is the one that counts.
    @Test func yesAgainMidSendSendsTheNewOne() async {
        let bench = Bench()
        let stats = bench.make()
        bench.sender.hangs.withLock { $0 = true }
        stats.answer(true)
        while bench.sender.count == 0 { await Task.yield() }
        stats.answer(false)
        bench.time += Self.hour
        stats.answer(true)
        while bench.sender.count == 1 { await Task.yield() }
        bench.sender.hangs.withLock { $0 = false }
        await stats.settled()
        #expect(bench.sender.count == 2)
        #expect(bench.defaults.object(forKey: StatsCenter.lastSentKey) as? Date == bench.time)
    }

    /// The same answer twice is not a second message.
    @Test func yesTwiceSendsOnce() async {
        let bench = Bench()
        let stats = bench.make()
        stats.answer(true)
        stats.answer(true)
        await stats.settled()
        stats.answer(true)
        await stats.settled()
        #expect(bench.sender.count == 1)
    }

    /// The texts changed since: the yes was to something else. Nobody is asked again, the setting is off.
    @Test func anOldYesIsOffAndStillAnswered() async {
        let bench = Bench()
        bench.defaults.set(["version": StatsCenter.textVersion - 1, "allowed": true, "date": Self.start],
                           forKey: StatsCenter.consentKey)
        let stats = bench.make()
        #expect(!stats.isOn)
        #expect(stats.answered)
        await stats.sendIfDue()
        #expect(bench.sender.count == 0)
    }

    @Test func anOldNoStaysNo() {
        let bench = Bench()
        bench.defaults.set(["version": StatsCenter.textVersion - 1, "allowed": false, "date": Self.start],
                           forKey: StatsCenter.consentKey)
        let stats = bench.make()
        #expect(!stats.isOn)
        #expect(stats.answered)
    }

    /// A yes to texts newer than this version of Stelix (an older one put back) was to something else too.
    @Test func aYesToNewerTextsIsOff() {
        let bench = Bench()
        bench.defaults.set(["version": StatsCenter.textVersion + 1, "allowed": true, "date": Self.start],
                           forKey: StatsCenter.consentKey)
        #expect(!bench.make().isOn)
    }

    @Test func twoChecksTogetherSendOnce() async {
        let bench = Bench()
        let stats = bench.make()
        stats.answer(true)
        async let first: Void = stats.sendIfDue()
        async let second: Void = stats.sendIfDue()
        _ = await (first, second)
        await stats.settled()
        #expect(bench.sender.count == 1)
    }

    @Test func theAnswerAndTheDatesSurviveARestart() async {
        let bench = Bench()
        let first = bench.make()
        first.answer(true)
        await first.settled()
        bench.time += Self.day
        let second = bench.make()
        #expect(second.isOn)
        #expect(second.answered)
        await second.sendIfDue()
        #expect(bench.sender.count == 1)
        let saved = bench.defaults.dictionary(forKey: StatsCenter.consentKey)
        #expect(saved?["date"] as? Date == Self.start)
        #expect(saved?["version"] as? Int == StatsCenter.textVersion)
        #expect(saved?["allowed"] as? Bool == true)
        #expect(saved?.count == 3)
    }

    @Test func aBrokenSavedAnswerCountsAsNone() async {
        for broken: Any in ["yes", ["allowed": true], ["version": 1], ["version": "1", "allowed": true]] {
            let bench = Bench()
            bench.defaults.set(broken, forKey: StatsCenter.consentKey)
            let stats = bench.make()
            #expect(!stats.isOn)
            #expect(!stats.answered)
            await stats.sendIfDue()
            #expect(bench.sender.count == 0)
        }
    }

    @Test func factsAreReadAtEachSend() async {
        let bench = Bench()
        let stats = bench.make()
        stats.answer(true)
        await stats.settled()
        bench.facts = StatsFacts(appVersion: "1.3.0", macOSMajor: 28, chip: "Apple M5", memoryBytes: 16 << 30)
        bench.time += 7 * Self.day
        await stats.sendIfDue()
        let last = bench.sender.bodies.withLock { $0.last }
        #expect(last == StatsReport(facts: bench.facts, date: bench.time, salt: 7).json())
    }
}
