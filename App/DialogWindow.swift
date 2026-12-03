// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import StelixCore

/// Stelix's windows with a title bar (the update and the welcome one). Stelix has no menu bar of its
/// own, so Esc and ⌘W (close, as the red button) and ⌘Q arrive here.
final class DialogWindow: NSWindow {
    /// Opened in front with the keyboard, not by itself over another app.
    var holdsKeyboard = false

    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }

    /// Esc that nothing in the window took: with nothing focused it comes here, not to `cancelOperation`.
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{1b}" {
            performClose(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "w":
            performClose(nil)
            return true
        case "q":
            NSApp.terminate(nil)
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }
}

/// To the app the user came from, if Stelix has nothing left to type into (`KeyboardReturn`).
@MainActor func giveBackKeyboard() {
    let windows = NSApp.windows.filter(\.isVisible)
    guard KeyboardReturn.isDue(
        active: NSApp.isActive,
        panelOpen: windows.contains { $0 is KeyablePanel },
        holdingWindows: windows.count { ($0 as? DialogWindow)?.holdsKeyboard == true })
    else { return }
    NSApp.deactivate()
}
