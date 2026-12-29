// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import StelixCore
import SwiftUI

/// The welcome window: the slide on screen and, under it, Back, the dots, Skip and Next; under the consent,
/// its two answers.
/// Return goes on, the arrows go back and forth.
struct WelcomeView: View {
    let state: WelcomeState
    let pictures: WelcomePictures
    /// Nil where there is no checkbox to show.
    let autoInstall: AutoInstallChoice?
    /// Done, or Skip with no consent to go to: the window closes and the panel opens.
    let done: () -> Void
    /// Allow or No Thanks: the same, with the answer.
    let answer: (Bool) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            WelcomeBackdrop()
            WelcomeSlideView(slide: state.slide, pictures: pictures, autoInstall: autoInstall)
                // The slide that goes takes its motion with it.
                .id(state.slide)
                .transition(.identity)
            bar
                .frame(height: WelcomeLayout.barHeight)
                .frame(maxHeight: .infinity, alignment: .bottom)
            arrows
        }
        .frame(width: WelcomeLayout.window.width, height: WelcomeLayout.window.height)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onChange(of: state.slide) { _, slide in announce(slide) }
        .task {
            // After VoiceOver has said which window this is.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled, !state.canGoBack { announce(state.slide) }
        }
    }

    private func announce(_ slide: WelcomeSlide) {
        var lines = [slide.spoken]
        // The checkbox is part of what the slide offers: Return would pass it by unheard.
        if slide == .menuBar, autoInstall != nil { lines += [Copy.welcomeUpdates, Copy.welcomeUpdatesHint] }
        var spoken = AttributedString(lines.joined(separator: "\n"))
        spoken.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(spoken).post()
    }

    private var bar: some View {
        HStack(spacing: 0) {
            HStack {
                if state.canGoBack {
                    Button { state.back() } label: { Text(Copy.welcomeBack).stelixButtonLabel().padding(.horizontal, 6) }
                        .stelixGlassButton()
                }
            }
            .frame(width: 230, alignment: .leading)
            Spacer(minLength: 0)
            dots
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if state.slide == .consent {
                    answerButton(Copy.welcomeConsentNo, false)
                    answerButton(Copy.welcomeConsentAllow, true)
                } else {
                    forwardButtons
                }
            }
            .frame(width: 230, alignment: .trailing)
        }
        .controlSize(.large)
        .padding(.horizontal, 28)
    }

    @ViewBuilder private var forwardButtons: some View {
        if !state.isLast {
            Button { if !state.skip() { done() } } label: {
                Text(Copy.welcomeSkip)
                    .stelixButtonLabel()
                    .padding(.horizontal, Tokens.spaceS)
                    .frame(height: Tokens.buttonHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.55))
        }
        Button(action: forward) { Text(forwardTitle).stelixButtonLabel().padding(.horizontal, 6) }
            .stelixGlassButton(prominent: true)
            .keyboardShortcut(.defaultAction)
    }

    /// The two answers weigh the same: same look, same size, and neither is Return.
    private func answerButton(_ title: String, _ allowed: Bool) -> some View {
        Button { if state.answer() { answer(allowed) } } label: {
            Text(title).stelixButtonLabel().frame(width: 80)
        }
        .stelixGlassButton()
    }

    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(state.slides.count > 1 ? state.slides : [], id: \.self) { slide in
                Circle()
                    .fill(.white.opacity(slide == state.slide ? 1 : 0.22))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityHidden(true)
    }

    /// Never on screen: they give the arrows something to press.
    private var arrows: some View {
        Group {
            Button("") { state.back() }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { state.next() }.keyboardShortcut(.rightArrow, modifiers: [])
        }
        .buttonStyle(.plain)
        .focusable(false)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private var forwardTitle: String {
        if state.isLast { return Copy.welcomeDone }
        return state.canGoBack ? Copy.welcomeNext : Copy.welcomeStart
    }

    private func forward() {
        if !state.isLast {
            state.next()
        } else if state.finish() {
            done()
        }
    }
}

/// One slide, fading in when it arrives.
private struct WelcomeSlideView: View {
    let slide: WelcomeSlide
    let pictures: WelcomePictures
    let autoInstall: AutoInstallChoice?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch slide {
            case .hello: SlideHello()
            case .inside: SlideInside()
            case .live: SlideLive(pictures: pictures)
            case .studio: SlideStudio(pictures: pictures)
            case .controls: SlideControls(pictures: pictures)
            case .menuBar: SlideMenuBar(pictures: pictures, autoInstall: autoInstall)
            case .consent: SlideConsent()
            }
        }
        .frame(width: WelcomeLayout.window.width, height: WelcomeLayout.slideHeight, alignment: .topLeading)
        .opacity(visible ? 1 : 0)
        .onAppear {
            WelcomeMotion.play(reduceMotion: reduceMotion, WelcomeMotion.ease(0.4, after: 0)) { visible = true }
        }
    }
}
