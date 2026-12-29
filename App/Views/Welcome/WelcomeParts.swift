// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import ImageIO
import StelixCore
import SwiftUI

/// Sizes of the welcome window, in points.
enum WelcomeLayout {
    static let window = CGSize(width: 860, height: 560)
    static let barHeight: CGFloat = 68
    static let slideHeight: CGFloat = window.height - barHeight
    /// Where a slide shows Stelix's windows, on the right.
    static let stage = CGSize(width: 490, height: slideHeight)
    static let textLeading: CGFloat = 44
    static let textWidth: CGFloat = 290
    /// The captures of the panel: 360 pt and the room of its shadow.
    static let captureWidth: CGFloat = 406
}

extension WelcomeSlide {
    var title: String {
        switch self {
        case .hello: Copy.welcomeHelloTitle
        case .inside: Copy.welcomeInsideTitle
        case .live: Copy.modeLive
        case .studio: Copy.modeStudio
        case .controls: Copy.welcomeControlsTitle
        case .menuBar: Copy.welcomeMenuBarTitle
        case .consent: Copy.welcomeConsentTitle
        }
    }

    var text: String {
        switch self {
        case .hello: Copy.welcomeHelloText
        case .live: Copy.welcomeLiveText
        case .studio: Copy.welcomeStudioText
        case .controls: Copy.welcomeControlsText
        case .menuBar: Copy.welcomeMenuBarText
        case .consent: [Copy.welcomeConsentText, Copy.welcomeConsentPrivate, Copy.welcomeConsentChange].joined(separator: "\n")
        case .inside: ""
        }
    }

    var note: String? {
        switch self {
        case .live: Copy.welcomeLiveNote
        case .controls: Copy.welcomeControlsNote
        case .consent: Copy.statsLegal
        default: nil
        }
    }

    /// What VoiceOver says when the slide arrives.
    var spoken: String {
        [title, text, note ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// The window's dark background, with a faint color in each corner.
struct WelcomeBackdrop: View {
    static let color = Color(red: 12 / 255, green: 11 / 255, blue: 16 / 255)

    var body: some View {
        ZStack {
            Self.color
            halo(0xFF375F, 0.18, at: UnitPoint(x: 0.12, y: 0.12), radius: 0.38)
            halo(0xFF9F0A, 0.15, at: UnitPoint(x: 0.92, y: 0.08), radius: 0.36)
            halo(0x40C8E0, 0.15, at: UnitPoint(x: 0.18, y: 0.92), radius: 0.40)
            halo(0x5E5CE6, 0.18, at: UnitPoint(x: 0.78, y: 0.88), radius: 0.42)
        }
        .accessibilityHidden(true)
    }

    /// `radius` is a fraction of the distance to the farthest corner.
    private func halo(_ rgb: Int, _ opacity: Double, at center: UnitPoint, radius: Double) -> some View {
        let color = Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
                          blue: Double(rgb & 255) / 255)
        let size = WelcomeLayout.window
        let farthest = hypot(max(center.x, 1 - center.x) * size.width, max(center.y, 1 - center.y) * size.height)
        return RadialGradient(colors: [color.opacity(opacity), color.opacity(0)], center: center,
                              startRadius: 0, endRadius: farthest * radius)
    }
}

/// A line of the welcome window's text, with room between its lines.
struct WelcomeLine: View {
    let text: String
    let size: CGFloat
    var weight: Font.Weight = .regular
    var opacity: Double = 1
    var tracking: CGFloat = 0
    /// Room between the lines; half of it above the first and below the last.
    var spacing: CGFloat = 0

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: weight))
            .tracking(tracking)
            .lineSpacing(spacing)
            .padding(.vertical, spacing / 2)
            .foregroundStyle(.white.opacity(opacity))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Title, text and note on the left of a slide, one after the other.
struct WelcomeText<Extra: View>: View {
    let slide: WelcomeSlide
    /// What the slide puts under its text.
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceM) {
            WelcomeLine(text: slide.title, size: 30, weight: .bold, tracking: -0.6)
                .accessibilityAddTraits(.isHeader)
                .welcomeRise(WelcomeMotion.out(0.7, after: 0.15))
            WelcomeLine(text: slide.text, size: 15, opacity: 0.65, spacing: 3)
                .welcomeRise(WelcomeMotion.out(0.7, after: 0.29))
            if let note = slide.note {
                WelcomeLine(text: note, size: 12, opacity: 0.45, spacing: 2)
                    .welcomeRise(WelcomeMotion.out(0.7, after: 0.43))
            }
            extra
        }
        .multilineTextAlignment(.leading)
        .frame(width: WelcomeLayout.textWidth, alignment: .leading)
        .frame(height: WelcomeLayout.slideHeight)
        .offset(x: WelcomeLayout.textLeading)
        .frame(width: WelcomeLayout.window.width, alignment: .leading)
    }
}

extension WelcomeText where Extra == EmptyView {
    init(slide: WelcomeSlide) {
        self.init(slide: slide) {}
    }
}

/// The right side of a slide: what is in it fades out toward the text and at the top and bottom.
/// Decorative: VoiceOver reads the text.
struct WelcomeStage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .topLeading) { content }
            .frame(width: WelcomeLayout.stage.width, height: WelcomeLayout.stage.height, alignment: .topLeading)
            .mask { Self.edges }
            .frame(width: WelcomeLayout.window.width, alignment: .trailing)
            .accessibilityHidden(true)
            // Outside the mask a picture is not seen but would still take the clicks meant for the text's side.
            .allowsHitTesting(false)
    }

    /// Three blurred edges, one over the other, drawn once: left 9 %, top 5 %, bottom 10 %.
    private static var edges: some View {
        Canvas { context, size in
            let far: CGFloat = 400
            let edges: [(rect: CGRect, width: CGFloat)] = [
                (CGRect(x: 0.045 * size.width, y: -far, width: size.width + far, height: size.height + 2 * far),
                 0.09 * size.width),
                (CGRect(x: -far, y: 0.025 * size.height, width: size.width + 2 * far, height: size.height + far),
                 0.05 * size.height),
                (CGRect(x: -far, y: -far, width: size.width + 2 * far, height: 0.95 * size.height + far),
                 0.1 * size.height),
            ]
            for (index, edge) in edges.enumerated() {
                context.blendMode = index == 0 ? .normal : .destinationIn
                context.drawLayer { layer in
                    layer.addFilter(.blur(radius: edge.width * 0.29))
                    layer.fill(Path(edge.rect), with: .color(.white))
                }
            }
        }
    }
}

/// A capture of Stelix, in the app's language, already cut to what the slide shows.
/// Nothing in its place if the file is missing (`scripts/check-welcome.sh` says so first).
enum WelcomeCapture {
    static func name(_ base: String, language: String?) -> String {
        "welcome-\(base)-\(language == "it" ? "it" : "en")"
    }
}

/// The captures the slides have shown so far: kept while the window is open, so that going back
/// decodes nothing again.
@MainActor final class WelcomePictures {
    private let language: String?
    private var loaded: [String: CGImage] = [:]

    init(language: String?) {
        self.language = language
    }

    func picture(_ base: String) -> CGImage? {
        let name = WelcomeCapture.name(base, language: language)
        if let image = loaded[name] { return image }
        // Decoded here, before the slide starts to move.
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let url = Bundle.main.url(forResource: "\(name)@2x", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options)
        else { return nil }
        loaded[name] = image
        return image
    }
}

/// One capture at its own size.
struct WelcomePicture: View {
    let pictures: WelcomePictures
    let name: String

    var body: some View {
        if let image = pictures.picture(name) {
            Image(decorative: image, scale: 2).interpolation(.high)
        }
    }
}

extension View {
    /// Looks at what is in the stage: the point (x, y) of the content in the middle, at this scale.
    func welcomeCamera(x: CGFloat, y: CGFloat, scale: CGFloat) -> some View {
        scaleEffect(scale, anchor: .topLeading)
            .offset(x: WelcomeLayout.stage.width / 2 - scale * x, y: WelcomeLayout.stage.height / 2 - scale * y)
    }
}
