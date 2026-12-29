// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import SwiftUI

/// 5. Controls: the box stays still, its contents change. The key, the tuning, the speed, then the
/// click's sounds.
struct SlideControls: View {
    /// Each picture covers the ones before it. With Reduce Motion the last one is there at once.
    private static let changes: [(name: String, after: Double)] = [
        ("controls-transposed", 1.9), ("controls-tuned", 3.6), ("controls-slow", 5.3), ("controls-sound", 7),
    ]

    let pictures: WelcomePictures

    var body: some View {
        WelcomeText(slide: .controls)
        WelcomeStage {
            ZStack {
                WelcomePicture(pictures: pictures, name: "controls-base")
                ForEach(Self.changes, id: \.name) { change in
                    WelcomePicture(pictures: pictures, name: change.name)
                        .modifier(Dissolve(after: change.after))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusControls, style: .circular))
            .welcomeRise(WelcomeMotion.out(0.8, after: 0.2))
            .offset(x: 81, y: 104)
        }
    }
}

/// Fades in where it is, once.
private struct Dissolve: ViewModifier {
    let after: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .onAppear {
                WelcomeMotion.play(reduceMotion: reduceMotion, WelcomeMotion.ease(0.4, after: after)) { shown = true }
            }
    }
}
