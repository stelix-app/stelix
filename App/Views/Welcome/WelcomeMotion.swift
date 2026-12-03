// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import SwiftUI

/// The welcome slides' motion: each element moves once, with its own curve, from a moment counted
/// from the slide's arrival. Nothing repeats and nothing keeps time: a slide that is gone takes its
/// motion with it.
enum WelcomeMotion {
    static func out(_ duration: Double, after delay: Double) -> Animation {
        .timingCurve(0.2, 0.7, 0.2, 1, duration: duration).delay(delay)
    }

    static func soft(_ duration: Double, after delay: Double) -> Animation {
        .timingCurve(0.45, 0.05, 0.2, 1, duration: duration).delay(delay)
    }

    static func ease(_ duration: Double, after delay: Double) -> Animation {
        .timingCurve(0.25, 0.1, 0.25, 1, duration: duration).delay(delay)
    }

    static func linear(_ duration: Double, after delay: Double) -> Animation {
        .linear(duration: duration).delay(delay)
    }

    /// The icon of the first slide.
    static func settle(_ duration: Double) -> Animation {
        .timingCurve(0.22, 0.61, 0.2, 1, duration: duration)
    }

    /// With Reduce Motion everything is already where it ends.
    static func play(reduceMotion: Bool, _ animation: Animation, _ change: () -> Void) {
        if reduceMotion {
            change()
        } else {
            withAnimation(animation, change)
        }
    }
}

extension View {
    /// Fades in while rising by `distance`, once, when it appears.
    func welcomeRise(_ animation: Animation, distance: CGFloat = 14) -> some View {
        modifier(WelcomeRise(animation: animation, distance: distance))
    }
}

private struct WelcomeRise: ViewModifier {
    let animation: Animation
    let distance: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : distance)
            .onAppear { WelcomeMotion.play(reduceMotion: reduceMotion, animation) { shown = true } }
    }
}
