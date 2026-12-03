// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import SwiftUI

/// 1. The icon settles, then "Welcome to Stelix".
struct SlideHello: View {
    private static let iconSize: CGFloat = 240
    private static let closeUp: CGFloat = 2.2

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false
    @State private var visible = false

    /// The app's icon at the size it is drawn, whatever size AppKit hands it out at.
    private let icon: Image = {
        let side = Self.iconSize * Self.closeUp * 2
        var rect = CGRect(x: 0, y: 0, width: side, height: side)
        guard let image = NSApp.applicationIconImage,
              let pixels = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        else { return Image(nsImage: NSImage()) }
        return Image(decorative: pixels, scale: 2)
    }()

    var body: some View {
        VStack(spacing: 10) {
            // Drawn at its largest and scaled down: sharp from close up too.
            icon
                .resizable()
                .interpolation(.high)
                .frame(width: Self.iconSize * Self.closeUp, height: Self.iconSize * Self.closeUp)
                .scaleEffect(settled ? 1 / Self.closeUp : 1)
                .opacity(visible ? 1 : 0)
                .frame(width: Self.iconSize, height: Self.iconSize)
                .padding(.bottom, -6)
                .accessibilityHidden(true)
            WelcomeLine(text: Copy.welcomeHelloTitle, size: 36, weight: .bold, tracking: -0.72)
                .accessibilityAddTraits(.isHeader)
                .welcomeRise(WelcomeMotion.out(0.7, after: 1.3))
            WelcomeLine(text: Copy.welcomeHelloText, size: 18, opacity: 0.7, spacing: 3)
                .welcomeRise(WelcomeMotion.out(0.7, after: 1.55))
        }
        .multilineTextAlignment(.center)
        .frame(width: WelcomeLayout.window.width, height: WelcomeLayout.slideHeight)
        .onAppear {
            WelcomeMotion.play(reduceMotion: reduceMotion, WelcomeMotion.settle(1.8)) { settled = true }
            WelcomeMotion.play(reduceMotion: reduceMotion, WelcomeMotion.linear(0.35, after: 0)) { visible = true }
        }
    }
}
