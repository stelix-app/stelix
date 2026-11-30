// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import StelixCore
import SwiftUI

/// The three presets as one glass capsule (`GlassSegments`): it reads as one choice, not three buttons. With a
/// hand-made mix none is lit. In Live and Studio.
struct PresetBar: View {
    let selected: Preset?
    let onSelect: (Preset) -> Void

    var body: some View {
        GlassSegments(items: Preset.allCases, selected: selected, title: Copy.name, onSelect: onSelect)
    }
}
