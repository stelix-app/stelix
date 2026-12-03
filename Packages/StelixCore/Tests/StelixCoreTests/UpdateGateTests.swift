// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

@MainActor struct UpdateGateTests {
    final class Fixture {
        var wanted = true
        var opened: [UpdateCenter.Presentation] = []
    }

    private func make() -> (UpdateGate, Fixture) {
        let fixture = Fixture()
        return (UpdateGate(isWanted: { fixture.wanted }, open: { fixture.opened.append($0) }), fixture)
    }

    @Test func withoutWelcomeItOpensAtOnce() {
        let (gate, fixture) = make()
        gate.present(.automatic)
        #expect(fixture.opened == [.automatic])
    }

    @Test func anAutomaticOneWaits() {
        let (gate, fixture) = make()
        gate.hold()
        gate.present(.automatic)
        #expect(fixture.opened.isEmpty)
        gate.release()
        #expect(fixture.opened == [.automatic])
    }

    /// Found twice while the welcome window is open: one window.
    @Test func twoAutomaticOnesOpenOnce() {
        let (gate, fixture) = make()
        gate.hold()
        gate.present(.automatic)
        gate.present(.automatic)
        gate.release()
        #expect(fixture.opened == [.automatic])
    }

    @Test func aRequestedWindowDoesNotWait() {
        let (gate, fixture) = make()
        gate.hold()
        gate.present(.requested)
        #expect(fixture.opened == [.requested])
    }

    @Test func aHeldUpdateNoLongerWantedStaysClosed() {
        let (gate, fixture) = make()
        gate.hold()
        gate.present(.automatic)
        fixture.wanted = false
        gate.release()
        #expect(fixture.opened.isEmpty)
    }

    @Test func aRequestedOneClearsTheHeldOne() {
        let (gate, fixture) = make()
        gate.hold()
        gate.present(.automatic)
        gate.present(.requested)
        gate.release()
        #expect(fixture.opened == [.requested])
    }

    @Test func releaseWithNothingHeldDoesNothing() {
        let (gate, fixture) = make()
        gate.hold()
        gate.release()
        #expect(fixture.opened.isEmpty)
    }

    /// The welcome window closed, the next one found opens at once, and a second release opens nothing.
    @Test func afterReleaseItNoLongerWaits() {
        let (gate, fixture) = make()
        gate.hold()
        gate.present(.automatic)
        gate.release()
        gate.release()
        gate.present(.automatic)
        #expect(fixture.opened == [.automatic, .automatic])
    }
}
