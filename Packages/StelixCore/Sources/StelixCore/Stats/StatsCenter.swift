// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Observation

/// Sends one message. Lives only in the app (`URLSessionStatsSender`).
public protocol StatsSender: Sendable {
    /// Throws unless the server took it.
    func send(_ body: Data) async throws
}

/// The statistics: nothing leaves before a yes, then one message at once and one a week
/// (`StatsReport`), and turning them off stops them there and then. A failure is silent, and tried
/// again a day later. Exists only where there is a key (`StatsKey`).
///
/// No network here: the sender comes from the app.
@MainActor @Observable public final class StatsCenter {
    /// Goes up when what is sent, or who it goes to, changes: a yes to other texts is not a yes to these.
    public static let textVersion = 1
    static let interval: TimeInterval = 7 * 24 * 3600
    static let retryInterval: TimeInterval = 24 * 3600
    static let consentKey = "stats.consent"
    static let lastSentKey = "stats.lastSent"
    static let lastTryKey = "stats.lastTry"

    private var consent: StatsConsent?

    @ObservationIgnored private let sender: any StatsSender
    @ObservationIgnored private let facts: @MainActor () -> StatsFacts
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let salt: () -> UInt32
    /// The message under way: a second check waits for it instead of sending another.
    @ObservationIgnored private var sending: Task<Void, Never>?

    public init(sender: any StatsSender, facts: @escaping @MainActor () -> StatsFacts, defaults: UserDefaults,
                now: @escaping () -> Date = Date.init,
                salt: @escaping () -> UInt32 = { .random(in: 0..<100_000_000) }) {
        self.sender = sender
        self.facts = facts
        self.defaults = defaults
        self.now = now
        self.salt = salt
        consent = StatsConsent(saved: defaults.dictionary(forKey: Self.consentKey))
    }

    /// A yes to these very texts.
    public var isOn: Bool {
        consent.map { $0.allowed && $0.version == Self.textVersion } ?? false
    }

    /// Yes or no, to these texts or to older ones: nobody is asked again.
    public var answered: Bool { consent != nil }

    /// The buttons of the welcome window, or the toggle in Settings.
    public func answer(_ allowed: Bool) {
        let wasOn = isOn
        let answer = StatsConsent(version: Self.textVersion, allowed: allowed, date: now())
        consent = answer
        defaults.set(answer.saved, forKey: Self.consentKey)
        guard allowed else {
            sending?.cancel()
            sending = nil
            defaults.removeObject(forKey: Self.lastSentKey)
            defaults.removeObject(forKey: Self.lastTryKey)
            return
        }
        if !wasOn { start() }
    }

    /// At launch and every hour: sends if a week has passed since the last message.
    public func sendIfDue() async {
        start()
        await settled()
    }

    /// Waits for the message under way, if there is one.
    func settled() async {
        await sending?.value
    }

    private func start() {
        guard isOn, sending == nil, isPast(Self.lastSentKey, Self.interval), isPast(Self.lastTryKey, Self.retryInterval)
        else { return }
        let date = now()
        defaults.set(date, forKey: Self.lastTryKey)
        let body = StatsReport(facts: facts(), date: date, salt: salt()).json()
        sending = Task { [weak self, sender] in
            guard !Task.isCancelled else { return }
            let sent = (try? await sender.send(body)) != nil
            // Revoked meanwhile: this message no longer counts for anything.
            guard let self, !Task.isCancelled else { return }
            if sent { defaults.set(date, forKey: Self.lastSentKey) }
            sending = nil
        }
    }

    /// A date in the future (a clock that was ahead) is past: it would stop the messages until then.
    private func isPast(_ key: String, _ interval: TimeInterval) -> Bool {
        guard let last = defaults.object(forKey: key) as? Date else { return true }
        let elapsed = now().timeIntervalSince(last)
        return elapsed < 0 || elapsed >= interval
    }
}
