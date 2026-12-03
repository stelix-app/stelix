// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import StelixCore
import SwiftUI

/// The consent to the statistics: what is shared, with whom, and how to change one's mind. Nothing moves.
struct SlideConsent: View {
    var body: some View {
        VStack(spacing: 13) {
            WelcomeLine(text: WelcomeSlide.consent.title, size: 30, weight: .bold, tracking: -0.6)
                .accessibilityAddTraits(.isHeader)
                .welcomeRise(WelcomeMotion.ease(0.35, after: 0), distance: 0)
            WelcomeLine(text: Copy.welcomeConsentText, size: 15, opacity: 0.77, spacing: 3)
                .welcomeRise(WelcomeMotion.ease(0.35, after: 0.06), distance: 0)
            WelcomeLine(text: Copy.welcomeConsentPrivate, size: 15, opacity: 0.77, spacing: 3)
                .welcomeRise(WelcomeMotion.ease(0.35, after: 0.12), distance: 0)
            WelcomeLine(text: Copy.welcomeConsentChange, size: 15, opacity: 0.77, spacing: 3)
                .welcomeRise(WelcomeMotion.ease(0.35, after: 0.18), distance: 0)
            VStack(spacing: 3) {
                WelcomeLine(text: Copy.statsLegal, size: 11.5, opacity: 0.5, spacing: 2.5)
                StatsPrivacyLink()
                    .font(.system(size: 11.5))
            }
            .welcomeRise(WelcomeMotion.ease(0.35, after: 0.24), distance: 0)
        }
        .multilineTextAlignment(.center)
        .padding(.top, 24)
        .padding(.horizontal, 150)
        .frame(width: WelcomeLayout.window.width, height: WelcomeLayout.slideHeight)
    }
}
