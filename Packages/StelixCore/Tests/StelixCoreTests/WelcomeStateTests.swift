// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

@MainActor struct WelcomeStateTests {
    @Test func withoutConsentTheLastIsTheMenuBar() {
        let slides = WelcomeState(consent: false).slides
        #expect(slides.count == 6)
        #expect(slides.last == .menuBar)
    }

    @Test func withConsentItIsTheLast() {
        let slides = WelcomeState(consent: true).slides
        #expect(slides.count == 7)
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
        for _ in 0..<6 {
            state.next()
            seen.append(state.slide)
        }
        #expect(seen == [.hello, .inside, .live, .studio, .controls, .menuBar, .consent])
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
        state.show(.controls)
        #expect(state.slide == .controls)
        state.show(.consent)
        #expect(state.slide == .controls)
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

    /// The two answers stand where Next and Skip were.
    @Test func fastClicksDoNotAnswer() {
        var time = 100.0
        let state = WelcomeState(consent: true, now: { time })
        for _ in 0..<20 {
            time += 0.1
            if state.isLast {
                #expect(!state.answer())
            } else {
                state.next()
            }
        }
        #expect(state.slide == .consent)
        time += WelcomeState.consentSettle
        #expect(state.answer())
    }

    @Test func skipThenAFastClickDoesNotAnswer() {
        var time = 100.0
        let state = WelcomeState(consent: true, now: { time })
        time += 10
        #expect(state.skip())
        time += 0.2
        #expect(!state.answer())
        time += 0.3
        #expect(!state.answer())
        time += WelcomeState.consentSettle
        #expect(state.answer())
    }

    @Test func onlyTheConsentAnswers() {
        var time = 100.0
        let state = WelcomeState(consent: true, now: { time })
        time += 10
        #expect(!state.answer())
        let without = WelcomeState(consent: false, now: { time })
        without.show(.menuBar)
        time += 10
        #expect(!without.answer())
    }

    /// Return, which is Done on the last slide, is not an answer.
    @Test func finishNeverClosesTheConsent() {
        var time = 100.0
        let state = WelcomeState(consent: true, now: { time })
        state.show(.consent)
        time += 10
        #expect(!state.finish())
    }

    @Test func goingBackAndForthStartsTheWaitAgain() {
        var time = 100.0
        let state = WelcomeState(consent: true, now: { time })
        state.show(.consent)
        time += 10
        state.back()
        state.next()
        #expect(!state.answer())
        time += WelcomeState.consentSettle
        #expect(state.answer())
    }

    /// Slower than Done's wait: a double-click on Next, or someone going on at a steady pace, before
    /// the text has even finished appearing.
    @Test(arguments: [0.45, 0.55, 0.7, 0.9]) func aSteadyPaceIsNotAnAnswer(_ pace: Double) {
        var time = 100.0
        let state = WelcomeState(consent: true, now: { time })
        for _ in 0..<20 {
            time += pace
            if state.isLast {
                #expect(!state.answer())
            } else {
                state.next()
            }
        }
        #expect(state.slide == .consent)
    }

    /// A Mac set for slow double-clicks waits as long as one, up to two seconds.
    @Test(arguments: [(0.5, 1.0), (1.5, 1.7), (5.0, 2.0)])
    func theWaitOutlastsADoubleClick(_ interval: Double, _ wait: Double) {
        var time = 100.0
        let state = WelcomeState(consent: true, doubleClick: interval, now: { time })
        state.show(.consent)
        time += wait - 0.01
        #expect(!state.answer())
        time += wait + 0.01
        #expect(state.answer())
    }

    /// Closing before the consent asks it first, as Skip does; on it, closes with no answer.
    @Test(arguments: 0..<6) func closingBeforeTheConsentGoesToIt(_ slide: Int) {
        var time = 100.0
        let state = WelcomeState(consent: true, now: { time })
        for _ in 0..<slide { state.next() }
        time += 10
        #expect(!state.close())
        #expect(state.slide == .consent)
        time += WelcomeState.consentSettle
        #expect(state.close())
        #expect(state.slide == .consent)
    }

    /// A double-click on the close button does not close the question unseen. Going on clicking does
    /// not put it off: nobody is held there.
    @Test func aDoubleClickOnCloseDoesNotCloseTheConsent() {
        var time = 100.0
        let state = WelcomeState(consent: true, now: { time })
        #expect(!state.close())
        time += 0.3
        #expect(!state.close())
        time += 0.6
        #expect(!state.close())
        time += 0.2
        #expect(state.close())
    }

    /// Nor does clicking an answer too soon.
    @Test func anAnswerTooSoonDoesNotPutOffClosing() {
        var time = 100.0
        let state = WelcomeState(consent: true, now: { time })
        state.show(.consent)
        time += 0.9
        #expect(!state.answer())
        time += 0.2
        #expect(state.close())
    }

    @Test func withoutConsentClosingCloses() {
        let state = WelcomeState(consent: false)
        #expect(state.close())
        state.next()
        #expect(state.close())
    }

    @Test func theConsentAloneIsTheOnlySlide() {
        var time = 100.0
        let state = WelcomeState(consent: true, consentOnly: true, now: { time })
        #expect(state.slides == [.consent])
        #expect(!state.canGoBack)
        #expect(state.isLast)
        time += WelcomeState.consentSettle
        #expect(state.answer())
        #expect(state.close())
    }

    @Test func reachingTheConsentIsReportedEachWay() {
        for way: (WelcomeState) -> Void in [
            { for _ in 0..<7 { $0.next() } }, { _ = $0.skip() }, { _ = $0.close() }, { $0.show(.consent) },
        ] {
            let state = WelcomeState(consent: true)
            var seen = 0
            state.onConsent = { seen += 1 }
            way(state)
            #expect(seen == 1)
        }
        let without = WelcomeState(consent: false)
        without.onConsent = { Issue.record("there is none") }
        for _ in 0..<9 { without.next() }
        _ = without.skip()
        _ = without.close()
    }

    /// Seen once, the question does not come back: going back and closing closes.
    @Test func onceAskedClosingClosesFromAnySlide() {
        var time = 100.0
        let state = WelcomeState(consent: true, now: { time })
        _ = state.skip()
        time += 10
        state.back()
        #expect(state.close())
        #expect(state.slide == .menuBar)
    }
}
