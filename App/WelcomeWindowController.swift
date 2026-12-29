// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import StelixCore
import SwiftUI

/// The welcome window (`WelcomeView`): opened once, at the first launch. Its content exists only
/// while it is open: closed, nothing of it stays in memory or moves.
@MainActor final class WelcomeWindowController: NSObject, NSWindowDelegate {
    private let state: WelcomeState
    private let autoInstall: AutoInstallChoice?
    /// Closed, whatever closed it.
    private let onClose: () -> Void
    /// Allow (true) or No Thanks, before the window goes. Closed any other way, there is no answer: the close
    /// button only goes to the consent first, if it has not been seen (`WelcomeState.close`).
    private let onAnswer: (Bool) -> Void
    /// Done, an answer to the consent, or Skip with no consent to go to, after the window is gone.
    private let onDone: () -> Void
    private var window: NSWindow?

    init(state: WelcomeState, autoInstall: AutoInstallChoice?, onClose: @escaping () -> Void, onAnswer: @escaping (Bool) -> Void,
         onDone: @escaping () -> Void) {
        self.state = state
        self.autoInstall = autoInstall
        self.onClose = onClose
        self.onAnswer = onAnswer
        self.onDone = onDone
    }

    /// In front and with the keyboard. `NSApp.activate()` is not enough: the app in front has to yield, and when
    /// Stelix has just been launched it does not, so the window would open without the keyboard.
    func show() {
        guard window == nil else { return }
        let window = makeWindow()
        self.window = window
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        // No ring around the first button.
        window.makeFirstResponder(nil)
    }

    private func finish() {
        guard let window else { return }
        window.close()
        onDone()
    }

    /// The close button, Esc and Command-W.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        state.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window else { return }
        window.contentView = nil
        self.window = nil
        onClose()
        DispatchQueue.main.async { giveBackKeyboard() }
    }

    private func makeWindow() -> NSWindow {
        let window = DialogWindow(
            contentRect: NSRect(origin: .zero, size: WelcomeLayout.window),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true)
        window.holdsKeyboard = true
        window.title = state.slide == .consent ? Copy.welcomeConsentTitle : Copy.welcomeHelloTitle
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(WelcomeBackdrop.color)
        // Over a full-screen app (a DAW) it opens there, not on another Space.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.delegate = self

        let pictures = WelcomePictures(language: Bundle.main.preferredLocalizations.first)
        let hosting = NSHostingView(rootView: WelcomeView(
            state: state, pictures: pictures, autoInstall: autoInstall,
            done: { [weak self] in self?.finish() },
            answer: { [weak self] allowed in
                self?.onAnswer(allowed)
                self?.finish()
            }))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.setContentSize(WelcomeLayout.window)
        return window
    }
}
