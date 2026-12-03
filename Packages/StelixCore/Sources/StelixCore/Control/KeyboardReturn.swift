// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

/// With a window closed and nothing of Stelix left to type into, the app the user came from gets the
/// keyboard back instead of nobody having it.
public enum KeyboardReturn {
    /// - Parameter holdingWindows: the visible windows opened with the keyboard. One that opened by
    ///   itself (an update found) does not count: it never took it.
    public static func isDue(active: Bool, panelOpen: Bool, holdingWindows: Int) -> Bool {
        active && !panelOpen && holdingWindows == 0
    }
}
