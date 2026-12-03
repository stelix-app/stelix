// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import StelixCore
import SwiftUI

/// 2. A wave arrives from the left; a playhead crosses it and leaves its four stems behind.
struct SlideInside: View {
    private static let width: CGFloat = 772
    private static let leading = WelcomeLayout.textLeading
    private static let stems: [(stem: Stem, wave: WelcomeWave)] = [
        (.vocals, .vocals), (.drums, .drums), (.bass, .bass), (.other, .other),
    ]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false
    @State private var split = false
    @State private var playhead = false
    @State private var playheadGone = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            WelcomeLine(text: Copy.welcomeInsideTitle, size: 30, weight: .bold, tracking: -0.6)
                .accessibilityAddTraits(.isHeader)
                .welcomeRise(WelcomeMotion.out(0.7, after: 0.1))
                .offset(x: Self.leading, y: 54)
            Group {
                WelcomeBars(wave: .mix, seed: 11, height: 140, color: Color(red: 0.788, green: 0.788, blue: 0.831))
                    .clipShape(SideCut(leading: split ? 1 : 0, trailing: 1))
                    .clipShape(SideCut(leading: 0, trailing: arrived ? 1 : 0))
                    .opacity(arrived ? 1 : 0)
                    .offset(x: Self.leading, y: 218)
                stemWaves
                    .clipShape(SideCut(leading: 0, trailing: split ? 1 : 0))
                    .offset(x: Self.leading, y: 160)
                Capsule()
                    .fill(.white)
                    .frame(width: 2, height: 300)
                    .opacity(playhead ? 0.9 : 0)
                    .opacity(playheadGone ? 0 : 1)
                    .offset(x: Self.leading + (split ? Self.width : 0), y: 160)
            }
            .accessibilityHidden(true)
        }
        .frame(width: WelcomeLayout.window.width, height: WelcomeLayout.slideHeight, alignment: .topLeading)
        .onAppear {
            let play = { WelcomeMotion.play(reduceMotion: reduceMotion, $0, $1) }
            play(WelcomeMotion.linear(1.316, after: 0.3)) { arrived = true }
            play(WelcomeMotion.linear(0.188, after: 1.898)) { playhead = true }
            play(WelcomeMotion.soft(2.914, after: 2.086)) { split = true }
            play(WelcomeMotion.ease(0.4, after: 5)) { playheadGone = true }
        }
    }

    private var stemWaves: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(Self.stems.enumerated()), id: \.offset) { index, item in
                VStack(alignment: .leading, spacing: 0) {
                    Text(Copy.name(item.stem))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(item.stem.color)
                        .frame(height: 21.6, alignment: .center)
                        .frame(height: 20.3, alignment: .top)
                    WelcomeBars(wave: item.wave, seed: index + 3, height: 50, color: item.stem.color)
                }
                .offset(y: CGFloat(index) * 74)
            }
        }
        .frame(width: Self.width, height: 300, alignment: .topLeading)
    }
}

/// A drawn wave, 772 pt wide.
private struct WelcomeBars: View {
    let wave: WelcomeWave
    let seed: Int
    let height: CGFloat
    let color: Color

    var body: some View {
        Canvas { context, size in
            let heights = wave.heights(seed: seed)
            let step = size.width / CGFloat(heights.count)
            var bars = Path()
            for (index, value) in heights.enumerated() {
                let bar = max(2, size.height * value)
                bars.addRoundedRect(in: CGRect(x: CGFloat(index) * step, y: (size.height - bar) / 2,
                                               width: step * 0.55, height: bar),
                                    cornerSize: CGSize(width: 1.2, height: 1.2))
            }
            context.fill(bars, with: .color(color))
        }
        .frame(width: 772, height: height)
    }
}

/// Cuts a view at its sides, leaving what is between the two fractions of its width.
private struct SideCut: Shape {
    var leading: CGFloat
    var trailing: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(leading, trailing) }
        set {
            leading = newValue.first
            trailing = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX + leading * rect.width, y: rect.minY - 10,
                    width: max(0, trailing - leading) * rect.width, height: rect.height + 20))
    }
}
