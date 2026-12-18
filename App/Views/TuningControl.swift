// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import StelixCore
import SwiftUI

/// Whether the tuning shows in Hz or in cents: one choice for the Live and the Studio, kept across launches.
enum TuningState {
    static let unitKey = "tuningUnit"
}

/// "Tuning" beside the transpose: the tuning that is heard, in Hz or in cents from 440, always within ±50 cents of 440
/// (the transpose moves whole semitones). Hz go by whole hertz up to the exact limits, cents by one. Without a song
/// tuning there is nothing to move from: a dash, and the control is off. Beside the name, "Hz / ct" and, once a tuning
/// is chosen, the button back to the song's.
struct TuningControl: View {
    /// `nil` while the song's tuning is not known and none is chosen.
    let heard: HeardTuning?
    let chosen: Bool
    let onChoose: (HeardTuning) -> Void
    let onBackToTheSong: () -> Void

    @AppStorage(TuningState.unitKey) private var unit: TuningUnit = .hertz

    var body: some View {
        let unit = unit
        let known = heard != nil
        let value = heard ?? .at440
        StepperControl(label: Copy.tuning,
                       spokenLabel: known ? nil : "\(Copy.tuning), \(Copy.tuningUnknownSpoken)",
                       rangeLabel: unit == .hertz ? Copy.tuningRangeHertz(HeardTuning(tenths: HeardTuning.range.lowerBound).hertz,
                                                                          HeardTuning(tenths: HeardTuning.range.upperBound).hertz)
                                                  : Copy.tuningRangeCents,
                       value: value,
                       format: { known ? Self.format($0, unit: unit) : Copy.tuningUnknown },
                       parse: { HeardTuning(typed: $0, unit: unit) },
                       spoken: { known ? Self.spoken($0, unit: unit) : Copy.tuningUnknownSpoken },
                       canRaise: known && value.canRaise(unit: unit),
                       canLower: known && value.canLower(unit: unit),
                       onRaise: { onChoose(value.raised(unit: unit)) },
                       onLower: { onChoose(value.lowered(unit: unit)) },
                       onSet: onChoose,
                       enabled: known) {
            HStack(spacing: Tokens.spaceXS) {
                if chosen {
                    Button(action: onBackToTheSong) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(Typography.controlSuffix)
                            .foregroundStyle(.secondary)
                            .frame(height: Tokens.controlLabelHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(Copy.tuningReset)
                    .accessibilityLabel(Copy.tuningReset)
                }
                UnitChoice(unit: $unit)
            }
        }
    }

    private static func format(_ value: HeardTuning, unit: TuningUnit) -> String {
        unit == .hertz ? Copy.tuningHertz(value.hertz) : Copy.tuningCents(value)
    }

    private static func spoken(_ value: HeardTuning, unit: TuningUnit) -> String {
        unit == .hertz ? Copy.tuningSpokenHertz(value.hertz) : Copy.tuningSpokenCents(value)
    }
}

/// "Hz / ct" as plain text, the unit shown in the primary colour: no capsule, nothing to draw the eye from the value.
private struct UnitChoice: View {
    @Binding var unit: TuningUnit

    var body: some View {
        HStack(spacing: 3) {
            option(.hertz, Copy.tuningUnitHertz, spoken: Copy.tuningUnitSpokenHertz)
            Text(verbatim: "/")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            option(.cents, Copy.tuningUnitCents, spoken: Copy.tuningUnitSpokenCents)
        }
        .font(Typography.controlSuffix)
        .frame(height: Tokens.controlLabelHeight)
    }

    private func option(_ choice: TuningUnit, _ name: String, spoken: String) -> some View {
        let selected = unit == choice
        return Button { unit = choice } label: {
            Text(name)
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
