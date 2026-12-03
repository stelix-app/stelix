// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// What Stelix reads of itself and of the Mac for the statistics.
public struct StatsFacts: Equatable, Sendable {
    public let appVersion: String
    public let macOSMajor: Int
    /// As the Mac names it ("Apple M3 Max").
    public let chip: String
    public let memoryBytes: UInt64

    public init(appVersion: String, macOSMajor: Int, chip: String, memoryBytes: UInt64) {
        self.appVersion = appVersion
        self.macOSMajor = macOSMajor
        self.chip = chip
        self.memoryBytes = memoryBytes
    }
}

/// One message of the statistics, in Aptabase's format. A new field here is new information about the
/// user: the texts that ask for consent have to name it, and `StatsCenter.textVersion` goes up.
public struct StatsReport: Sendable {
    private struct Event: Encodable {
        struct System: Encodable {
            let isDebug = false
            let osName = "macOS"
            let osVersion: String
            let appVersion: String
            let sdkVersion = "stelix@1"
            let deviceModel: String
        }

        struct Props: Encodable {
            let memory: String
        }

        let eventName = "active"
        let timestamp: String
        let sessionId: String
        let systemProps: System
        let props: Props
    }

    private let event: Event

    /// `salt`: random, new for each message.
    public init(facts: StatsFacts, date: Date, salt: UInt32) {
        let seconds = UInt64(max(0, date.timeIntervalSince1970))
        event = Event(
            timestamp: ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(seconds))),
            // The format the server checks: the seconds and eight random digits.
            sessionId: String(seconds * 100_000_000 + UInt64(salt % 100_000_000)),
            systemProps: .init(osVersion: String(facts.macOSMajor), appVersion: facts.appVersion,
                               deviceModel: Self.chip(facts.chip)),
            props: .init(memory: Self.memory(facts.memoryBytes)))
    }

    public func json() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Strings and one Bool: there is nothing in it that cannot be encoded.
        return (try? encoder.encode([event])) ?? Data()
    }

    /// The chip's name, or "other" for anything that does not look like an Apple silicon one.
    static func chip(_ name: String) -> String {
        name.wholeMatch(of: /Apple [AM][0-9]{1,2}( Pro| Max| Ultra)?/) == nil ? "other" : name
    }

    /// The memory range, in GB: the first that holds it.
    static func memory(_ bytes: UInt64) -> String {
        for gigabytes: UInt64 in [8, 16, 24, 36] where bytes <= gigabytes << 30 {
            return String(gigabytes)
        }
        return "48+"
    }
}
