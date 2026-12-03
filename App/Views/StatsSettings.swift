// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import StelixCore
import SwiftUI

/// The statistics in Settings: the toggle, off until a yes, and the same information as the welcome
/// window's consent.
struct StatsSettings: View {
    let stats: StatsCenter

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceXS) {
            Toggle(Copy.settingsStats, isOn: Binding(
                get: { stats.isOn },
                set: { stats.answer($0) }
            ))
            .toggleStyle(.switch)
            Group {
                Text(Copy.settingsStatsDetail)
                    .foregroundStyle(.secondary)
                Text(Copy.statsLegal)
                    .foregroundStyle(.secondary)
                StatsPrivacyLink()
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The website's privacy policy, in the app's language.
struct StatsPrivacyLink: View {
    var body: some View {
        Link(Copy.aboutPrivacy, destination: ProjectSite.privacy(language: Bundle.main.preferredLocalizations.first))
    }
}
