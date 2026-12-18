// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Testing
@testable import StelixCore

/// The tuning the panel shows and the offset the engine plays, as songs come and go.
struct TuningSettingTests {
    @Test func untouchedItFollowsEachSong() {
        var setting = TuningSetting()
        #expect(setting.heard == nil && setting.offset.isZero && !setting.isChosen)
        setting.read(Tuning(cents: -32))
        #expect(setting.heard == HeardTuning(cents: -32) && setting.offset.isZero)
        setting.read(Tuning(cents: 20))
        #expect(setting.heard == HeardTuning(cents: 20) && setting.offset.isZero)
    }

    /// Chosen by hand, the heard tuning stays from song to song, and the offset follows each one.
    @Test func aChosenTuningStaysAcrossSongs() {
        var setting = TuningSetting()
        setting.read(Tuning(cents: -32))
        setting.choose(.at440)
        #expect(setting.isChosen && setting.heard == .at440 && setting.offset == PitchOffset(tenths: 320))
        setting.read(Tuning(cents: 20))
        #expect(setting.heard == .at440 && setting.offset == PitchOffset(tenths: -200))
    }

    /// Between two songs nothing is read: the offset of the song before stays until the new one is read.
    @Test func betweenSongsTheOffsetWaits() {
        var setting = TuningSetting()
        setting.read(Tuning(cents: -32))
        setting.choose(.at440)
        setting.read(nil)
        #expect(setting.heard == .at440 && setting.offset == PitchOffset(tenths: 320))
        setting.choose(HeardTuning(cents: 10))
        #expect(setting.heard == HeardTuning(cents: 10) && setting.offset == PitchOffset(tenths: 320))
        setting.read(Tuning(cents: 5))
        #expect(setting.offset == PitchOffset(tenths: 50))
    }

    @Test func backToTheSong() {
        var setting = TuningSetting()
        setting.read(Tuning(cents: -32))
        setting.choose(.at440)
        setting.backToTheSong()
        #expect(!setting.isChosen && setting.heard == HeardTuning(cents: -32) && setting.offset.isZero)
        setting.read(nil)
        #expect(setting.heard == nil && setting.offset.isZero)
    }

    /// A song at the edge of a semitone can still be heard at the other edge.
    @Test func theWholeBandIsReachableFromAnySong() {
        var setting = TuningSetting()
        setting.read(Tuning(cents: 47))
        setting.choose(HeardTuning(cents: -50))
        #expect(setting.offset == PitchOffset(tenths: -970))
    }
}
