// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import StelixCore
import SwiftUI

/// The notes of the version that installed by itself, once, at its first launch (`WhatsNew`).
struct WhatsNewView: View {
    let news: WhatsNew
    /// The app's language ("it", "en"): picks the notes.
    let language: String?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceM) {
            ReleaseHeader(title: Copy.whatsNewTitle(news.version.description), subtitle: Copy.whatsNewSubtitle)
            ReleaseNotesBox(blocks: news.notes.blocks(for: language))
            ReleaseNotesLink(url: news.notesURL)
            HStack {
                Spacer()
                ReleaseButton(title: Copy.whatsNewContinue, prominent: true, action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}
