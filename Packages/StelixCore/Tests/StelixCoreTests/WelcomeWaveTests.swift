// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

struct WelcomeWaveTests {
    static let expected: [(WelcomeWave, Int, [Double])] = [
        (.mix, 11, [0.3999, 0.3518, 0.6876, 0.6367]),
        (.vocals, 3, [0.2423, 0.4120, 0.2556, 0.0230]),
        (.drums, 4, [0.7368, 0.4076, 0.2067, 0.0969]),
        (.bass, 5, [0.3186, 0.3442, 0.5198, 0.4219]),
        (.other, 6, [0.2542, 0.3259, 0.2889, 0.2493]),
    ]

    @Test(arguments: expected) func itIsTheSameWaveEveryTime(wave: WelcomeWave, seed: Int, values: [Double]) {
        let heights = wave.heights(seed: seed)
        for (index, value) in zip([0, 1, 84, 169], values) {
            #expect(abs(heights[index] - value) <= 0.0001)
        }
    }

    @Test(arguments: expected) func everyBarFits(wave: WelcomeWave, seed: Int, values: [Double]) {
        #expect(wave.heights(seed: seed).count == 170)
        let heights = wave.heights(seed: seed, count: 37)
        #expect(heights.count == 37)
        #expect(heights.allSatisfy { (0...1).contains($0) })
    }
}
