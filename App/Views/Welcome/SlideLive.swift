// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import SwiftUI

/// 3. Live: the whole panel, then closer to the stems.
struct SlideLive: View {
    let pictures: WelcomePictures
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var close = false

    var body: some View {
        WelcomeText(slide: .live)
        WelcomeStage {
            WelcomePicture(pictures: pictures, name: "live")
                .welcomeCamera(x: 203, y: close ? 366 : 387, scale: close ? 1.13 : 0.58)
                .opacity(visible ? 1 : 0)
        }
        .onAppear {
            WelcomeMotion.play(reduceMotion: reduceMotion, WelcomeMotion.ease(0.7, after: 0.2)) { visible = true }
            WelcomeMotion.play(reduceMotion: reduceMotion, WelcomeMotion.soft(1.8, after: 1.9)) { close = true }
        }
    }
}
