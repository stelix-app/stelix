// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

@MainActor struct WelcomeStateTests {
    @Test func withoutConsentTheLastIsTheMenuBar() {
        let slides = WelcomeState(consent: false).slides
        #expect(slides.count == 7)
        #expect(slides.last == .menuBar)
    }

    @Test func withConsentItIsTheLast() {
        let slides = WelcomeState(consent: true).slides
        #expect(slides.count == 8)
        #expect(slides.last == .consent)
    }

    @Test func itStartsFromTheFirst() {
        let state = WelcomeState(consent: false)
        #expect(state.slide == .hello)
        #expect(!state.isLast)
    }

    @Test func nextGoesInOrder() {
        let state = WelcomeState(consent: true)
        var seen: [WelcomeSlide] = [state.slide]
        for _ in 0..<7 {
            state.next()
            seen.append(state.slide)
        }
        #expect(seen == [.hello, .inside, .live, .studio, .controls, .click, .menuBar, .consent])
    }

    @Test func nextNeverPassesTheLast() {
        let state = WelcomeState(consent: false)
        for _ in 0..<20 { state.next() }
        #expect(state.slide == .menuBar)
        #expect(state.isLast)
    }

    @Test func backNeverPassesTheFirst() {
        let state = WelcomeState(consent: false)
        state.back()
        #expect(state.slide == .hello)
        #expect(!state.canGoBack)
    }

    @Test func backGoesToTheSlideBefore() {
        let state = WelcomeState(consent: false)
        state.next()
        state.next()
        #expect(state.canGoBack)
        state.back()
        #expect(state.slide == .inside)
    }

    @Test func skipGoesToTheConsent() {
        let state = WelcomeState(consent: true)
        state.next()
        #expect(state.skip())
        #expect(state.slide == .consent)
    }

    @Test func skipWithoutConsentStaysWhereItIs() {
        let state = WelcomeState(consent: false)
        state.next()
        #expect(!state.skip())
        #expect(state.index == 1)
    }

    @Test func showJumpsToASlideThatExists() {
        let state = WelcomeState(consent: false)
        state.show(.click)
        #expect(state.slide == .click)
        state.show(.consent)
        #expect(state.slide == .click)
    }

    /// Done stands where Next was: someone clicking fast through the slides would close the window
    /// without seeing the last one. Each click too soon starts the wait again.
    @Test func fastClicksDoNotCloseTheLast() {
        var time = 100.0
        let state = WelcomeState(consent: false, now: { time })
        for _ in 0..<20 {
            time += 0.1
            if state.isLast {
                #expect(!state.finish())
            } else {
                state.next()
            }
        }
        #expect(state.slide == .menuBar)
        time += WelcomeState.settle
        #expect(state.finish())
    }

    @Test func onlyTheLastFinishes() {
        var time = 100.0
        let state = WelcomeState(consent: false, now: { time })
        state.next()
        time += 10
        #expect(!state.finish())
    }

    /// Next on the last slide moves nothing, so it does not start the wait again either.
    @Test func nextOnTheLastLeavesDoneReady() {
        var time = 100.0
        let state = WelcomeState(consent: false, now: { time })
        for _ in 0..<6 { state.next() }
        time += WelcomeState.settle
        state.next()
        #expect(state.finish())
    }
}
