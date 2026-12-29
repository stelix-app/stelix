// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import StelixCore
import SwiftUI

/// The update window: icon, "Stelix 1.2.0 is available", date and size, what's new in the app's
/// language (`ReleaseNotes`), the link to the full notes on GitHub, then Skip This Version, Later
/// and Download. Then the bar, the check, and "Install and Restart"; or, if the app can't be
/// replaced, the DMG in Downloads with "Quit and Open the DMG". With "Install automatically" it opens
/// by itself only when an update has waited three days for Stelix to quit (`UpdateCenter.isPending`).
struct UpdateWindow: View {
    static let width: CGFloat = 520

    let updates: UpdateCenter
    /// The app's language ("it", "en"): picks the notes.
    let language: String?
    /// Hides the window without counting as its close button (Later and Skip already put it off).
    let close: () -> Void

    /// The choice before the checkbox turned on the automatic updates: unchecking it goes back there.
    @State private var policyBefore: UpdatePolicy?

    var body: some View {
        content
            .onChange(of: updates.available == nil) { _, gone in if gone { close() } }
            // Put off: next time the window starts over.
            .onChange(of: updates.putOff) { policyBefore = nil }
    }

    /// The window about an update that has waited. Not while the checkbox is being tried on an old copy: it would
    /// disappear under the pointer.
    private var isPending: Bool { updates.isPending && policyBefore == nil }

    @ViewBuilder
    private var content: some View {
        if let update = updates.available {
            VStack(alignment: .leading, spacing: Tokens.spaceM) {
                ReleaseHeader(title: isPending ? Copy.updatePending(update.version.description)
                    : Copy.updateAvailable(update.version.description), subtitle: subtitle(update))
                ReleaseNotesBox(blocks: update.notes?.blocks(for: language) ?? [])
                VStack(alignment: .leading, spacing: Tokens.spaceXS) {
                    ReleaseNotesLink(url: update.notesURL)
                    if let caption {
                        Text(caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.caption)
                footer(update)
            }
        }
    }

    /// Under the link: where the file comes from, until it is here; what Later does, for one that waits.
    private var caption: String? {
        if isPending, updates.stage == .ready { return Copy.updatePendingHint }
        return switch updates.stage {
        case .offer, .downloading, .verifying, .failed: Copy.updateSource
        case .ready, .installing, .manual: nil
        }
    }

    private func subtitle(_ update: AvailableUpdate) -> String {
        let size = Copy.bytes(update.dmg.size)
        guard let date = update.published?.formatted(date: .long, time: .omitted) else { return size }
        return isPending ? Copy.updatePendingSubtitle(date) : Copy.updateSubtitle(date, size: size)
    }

    // MARK: - Buttons, download

    @ViewBuilder
    private func footer(_ update: AvailableUpdate) -> some View {
        switch updates.stage {
        case .offer:
            choices(skip: true) {
                button(Copy.modelDownload, prominent: true) { updates.confirmDownload() }
            }
        case .downloading(let fraction):
            progress(update, fraction: fraction)
        case .verifying:
            verifying
        case .ready where isPending:
            choices(skip: true) { install }
        case .ready:
            ready(update)
        case .installing:
            working(Copy.updateInstalling)
        case .manual(let dmg):
            manual(dmg)
        case .failed(let failure):
            failed(failure)
        }
    }

    /// Skip This Version, Later and the main button, which Return presses.
    private func choices(skip: Bool, @ViewBuilder main: () -> some View) -> some View {
        HStack(spacing: Tokens.spaceS) {
            if skip {
                button(Copy.updateSkip) {
                    updates.skip()
                    close()
                }
            }
            Spacer(minLength: Tokens.spaceS)
            button(Copy.updateLater) {
                updates.later()
                close()
            }
            main().keyboardShortcut(.defaultAction)
        }
    }

    private var install: some View {
        button(Copy.updateInstall, prominent: true) { updates.requestInstall() }
    }

    private func button(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        ReleaseButton(title: title, prominent: prominent, action: action)
    }

    private func progress(_ update: AvailableUpdate, fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: Tokens.spaceS) {
            ProgressView(value: min(max(fraction, 0), 1))
            HStack(alignment: .firstTextBaseline, spacing: Tokens.spaceS) {
                let done = Int64(Double(update.dmg.size) * fraction)
                Text(Copy.modelProgress("\(Copy.bytes(done)) / \(Copy.bytes(update.dmg.size))"))
                    .font(Typography.stat)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                button(Copy.modelCancel) { updates.cancelDownload() }
            }
        }
    }

    private var verifying: some View {
        HStack(alignment: .center, spacing: Tokens.spaceS) {
            working(Copy.modelChecking)
            button(Copy.modelCancel) { updates.cancelDownload() }
        }
    }

    private func working(_ text: String) -> some View {
        HStack(alignment: .center, spacing: Tokens.spaceS) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(Typography.stat)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func ready(_ update: AvailableUpdate) -> some View {
        VStack(alignment: .leading, spacing: Tokens.spaceM) {
            outcome("checkmark.circle.fill", .green, Copy.updateReady(update.version.description),
                    hint: Copy.updateRestartHint)
            if updates.policy != .install || policyBefore != nil { automatic }
            choices(skip: false) { install }
        }
    }

    /// Never on by itself: the updates install without asking only if the user checks it.
    private var automatic: some View {
        Toggle(isOn: Binding(
            get: { updates.policy == .install },
            set: { on in
                if on {
                    policyBefore = updates.policy
                    updates.policy = .install
                } else {
                    updates.policy = policyBefore ?? .notify
                }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Copy.updateAuto)
                    .font(Typography.body)
                Text(Copy.updateAutoHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.checkbox)
    }

    /// An icon, what happened and what to do.
    private func outcome(_ symbol: String, _ color: Color, _ text: String, hint: String) -> some View {
        HStack(alignment: .top, spacing: Tokens.spaceS) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                    .font(Typography.body)
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func manual(_ dmg: URL) -> some View {
        VStack(alignment: .leading, spacing: Tokens.spaceM) {
            outcome("exclamationmark.triangle.fill", .red, Copy.updateCannotReplace, hint: Copy.updateCannotReplaceHint)
            HStack(spacing: Tokens.spaceS) {
                Spacer()
                button(Copy.studioShowInFinder) { NSWorkspace.shared.activateFileViewerSelecting([dmg]) }
                // An AppKit action, not a Task: `NSApp.terminate` must not run inside one (StelixApp).
                button(Copy.updateQuitAndOpen, prominent: true) {
                    NSWorkspace.shared.open(dmg)
                    NSApp.terminate(nil)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func failed(_ failure: UpdateCenter.Failure) -> some View {
        HStack(alignment: .center, spacing: Tokens.spaceS) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            Text(Copy.updateFailure(failure))
                .font(Typography.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            button(Copy.retry) { updates.confirmDownload() }
        }
    }
}
