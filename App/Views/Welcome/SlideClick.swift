// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import SwiftUI

/// 6. Click: from its track down to the Controls, then from Rhythm to Sound.
struct SlideClick: View {
    /// The pictures start 340 pt down the panel.
    private static let top: CGFloat = 340

    let pictures: WelcomePictures
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var down = false
    @State private var sound = false

    var body: some View {
        WelcomeText(slide: .click)
        WelcomeStage {
            ZStack {
                WelcomePicture(pictures: pictures, name: "click")
                WelcomePicture(pictures: pictures, name: "sound").opacity(sound ? 1 : 0)
            }
            .welcomeCamera(x: 203, y: (down ? 762 : 570) - Self.top, scale: 1.1)
            .opacity(visible ? 1 : 0)
        }
        .onAppear {
            let play = { WelcomeMotion.play(reduceMotion: reduceMotion, $0, $1) }
            play(WelcomeMotion.ease(0.8, after: 0.2)) { visible = true }
            play(WelcomeMotion.soft(2.2, after: 2.3)) { down = true }
            play(WelcomeMotion.ease(0.5, after: 6)) { sound = true }
        }
    }
}
