// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import StelixCore
import SwiftUI

/// The window that asks for a donation, at most once a year (`DonationPrompt`). Nothing in Stelix depends
/// on the answer.
struct DonationView: View {
    /// Opens the donation page; the window goes.
    let donate: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceM) {
            ReleaseHeader(title: Copy.donationTitle, subtitle: Copy.donationText)
            Text(Copy.donationCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                // Under the header's text, not under the icon.
                .padding(.leading, ReleaseHeader.iconSize + Tokens.spaceL)
            HStack(spacing: Tokens.spaceS) {
                Spacer()
                ReleaseButton(title: Copy.donationNotNow, action: close)
                ReleaseButton(title: Copy.donationDonate, prominent: true, action: donate)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}
