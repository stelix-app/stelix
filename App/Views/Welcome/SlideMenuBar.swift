// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import StelixCore
import SwiftUI

/// 6. From close to Stelix's icon, the menu bar gets smaller; then the panel opens under it.
struct SlideMenuBar: View {
    let pictures: WelcomePictures
    let autoInstall: AutoInstallChoice?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var away = false
    @State private var open = false
    @State private var bar = MenuBar()

    /// The bar is drawn large and scaled down: sharp from close up too.
    private static let small: CGFloat = 0.31
    private static let stage = WelcomeLayout.stage

    var body: some View {
        let iconX = Self.stage.width - (MenuBar.width - bar.iconCenter) * Self.small
        let panelX = max(30, min(Self.stage.width - 400, iconX - WelcomeLayout.captureWidth / 2))
        WelcomeText(slide: .menuBar) {
            if let autoInstall {
                checkbox(autoInstall)
                    .padding(.top, 6)
                    .welcomeRise(WelcomeMotion.out(0.7, after: 0.43))
            }
        }
        WelcomeStage {
            WelcomePicture(pictures: pictures, name: "original")
                .scaleEffect(open ? 1 : 0.92, anchor: UnitPoint(x: (iconX - panelX) / WelcomeLayout.captureWidth, y: 0))
                .offset(y: open ? 0 : -8)
                .opacity(open ? 1 : 0)
                .offset(x: panelX, y: 54)
            bar
                .scaleEffect(away ? Self.small : 1, anchor: .topLeading)
                .offset(x: away ? Self.stage.width - MenuBar.width * Self.small : Self.stage.width / 2 - bar.iconCenter,
                        y: away ? 34 : (Self.stage.height - MenuBar.height) / 2)
                .opacity(visible ? 1 : 0)
        }
        .onAppear {
            let play = { WelcomeMotion.play(reduceMotion: reduceMotion, $0, $1) }
            play(WelcomeMotion.ease(0.684, after: 0.15)) { visible = true }
            play(WelcomeMotion.soft(2.432, after: 1.518)) { away = true }
            play(WelcomeMotion.out(1, after: 3.3)) { open = true }
        }
    }

    /// Empty until the user checks it: the updates never install by themselves without that.
    private func checkbox(_ choice: AutoInstallChoice) -> some View {
        Toggle(isOn: Binding(get: { choice.isOn }, set: { choice.isOn = $0 })) {
            VStack(alignment: .leading, spacing: 3) {
                WelcomeLine(text: Copy.welcomeUpdates, size: 13.5)
                WelcomeLine(text: Copy.welcomeUpdatesHint, size: 12, opacity: 0.45, spacing: 2)
            }
        }
        .toggleStyle(.checkbox)
    }
}

/// The right end of the Mac's menu bar: Stelix's icon, a few of the system's, date and time.
private struct MenuBar: View {
    static let width: CGFloat = 1700
    static let height: CGFloat = 100
    private static let gap: CGFloat = 58
    private static let trailing: CGFloat = 80
    private static let stelixWidth: CGFloat = 60
    private static let icons: [(name: String, width: CGFloat, size: CGFloat)] = [
        ("wifi", 66, 50), ("battery.100percent", 100, 58), ("magnifyingglass", 66, 45), ("switch.2", 66, 46),
    ]

    private let clock: String
    private let clockWidth: CGFloat

    init() {
        let now = Date.now
        let day = now.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        clock = day.replacingOccurrences(of: ",", with: "") + " " + now.formatted(date: .omitted, time: .shortened)
        let font = NSFont.systemFont(ofSize: 46, weight: .medium)
        clockWidth = ceil((clock as NSString).size(withAttributes: [.font: font]).width)
    }

    /// The middle of Stelix's icon.
    var iconCenter: CGFloat {
        let icons = Self.icons.reduce(0) { $0 + $1.width + Self.gap }
        return Self.width - Self.trailing - clockWidth - icons - Self.gap - Self.stelixWidth / 2
    }

    var body: some View {
        HStack(spacing: Self.gap) {
            symbol("waveform", width: Self.stelixWidth, size: 45)
            ForEach(Self.icons, id: \.name) { symbol($0.name, width: $0.width, size: $0.size) }
            Text(clock)
                .font(.system(size: 46, weight: .medium))
                .frame(width: clockWidth)
                .fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.trailing, Self.trailing)
        .frame(width: Self.width, height: Self.height, alignment: .trailing)
        .background(Color(red: 42 / 255, green: 42 / 255, blue: 48 / 255))
    }

    private func symbol(_ name: String, width: CGFloat, size: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .medium))
            .frame(width: width)
    }
}
