// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import StelixCore
import SwiftUI

// What the update window and What's New have in common.

/// The app's icon, a title and a line under it.
struct ReleaseHeader: View {
    static let iconSize: CGFloat = 52

    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .center, spacing: Tokens.spaceL) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: Self.iconSize, height: Self.iconSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Tokens.spaceXS) {
                Text(title)
                    .font(.title3.weight(.semibold))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The notes, scrolling past `maxHeight`: plain text with inline bold, italic and code. Nothing without notes.
struct ReleaseNotesBox: View {
    static let maxHeight: CGFloat = 250

    let blocks: [ReleaseNotes.Block]

    /// The notes' own height: the box is that tall, up to `maxHeight`, then it scrolls.
    @State private var height: CGFloat = 0

    @ViewBuilder
    var body: some View {
        if !blocks.isEmpty { box }
    }

    private var box: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.spaceS) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    row(block)
                }
            }
            .padding(Tokens.spaceM)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .frame(height: min(height, Self.maxHeight))
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: Tokens.radiusBanner, style: .continuous))
    }

    @ViewBuilder
    private func row(_ block: ReleaseNotes.Block) -> some View {
        switch block {
        case .paragraph(let text):
            Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
        case .heading(let text):
            Text(Self.inline(text)).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
        case .bullet(let text):
            item(Text(verbatim: "•"), text)
        case .numbered(let marker, let text):
            item(Text(verbatim: marker).monospacedDigit(), text)
        }
    }

    private func item(_ marker: Text, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.spaceS) {
            marker.foregroundStyle(.secondary)
            Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, Tokens.spaceXS)
    }

    /// Inline Markdown, with any link left as plain text: nothing from the network opens anything.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var string = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        for run in string.runs where run.link != nil {
            string[run.range].link = nil
        }
        return string
    }
}

/// The release page on GitHub.
struct ReleaseNotesLink: View {
    let url: URL

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 3) {
                Text(Copy.updateFullNotes)
                Image(systemName: "arrow.up.right").imageScale(.small)
            }
        }
        .font(.caption)
    }
}

struct ReleaseButton: View {
    let title: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { ReleaseButtonLabel(title: title, prominent: prominent) }
            .buttonStyle(.plain)
    }
}

/// A glass capsule like the mode selector's, as tall; `prominent`: on the accent. Not the glass button style, and no
/// glass on the accent in a window without the keyboard, as this one opens by itself: there both turn gray, the first a
/// rectangle too, and the main button would look disabled.
private struct ReleaseButtonLabel: View {
    let title: String
    let prominent: Bool

    @Environment(\.appearsActive) private var active

    var body: some View {
        if prominent, !active {
            label.background(Color.accentColor, in: Capsule())
        } else {
            label.stelixGlass(in: Capsule(), tint: prominent ? .accentColor : nil)
        }
    }

    private var label: some View {
        Text(title)
            .fontWeight(.medium)
            .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, Tokens.spaceL)
            .frame(height: Tokens.buttonHeight)
            .contentShape(Capsule())
    }
}
