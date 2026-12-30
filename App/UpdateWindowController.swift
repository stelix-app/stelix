// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import StelixCore
import SwiftUI

/// The window of "Stelix 1.2.0 is available" (`UpdateWindow`), of its notes after an update that
/// installed by itself (`WhatsNewView`) or of the donations (`DonationView`), on the same glass as the panel. It opens by itself in front of
/// the other apps without taking the keyboard, or active after a click in Settings
/// (`UpdateCenter.present`). Created once and reused.
@MainActor final class UpdateWindowController: NSObject, NSWindowDelegate {
    private static let cornerRadius: CGFloat = PanelController.cornerRadius

    private let content: (_ close: @escaping () -> Void) -> AnyView
    private let onShow: () -> Void
    private let onClose: () -> Void
    private var window: DialogWindow?
    /// The top edge stays where it is when the content grows or shrinks (download, ready…).
    private var size: CGSize = .zero

    private init(content: @escaping (_ close: @escaping () -> Void) -> AnyView, onShow: @escaping () -> Void = {},
                 onClose: @escaping () -> Void = {}) {
        self.content = content
        self.onShow = onShow
        self.onClose = onClose
    }

    /// The close button counts as Later (`UpdateCenter.windowClosed`).
    convenience init(updates: UpdateCenter) {
        self.init(content: { AnyView(UpdateWindow(updates: updates, language: Self.language, close: $0)) },
                  onShow: { updates.notesShown() }, onClose: { updates.windowClosed() })
    }

    convenience init(whatsNew news: WhatsNew) {
        self.init(content: { AnyView(WhatsNewView(news: news, language: Self.language, close: $0)) })
    }

    /// `onClosed`: once each time it closes, whatever closed it.
    convenience init(donate: @escaping () -> Void, onClosed: @escaping () -> Void) {
        self.init(content: { hide in
            let close = {
                hide()
                onClosed()
            }
            return AnyView(DonationView(
                donate: {
                    donate()
                    close()
                },
                close: close))
        }, onClose: onClosed)
    }

    private static var language: String? { Bundle.main.preferredLocalizations.first }

    func show(activating: Bool) {
        let window: DialogWindow
        if let existing = self.window {
            window = existing
        } else {
            // Centered once, at its real height: afterwards it stays where the user put it.
            window = makeWindow()
            window.center()
        }
        window.holdsKeyboard = activating || window.isVisible && window.holdsKeyboard
        if activating {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
        onShow()
    }

    /// Later and Skip This Version: already put off, so the window just goes.
    /// Also when the version it shows is gone (no newer release any more): an empty window would stay.
    private func hide() {
        window?.orderOut(nil)
        giveBackKeyboard()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        onClose()
        return true
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { giveBackKeyboard() }
    }

    private func makeWindow() -> DialogWindow {
        let window = DialogWindow(
            contentRect: NSRect(x: 0, y: 0, width: UpdateWindow.width, height: 300),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true)
        window.title = Copy.appName
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        // Over a full-screen app (a DAW) it opens there, not on another Space.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.delegate = self

        let root = UpdateWindowRoot(
            content: content { [weak self] in self?.hide() },
            onSize: { [weak self] size in self?.resize(to: size) })
        let hosting = NSHostingView(rootView: root)
        let background = makePanelBackground(content: hosting, cornerRadius: Self.cornerRadius)
        let clip = RoundedClipView(radius: Self.cornerRadius)
        background.frame = clip.bounds
        background.autoresizingMask = [.width, .height]
        clip.addSubview(background)
        window.contentView = clip
        self.window = window
        resize(to: hosting.fittingSize)
        return window
    }

    private func resize(to newSize: CGSize) {
        guard let window, newSize.height > 0 else { return }
        let height = ceil(newSize.height)
        guard height != size.height else { return }
        size = CGSize(width: UpdateWindow.width, height: height)
        var frame = window.frame
        frame.origin.y += frame.height - height
        frame.size = size
        window.setFrame(frame, display: true)
        DispatchQueue.main.async { [weak window] in window?.invalidateShadow() }
    }

    fileprivate static var contentInsets: EdgeInsets {
        // The title bar (traffic lights) is SwiftUI's top safe area, already above this inset.
        EdgeInsets(top: Tokens.spaceS, leading: Tokens.spaceXL,
                   bottom: Tokens.spaceXL, trailing: Tokens.spaceXL)
    }
}

/// Measures the window content and reports it, as `PanelRoot` does for the panel.
private struct UpdateWindowRoot: View {
    let content: AnyView
    let onSize: (CGSize) -> Void

    var body: some View {
        content
            .padding(UpdateWindowController.contentInsets)
            .frame(width: UpdateWindow.width)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
    }
}
