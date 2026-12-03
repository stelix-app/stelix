// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Observation

public enum WelcomeSlide: Int, CaseIterable, Sendable {
    case hello, inside, live, studio, controls, click, menuBar, consent
}

/// The welcome window's slides and the one on screen. Pure: no window, no animation.
@MainActor @Observable public final class WelcomeState {
    /// Without `.consent` where there is nothing to ask consent for.
    public let slides: [WelcomeSlide]
    public private(set) var index = 0 {
        didSet { if index != oldValue { still = now() } }
    }

    /// How long the last slide has been left alone before Done closes the window.
    static let settle: TimeInterval = 0.4
    @ObservationIgnored private var still: TimeInterval
    @ObservationIgnored private let now: () -> TimeInterval

    public init(consent: Bool, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
        still = now()
        slides = WelcomeSlide.allCases.filter { consent || $0 != .consent }
    }

    public var slide: WelcomeSlide { slides[index] }
    public var canGoBack: Bool { index > 0 }
    public var isLast: Bool { index == slides.count - 1 }

    public func next() {
        if !isLast { index += 1 }
    }

    public func back() {
        if canGoBack { index -= 1 }
    }

    /// Whether Done may close the window: on the last slide, and not while someone who clicked fast
    /// through the others is still clicking (Done stands where Next was).
    public func finish() -> Bool {
        guard isLast else { return false }
        let elapsed = now() - still
        still = now()
        return elapsed >= Self.settle
    }

    /// True if it went to the consent; false if there is none to go to, and the caller closes the window.
    public func skip() -> Bool {
        guard slides.contains(.consent) else { return false }
        show(.consent)
        return true
    }

    /// Jumps to a slide, if this window has it.
    public func show(_ slide: WelcomeSlide) {
        if let found = slides.firstIndex(of: slide) { index = found }
    }
}
