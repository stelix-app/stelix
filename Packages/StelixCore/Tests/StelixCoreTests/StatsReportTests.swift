// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Testing
@testable import StelixCore

struct StatsReportTests {
    static let facts = StatsFacts(appVersion: "1.2.0", macOSMajor: 27, chip: "Apple M3 Max", memoryBytes: 36 << 30)
    static let date = ISO8601DateFormatter().date(from: "2026-12-03T10:00:00Z")!

    /// The whole message: a field more than these, and the texts that ask for consent are no longer true.
    @Test func theMessageHasTheseFieldsAndNoOther() {
        let json = String(decoding: StatsReport(facts: Self.facts, date: Self.date, salt: 42).json(), as: UTF8.self)
        #expect(json == """
            [{"eventName":"active","props":{"memory":"36"},"sessionId":"179629200000000042",\
            "systemProps":{"appVersion":"1.2.0","deviceModel":"Apple M3 Max","isDebug":false,"osName":"macOS",\
            "osVersion":"27","sdkVersion":"stelix@1"},"timestamp":"2026-12-03T10:00:00Z"}]
            """)
    }

    @Test func theDateIsInUTCWithoutFractions() {
        let json = String(decoding: StatsReport(facts: Self.facts, date: Self.date.addingTimeInterval(0.9), salt: 0).json(),
                          as: UTF8.self)
        #expect(json.contains(#""timestamp":"2026-12-03T10:00:00Z""#))
    }

    /// The last eight digits are the salt: a larger one must not reach the seconds.
    @Test func aLargeSaltStaysInItsDigits() {
        let json = String(decoding: StatsReport(facts: Self.facts, date: Self.date, salt: 4_200_000_001).json(),
                          as: UTF8.self)
        #expect(json.contains(#""sessionId":"179629200000000001""#))
    }

    /// A text with quotes or a line break stays valid JSON.
    @Test func aStrangeVersionIsStillJSON() throws {
        let facts = StatsFacts(appVersion: "1\"\n", macOSMajor: 27, chip: "x", memoryBytes: 1)
        let json = StatsReport(facts: facts, date: Self.date, salt: 0).json()
        #expect(try JSONSerialization.jsonObject(with: json) is [[String: Any]])
    }

    @Test(arguments: ["Apple M1", "Apple M3 Max", "Apple M2 Ultra", "Apple M4 Pro", "Apple M10 Pro", "Apple A18 Pro"])
    func chipsKeepTheirName(_ name: String) {
        #expect(StatsReport.chip(name) == name)
    }

    @Test(arguments: ["", "Intel(R) Core(TM) i7", "Apple M3 Max ", "Apple M3 Max Plus", "Apple processor", "Apple M3\n",
                      "Apple M", "Apple M1000", "VirtualApple @ 2.50GHz"])
    func anythingElseIsOther(_ name: String) {
        #expect(StatsReport.chip(name) == "other")
    }

    @Test(arguments: [(4, "8"), (8, "8"), (12, "16"), (16, "16"), (18, "24"), (24, "24"), (32, "36"), (36, "36"),
                      (37, "48+"), (48, "48+"), (64, "48+"), (128, "48+"), (512, "48+")])
    func memoryIsTheFirstRangeThatHoldsIt(_ gigabytes: UInt64, _ range: String) {
        #expect(StatsReport.memory(gigabytes << 30) == range)
    }
}
