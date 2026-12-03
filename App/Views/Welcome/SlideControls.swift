// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import SwiftUI

/// 5. Controls: the box stays still, its values change. Two semitones up, then 80 %.
struct SlideControls: View {
    let pictures: WelcomePictures
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var transposed = false
    @State private var slow = false

    var body: some View {
        WelcomeText(slide: .controls)
        WelcomeStage {
            ZStack {
                WelcomePicture(pictures: pictures, name: "controls-base")
                WelcomePicture(pictures: pictures, name: "controls-transposed").opacity(transposed ? 1 : 0)
                WelcomePicture(pictures: pictures, name: "controls-slow").opacity(slow ? 1 : 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusControls, style: .circular))
            .welcomeRise(WelcomeMotion.out(0.8, after: 0.2))
            .offset(x: 81, y: 130)
        }
        .onAppear {
            WelcomeMotion.play(reduceMotion: reduceMotion, WelcomeMotion.ease(0.4, after: 2)) { transposed = true }
            WelcomeMotion.play(reduceMotion: reduceMotion, WelcomeMotion.ease(0.4, after: 3.7)) { slow = true }
        }
    }
}
