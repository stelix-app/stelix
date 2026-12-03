// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

struct SpeedTests {
    @Test func clampsToTheRange() {
        #expect(Speed(percent: 10).percent == 20)
        #expect(Speed(percent: 210).percent == 200)
        #expect(Speed.normal.percent == 100)
        #expect(Speed.normal.isNormal)
        #expect(!Speed(percent: 95).isNormal)
    }

    /// The arrows step by 5 and snap to the grid: from a typed 82, up is 85 and down is 80.
    @Test func arrowsSnapToTheGrid() {
        #expect(Speed(percent: 82).raised().percent == 85)
        #expect(Speed(percent: 82).lowered().percent == 80)
        #expect(Speed(percent: 80).raised().percent == 85)
        #expect(Speed(percent: 80).lowered().percent == 75)
        #expect(Speed(percent: 124).raised().percent == 125)
        #expect(Speed(percent: 125).raised().percent == 130)
        #expect(Speed(percent: 199).raised().percent == 200)
        #expect(Speed(percent: 200).raised().percent == 200)
        #expect(Speed(percent: 20).lowered().percent == 20)
        #expect(!Speed(percent: 200).canRaise && Speed(percent: 200).canLower)
        #expect(!Speed(percent: 20).canLower && Speed(percent: 20).canRaise)
    }

    @Test(arguments: [("75", 75), ("75%", 75), (" 82 % ", 82), ("50", 50), ("125%", 125), ("150", 150), ("126", 126), ("20", 20), ("200%", 200), ("100", 100)])
    func typedValuesInRange(text: String, percent: Int) {
        #expect(Speed(typed: text)?.percent == percent)
    }

    @Test(arguments: ["19", "201", "7.5", "", "abc", "%", "-75", "+75", "1000", "75%%"])
    func typedValuesRefused(text: String) {
        #expect(Speed(typed: text) == nil)
    }

    @Test func fileTagAndFactor() {
        #expect(Speed.normal.fileTag == nil)
        #expect(Speed(percent: 75).fileTag == "75%")
        #expect(Speed(percent: 125).fileTag == "125%")
        #expect(Speed(percent: 75).factor == 0.75)
        #expect(Speed.normal.factor == 1)
    }

    /// The time pitch moves 512 frames at a time and rounds what they cost in the file to whole frames.
    @Test func theFactorIsOneTheTimePitchCanPlay() {
        for percent in Speed.range {
            let factor = Speed(percent: percent).factor
            #expect((factor * 512).rounded() == factor * 512, "\(percent)")
            #expect(abs(factor - Double(percent) / 100) <= 0.5 / 512, "\(percent)")
        }
    }
}
