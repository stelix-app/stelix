// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import SwiftUI

/// 4. Studio: the stems' rows come in one after the other, as in the app, then down to Save.
struct SlideStudio: View {
    /// Where each row is in the panel: its top and its height.
    private static let rows: [(top: CGFloat, height: CGFloat)] = [
        (200, 57), (257, 56), (313, 56), (369, 56), (425, 56), (481, 56), (537, 64),
    ]
    private static let height: CGFloat = 1005
    /// What the pictures were cut from: the panel without rows from 90 pt down, the rows from (28, 200).
    private static let panelTop: CGFloat = 90
    private static let rowsOrigin = CGPoint(x: 28, y: 200)

    let pictures: WelcomePictures
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var down = false

    var body: some View {
        WelcomeText(slide: .studio)
        WelcomeStage {
            ZStack(alignment: .topLeading) {
                WelcomePicture(pictures: pictures, name: "studio-empty")
                    .offset(y: Self.panelTop)
                ForEach(Self.rows.indices, id: \.self) { index in
                    let row = Self.rows[index]
                    WelcomePicture(pictures: pictures, name: "studio-rows")
                        .offset(y: Self.rowsOrigin.y - row.top)
                        .frame(width: 350, height: row.height, alignment: .topLeading)
                        .clipped()
                        .welcomeRise(WelcomeMotion.ease(0.25, after: 0.6 + 0.04 * Double(index)), distance: 8)
                        .offset(x: Self.rowsOrigin.x, y: row.top)
                }
            }
            .frame(width: WelcomeLayout.captureWidth, height: Self.height, alignment: .topLeading)
            .offset(y: visible ? 0 : 16)
            .welcomeCamera(x: 203, y: down ? 783 : 342, scale: 1)
            .opacity(visible ? 1 : 0)
        }
        .onAppear {
            WelcomeMotion.play(reduceMotion: reduceMotion, WelcomeMotion.out(0.8, after: 0.2)) { visible = true }
            // Still, it shows the stems: the rows are what the slide is about.
            guard !reduceMotion else { return }
            withAnimation(WelcomeMotion.soft(2.6, after: 4)) { down = true }
        }
    }
}
