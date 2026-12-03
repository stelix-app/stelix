// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import StelixCore
import SwiftUI

/// Sizes, colors and typography of the design. 4 pt grid.
enum Tokens {
    static let panelWidth: CGFloat = 360
    static let padding: CGFloat = 16

    static let spaceXS: CGFloat = 4
    static let spaceS: CGFloat = 8
    static let spaceM: CGFloat = 12
    static let spaceL: CGFloat = 16
    static let spaceXL: CGFloat = 24

    static let radiusPanel: CGFloat = 20
    static let radiusBanner: CGFloat = 12
    static let rowHeight: CGFloat = 28
    /// Every button of the panel, the mode selector, the presets and the levels.
    static let buttonHeight: CGFloat = 32
    /// The label inside a large glass button, which adds 6 pt above and below: the button comes out `buttonHeight`.
    static let buttonLabelHeight: CGFloat = 20

    /// The "Controls" box under the stems and its capsules.
    static let radiusControls: CGFloat = 16
    static let controlHeight: CGFloat = 28
    static let controlLabelHeight: CGFloat = 14
    /// The click's tabs, and the rows of its sound: two and a line under them are as tall as the rhythm.
    static let clickHeight: CGFloat = 74
    static let clickRowGap: CGFloat = 2
    static let clickTabHeight: CGFloat = 16
    static let clickTabWidth: CGFloat = 46
    static let clickNameWidth: CGFloat = 48
    static let clickNoteWidth: CGFloat = 88
    static let plainArrowWidth: CGFloat = 20
}

enum Typography {
    static let title = Font.headline
    static let delay = Font.system(size: 28, weight: .semibold).monospacedDigit()
    static let delayLabel = Font.callout
    static let body = Font.body
    static let idle = Font.system(size: 17, weight: .semibold)
    static let liveStatus = Font.system(size: 17, weight: .medium)
    static let stat = Font.caption.monospacedDigit()
    static let footer = Font.callout

    /// The "Controls" box: a control's name above it, its value, the click's group name and the accent's line.
    static let controlLabel = Font.subheadline
    static let controlValue = Font.body.weight(.semibold).monospacedDigit()
    static let controlPlainValue = Font.callout.monospacedDigit()
    static let controlSuffix = Font.caption.weight(.medium)
    static let controlArrow = Font.system(size: 11, weight: .semibold)
    static let controlChevron = Font.system(size: 9, weight: .semibold)
    static let controlChip = Font.system(size: 9, weight: .semibold)
    static let controlGroup = Font.callout.weight(.semibold)
    static let controlText = Font.callout
}

extension Stem {
    /// Muted stem color: dot only (0.85), level bar (0.6) and slider fill (`StemSlider`).
    var color: Color {
        switch self {
        case .vocals: .pink
        case .drums: .orange
        case .bass: .indigo
        case .other: .teal
        case .piano: .yellow
        case .guitar: .green
        // Wood, like its sound; the other system colors are taken or too close to one that is.
        case .click: .brown
        }
    }
}
