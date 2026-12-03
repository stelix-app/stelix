// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

/// Keeps the update window from opening by itself over the welcome window: it waits for that to
/// close, and opens only if it is still wanted by then. One the user asks for opens at once.
@MainActor public final class UpdateGate {
    private let isWanted: @MainActor () -> Bool
    private let open: @MainActor (UpdateCenter.Presentation) -> Void
    private var holding = false
    private var waiting = false

    public init(isWanted: @escaping @MainActor () -> Bool,
                open: @escaping @MainActor (UpdateCenter.Presentation) -> Void) {
        self.isWanted = isWanted
        self.open = open
    }

    /// The welcome window opens.
    public func hold() {
        holding = true
    }

    public func present(_ how: UpdateCenter.Presentation) {
        if holding, how == .automatic {
            waiting = true
            return
        }
        waiting = false
        open(how)
    }

    /// The welcome window is closed.
    public func release() {
        holding = false
        guard waiting else { return }
        waiting = false
        if isWanted() { open(.automatic) }
    }
}
