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
        didSet {
            guard index != oldValue else { return }
            still = now()
            arrived = still
            guard slide == .consent else { return }
            asked = true
            onConsent?()
        }
    }

    /// How long the last slide has been left alone before Done closes the window.
    static let settle: TimeInterval = 0.4
    /// And the consent before an answer counts: its text has finished appearing, and it was not a double-click.
    static let consentSettle: TimeInterval = 1
    @ObservationIgnored private let consentWait: TimeInterval
    @ObservationIgnored private var still: TimeInterval
    /// When the slide on screen arrived.
    @ObservationIgnored private var arrived: TimeInterval
    /// The consent has been on screen.
    @ObservationIgnored private var asked = false
    /// The consent is on screen.
    @ObservationIgnored public var onConsent: (() -> Void)?
    @ObservationIgnored private let now: () -> TimeInterval

    /// `doubleClick`: the Mac's double-click interval.
    public init(consent: Bool, consentOnly: Bool = false, doubleClick: TimeInterval = 0.5,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
        consentWait = min(max(Self.consentSettle, doubleClick + 0.2), 2)
        still = now()
        arrived = still
        slides = consentOnly ? [.consent] : WelcomeSlide.allCases.filter { consent || $0 != .consent }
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
    /// Never on the consent, which only its two buttons close.
    public func finish() -> Bool {
        isLast && slide != .consent && leftAlone(for: Self.settle)
    }

    /// Whether a click on Allow or No Thanks is an answer: on the consent, and not from someone still
    /// clicking fast through the slides (they stand where Skip and Next were).
    public func answer() -> Bool {
        slide == .consent && leftAlone(for: consentWait)
    }

    /// Whether the close button (Esc, Command-W) may close the window. Before the consent has been seen it
    /// goes there instead, as Skip does; on it, it closes with no answer, unless it is the same double-click.
    public func close() -> Bool {
        if slide == .consent { return now() - arrived >= consentWait }
        // Seen already, or there is none.
        if asked || !slides.contains(.consent) { return true }
        show(.consent)
        return false
    }

    /// A click too soon starts the wait again.
    private func leftAlone(for wait: TimeInterval) -> Bool {
        let elapsed = now() - still
        still = now()
        return elapsed >= wait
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
