// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import StelixCore
import SwiftUI

/// Tempo and key come from MusicUnderstanding, from macOS 27; the transpose works on every macOS.
enum MusicAnalysis {
    static var available: Bool {
        if #available(macOS 27, *) { return true }
        return false
    }
}

/// Where the Controls box keeps whether it is open, read from the panel's `defaultAppStorage`: Live and Studio each
/// their own. The Studio closes its own for a new clip, Live for every new engine: each time Live starts. Live keeps
/// the key it always had.
enum ControlsState {
    static let liveKey = "controlsExpanded"
    static let studioKey = "controlsExpanded.studio"
}

/// The box under the stems, "Controls": the tempo and key that are heard in its header, then
/// `content`, every control the same shape, its name above it, on Liquid Glass. A click on the header closes it to
/// the header alone and opens it again, at once; it stays as it was left, under `storageKey`.
struct ControlsSection<Content: View>: View {
    let bpm: Double?
    /// Already transposed: the key that is heard.
    let key: MusicalKey?
    let content: Content

    @AppStorage private var expanded: Bool

    init(bpm: Double?, key: MusicalKey?, storageKey: String, @ViewBuilder content: () -> Content) {
        self.bpm = bpm
        self.key = key
        self.content = content()
        _expanded = AppStorage(wrappedValue: true, storageKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceM) {
            Button { expanded.toggle() } label: {
                // Centered, not on the baseline: the arrow and the tempo sit halfway up the title, and closed the row is
                // in the middle of the capsule.
                HStack(alignment: .center, spacing: Tokens.spaceS) {
                    Text(Copy.controls)
                        .font(Typography.title)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(Typography.controlChevron)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Tokens.spaceS)
                    if MusicAnalysis.available {
                        TempoLabel(bpm: bpm, key: key)
                    }
                }
                // With the margins below, closed the box is exactly as tall as the panel's buttons.
                .frame(height: Tokens.buttonHeight - 2 * Tokens.spaceS)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(expanded ? Copy.controlsExpanded : Copy.controlsCollapsed)
            if expanded {
                content
            }
        }
        // Like every box in the panel: no animation.
        .transaction { $0.animation = nil }
        // Closed, as tall as the panel's buttons, a capsule; open, the content keeps its margin below.
        .padding(.horizontal, Tokens.spaceM)
        .padding(.top, Tokens.spaceS)
        .padding(.bottom, expanded ? Tokens.spaceM : Tokens.spaceS)
        // Liquid Glass, like the panel's buttons, a little apart from the stems above.
        .stelixGlass(in: RoundedRectangle(cornerRadius: Tokens.radiusControls, style: .continuous))
        .padding(.top, Tokens.spaceS)
        .accessibilityElement(children: .contain)
    }
}

/// The line under the click's row while the click is on, in the Live and in the Studio.
struct ClickNote: View {
    let text: AttributedString

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.spaceXS) {
            Image(systemName: "info.circle")
                .foregroundStyle(Stem.click.color)
                .accessibilityHidden(true)
            Text(Self.weighted(text))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .transaction { $0.animation = nil }
    }

    /// At the size of a caption the system's bold is hardly heavier than the rest: the bold sentences take a weight
    /// of their own.
    private static func weighted(_ text: AttributedString) -> AttributedString {
        var out = text
        for run in text.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            out[run.range].inlinePresentationIntent = nil
            out[run.range].font = .caption.weight(.heavy)
        }
        return out
    }
}

/// The click's settings, in the box when the clip has a click: meter and tempo side by side, the accent under them.
struct ClickControls: View {
    /// The one in use: typed or chosen, or Apple's.
    let meter: Meter
    /// Apple's, for the menu's "Auto (4/4)"; `nil` in the Live, where it is not known here: "Auto".
    let detected: Meter?
    /// No meter chosen: Apple's.
    let fromSong: Bool
    let accent: Bool
    /// As heard; `nil` without beats.
    let bpm: Double?
    /// The tempos that can be typed, as heard.
    var bpmRange = ClickMeter.bpmRange
    /// The click follows Apple's beats.
    let auto: Bool
    let onMeter: (Meter) -> Void
    let onMeterFromSong: () -> Void
    let onAccent: (Bool) -> Void
    let onAuto: () -> Void
    let onStep: (_ up: Bool) -> Void
    let onBPM: (Double) -> Void
    let sound: ClickSoundModel
    /// Of Stelix's own sound, in this mode.
    let notes: ClickNotes
    let onNote: (ClickSoundModel.Part, ClickPitch) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceM) {
            Divider()
            HStack(spacing: Tokens.spaceXS) {
                StemIcon(stem: .click, size: 13)
                    .foregroundStyle(Stem.click.color)
                Text(Copy.name(Stem.click))
                    .font(Typography.controlGroup)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Tokens.spaceS)
                ClickTabs(sound: sound)
            }
            if sound.isOpen {
                // As tall as the rhythm: the panel does not change height.
                ClickSoundRows(sound: sound, notes: notes, onNote: onNote)
                    .frame(minHeight: Tokens.clickHeight, alignment: .top)
            } else {
                rhythm
            }
        }
    }

    private var rhythm: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceM) {
            HStack(alignment: .top, spacing: Tokens.spaceS) {
                MeterControl(meter: meter, detected: detected, fromSong: fromSong,
                             onSet: onMeter, onFromSong: onMeterFromSong)
                // Auto shows no number: the track's BPM are the header's: two numbers
                // would be one too many. A typed tempo shows its BPM and the note they count.
                StepperControl(label: auto ? Copy.clickTempo : Copy.clickTempo(meter),
                               spokenLabel: auto ? nil : Copy.clickTempoSpoken(meter),
                               rangeLabel: Copy.clickTempoRange(bpmRange), value: bpm ?? 0,
                               format: { auto ? Copy.clickTempoAuto : bpm == nil ? "—" : Copy.clickBPM($0) },
                               parse: { text in
                                   let number = Double(text.trimmingCharacters(in: .whitespaces)
                                       .replacingOccurrences(of: ",", with: "."))
                                   return number.flatMap { bpmRange.contains($0) ? ($0 * 10).rounded() / 10 : nil }
                               },
                               spoken: { auto ? Copy.clickTempoAuto : Copy.bpmSpoken(bpm == nil ? nil : $0) },
                               suffix: auto ? nil : Copy.bpmUnit,
                               canRaise: bpm != nil, canLower: bpm != nil,
                               onRaise: { onStep(true) }, onLower: { onStep(false) }, onSet: onBPM) {
                    // Back to Auto from a typed tempo.
                    if !auto { AutoChip(on: false, action: onAuto) }
                }
            }
            HStack(spacing: Tokens.spaceS) {
                Text(Copy.meterAccent)
                    .font(Typography.controlText)
                Spacer(minLength: Tokens.spaceS)
                Toggle("", isOn: Binding(get: { accent }, set: { onAccent($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .accessibilityLabel(Copy.meterAccent)
            }
            .padding(.horizontal, Tokens.spaceXS)
        }
    }
}

/// The click's two sets of controls, one in place of the other: the panel stays as tall as it is. No glass and no accent
/// color: inside the box, a step under the panel's selectors.
private struct ClickTabs: View {
    let sound: ClickSoundModel

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            tab(Copy.clickRhythm, open: false)
            tab(Copy.clickSound, open: true)
        }
        .padding(2)
        .background(Capsule().fill(.fill.tertiary))
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
    }

    private func tab(_ name: String, open: Bool) -> some View {
        let chosen = sound.isOpen == open
        return Button { sound.isOpen = open } label: {
            Text(name)
                .font(Typography.controlSuffix)
                .foregroundStyle(chosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: Tokens.clickTabWidth, height: Tokens.clickTabHeight)
                .background {
                    if chosen { Capsule().fill(Color.white.opacity(scheme == .dark ? 0.25 : 0.9)) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The sound of the beat and of the accent, a row each: Stelix's own with its note, or the user's file, and the button to
/// load one. With a file for the beat alone, the accent is that sound, moved by the semitones in the note's place.
private struct ClickSoundRows: View {
    let sound: ClickSoundModel
    let notes: ClickNotes
    let onNote: (ClickSoundModel.Part, ClickPitch) -> Void

    @State private var beatRefused = false
    @State private var accentRefused = false
    @State private var shiftRefused = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.clickRowGap) {
            row(.beat, Copy.clickBeat, Copy.clickBeatNote, refused: $beatRefused)
            row(.accent, Copy.meterAccent, Copy.clickAccentNote, refused: $accentRefused)
            if let problem = sound.problem {
                note(Copy.clickProblem(problem), .red)
            } else if beatRefused || accentRefused {
                note(Copy.clickNoteRange, .red)
            } else if shiftRefused {
                note(Copy.transposeRange, .red)
            } else if sound.choice.beat?.cut == true || sound.choice.accent?.cut == true {
                note(Copy.clickCut, .secondary)
            }
        }
        .padding(.leading, Tokens.spaceXS)
    }

    private func note(_ text: String, _ style: some ShapeStyle) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(style)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func row(_ part: ClickSoundModel.Part, _ name: String, _ noteName: String, refused: Binding<Bool>) -> some View {
        let item = sound.item(part)
        return HStack(spacing: Tokens.spaceS) {
            Text(name)
                .font(Typography.controlText)
                .foregroundStyle(.secondary)
                .frame(width: Tokens.clickNameWidth, alignment: .leading)
            Group {
                if let item {
                    file(item.name, remove: { sound.clear(part) }, removeName: Copy.clickRemove(name))
                } else if part == .accent, sound.choice.beat != nil {
                    own(Copy.clickBeat) { shiftStepper }
                        .onDisappear { shiftRefused = false }
                } else {
                    own(Copy.clickDefault) { noteStepper(part, noteName, refused: refused) }
                        // Gone with a file in its place: a refused note goes with it.
                        .onDisappear { refused.wrappedValue = false }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { sound.chooseFile(part) } label: {
                // As wide as the wider of the two words: the buttons of the two rows are the same.
                ZStack {
                    Text(Copy.clickLoad).opacity(item == nil ? 1 : 0)
                    Text(Copy.clickChange).opacity(item == nil ? 0 : 1)
                }
                .font(Typography.controlText)
                .fixedSize()
                .padding(.horizontal, Tokens.spaceS)
                .controlCapsule()
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((item == nil ? Copy.clickLoad : Copy.clickChange) + " " + name)
        }
    }

    private func file(_ name: String, remove: @escaping () -> Void, removeName: String) -> some View {
        HStack(spacing: Tokens.spaceXS) {
            Text(name)
                .font(Typography.controlValue)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(name)
            Spacer(minLength: 0)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(Typography.controlArrow)
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: Tokens.controlHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(removeName)
        }
    }

    /// A sound without a file, and what can be changed of it.
    private func own(_ name: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: Tokens.spaceS) {
            Text(name)
                .font(Typography.controlText)
                .fixedSize()
            Spacer(minLength: 0)
            control()
                .frame(width: Tokens.clickNoteWidth)
        }
    }

    private func noteStepper(_ part: ClickSoundModel.Part, _ name: String, refused: Binding<Bool>) -> some View {
        let note = notes[part]
        return CapsuleStepper(label: name, value: note, format: Copy.clickNote, parse: { ClickPitch(typed: $0) },
                              spoken: Copy.clickNote, suffix: nil, canRaise: note.canRaise, canLower: note.canLower,
                              onRaise: { onNote(part, note.raised()) },
                              onLower: { onNote(part, note.lowered()) },
                              onSet: { onNote(part, $0) }, refused: refused, plain: true)
    }

    private var shiftStepper: some View {
        let shift = Transpose(semitones: sound.choice.accentSemitones)
        return CapsuleStepper(label: Copy.clickAccentShift, value: shift, format: Copy.transposeValue,
                              parse: { Transpose(typed: $0) }, spoken: Copy.transposeSpoken, suffix: nil,
                              canRaise: shift.canRaise, canLower: shift.canLower,
                              onRaise: { sound.setAccentShift(shift.raised()) },
                              onLower: { sound.setAccentShift(shift.lowered()) },
                              onSet: { sound.setAccentShift($0) }, refused: $shiftRefused, plain: true)
    }
}

/// A control's name above a short sentence where the control does not apply (the Live's speed), as tall as the
/// controls beside it.
struct NoteControl: View {
    let label: String
    let text: String

    var body: some View {
        ControlBox(label: label, refusedLabel: label, refused: false, accessory: { EmptyView() }) {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: Tokens.controlHeight, alignment: .leading)
                .padding(.horizontal, Tokens.spaceXS)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A control's name above it, in red with the reason after a value it refuses; `accessory` at the right of the name.
struct ControlBox<Accessory: View, Content: View>: View {
    let label: String
    /// For VoiceOver in place of `label` (a note's glyph said in words); `nil`: `label`.
    var spokenLabel: String? = nil
    let refusedLabel: String
    let refused: Bool
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceXS) {
            HStack(spacing: Tokens.spaceXS) {
                Text(refused ? refusedLabel : label)
                    .font(Typography.controlLabel)
                    .accessibilityLabel(refused ? refusedLabel : spokenLabel ?? label)
                    .foregroundStyle(refused ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                Spacer(minLength: 0)
                accessory
            }
            .frame(height: Tokens.controlLabelHeight)
            .padding(.horizontal, Tokens.spaceXS)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A name and `− value +` in a capsule (the transpose, the speed, the click's tempo). The value takes a typed one
/// too: Return or leaving the field applies it; Escape drops it; one it refuses leaves the value
/// as it was and shows `rangeLabel` in place of the name until the next edit.
struct StepperControl<Value: Equatable, Accessory: View>: View {
    let label: String
    /// For VoiceOver in place of `label`; `nil`: `label`.
    var spokenLabel: String? = nil
    let rangeLabel: String
    let value: Value
    let format: (Value) -> String
    /// What the user typed; `nil` refuses it.
    let parse: (String) -> Value?
    /// For VoiceOver.
    let spoken: (Value) -> String
    /// After the value, smaller: "BPM".
    let suffix: String?
    let canRaise: Bool
    let canLower: Bool
    let onRaise: () -> Void
    let onLower: () -> Void
    let onSet: (Value) -> Void
    let accessory: Accessory

    @State private var refused = false

    init(label: String, spokenLabel: String? = nil, rangeLabel: String, value: Value, format: @escaping (Value) -> String,
         parse: @escaping (String) -> Value?, spoken: @escaping (Value) -> String, suffix: String? = nil,
         canRaise: Bool, canLower: Bool, onRaise: @escaping () -> Void, onLower: @escaping () -> Void,
         onSet: @escaping (Value) -> Void, @ViewBuilder accessory: () -> Accessory) {
        self.label = label
        self.spokenLabel = spokenLabel
        self.rangeLabel = rangeLabel
        self.value = value
        self.format = format
        self.parse = parse
        self.spoken = spoken
        self.suffix = suffix
        self.canRaise = canRaise
        self.canLower = canLower
        self.onRaise = onRaise
        self.onLower = onLower
        self.onSet = onSet
        self.accessory = accessory()
    }

    var body: some View {
        ControlBox(label: label, spokenLabel: spokenLabel, refusedLabel: rangeLabel, refused: refused,
                   accessory: { accessory }) {
            CapsuleStepper(label: spokenLabel ?? label, value: value, format: format, parse: parse, spoken: spoken, suffix: suffix,
                           canRaise: canRaise, canLower: canLower, onRaise: onRaise, onLower: onLower, onSet: onSet,
                           refused: $refused)
        }
    }
}

extension StepperControl where Accessory == EmptyView {
    init(label: String, rangeLabel: String, value: Value, format: @escaping (Value) -> String,
         parse: @escaping (String) -> Value?, spoken: @escaping (Value) -> String, suffix: String? = nil,
         canRaise: Bool, canLower: Bool, onRaise: @escaping () -> Void, onLower: @escaping () -> Void,
         onSet: @escaping (Value) -> Void) {
        self.init(label: label, rangeLabel: rangeLabel, value: value, format: format, parse: parse, spoken: spoken,
                  suffix: suffix, canRaise: canRaise, canLower: canLower, onRaise: onRaise, onLower: onLower,
                  onSet: onSet) { EmptyView() }
    }
}

/// The capsule every control has: a fill a step lighter than the box, a hairline border.
private extension View {
    func controlCapsule() -> some View {
        frame(height: Tokens.controlHeight)
            .background(Capsule().fill(.fill.tertiary))
            .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
    }
}

/// `− value +`, in the capsule or, with `plain`, bare: a value to touch up beside a button. A nil-able arrow at the end of the range greys out and stops.
private struct CapsuleStepper<Value: Equatable>: View {
    let label: String
    let value: Value
    let format: (Value) -> String
    let parse: (String) -> Value?
    let spoken: (Value) -> String
    let suffix: String?
    let canRaise: Bool
    let canLower: Bool
    let onRaise: () -> Void
    let onLower: () -> Void
    let onSet: (Value) -> Void
    @Binding var refused: Bool
    var plain = false

    @State private var text = ""
    /// What the panel last wrote in the field: only a different text is an edit to apply.
    @State private var shown = ""
    @FocusState private var editing: Bool

    var body: some View {
        HStack(spacing: 0) {
            arrow("minus", Copy.lower, enabled: canLower, action: onLower)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(plain ? Typography.controlPlainValue : Typography.controlValue)
                    .multilineTextAlignment(suffix == nil ? .center : .trailing)
                    .frame(width: suffix == nil ? nil : 40)
                    .focused($editing)
                    // Return applies and leaves the field: the text does not stay selected.
                    .onSubmit {
                        apply()
                        editing = false
                    }
                    .onExitCommand(perform: cancel)
                    .onChange(of: editing) { _, now in
                        if now { refused = false } else { apply() }
                    }
                    .onChange(of: text) { _, value in
                        if value != shown { refused = false }
                    }
                    .accessibilityLabel(label)
                    .accessibilityValue(spoken(value))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: if canRaise { step(onRaise) }
                        case .decrement: if canLower { step(onLower) }
                        @unknown default: break
                        }
                    }
                if let suffix {
                    Text(suffix)
                        .font(Typography.controlSuffix)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity)
            arrow("plus", Copy.raise, enabled: canRaise, action: onRaise)
        }
        .modifier(StepperShape(plain: plain))
        .onAppear { show(value) }
        // The arrows, a new engine, a new clip: the field follows unless typing.
        .onChange(of: value) { _, now in
            if !editing || text == shown { show(now) }
        }
    }

    private func arrow(_ symbol: String, _ name: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button { step(action) } label: {
            Image(systemName: symbol)
                .font(plain ? Typography.controlChevron : Typography.controlArrow)
                .foregroundStyle(plain ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .frame(width: plain ? Tokens.plainArrowWidth : Tokens.controlHeight, height: Tokens.controlHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(name + " " + label)
    }

    /// The typed value, if the field takes it; otherwise the reason in place of the name. Either way the field
    /// shows the value again, written the panel's way.
    private func apply() {
        guard text != shown else { return }
        if let typed = parse(text) {
            refused = false
            if typed != value { onSet(typed) }
            show(typed)
        } else {
            refused = true
            show(value)
        }
    }

    /// Escape: the edit is dropped and the value stays.
    private func cancel() {
        show(value)
        refused = false
        editing = false
    }

    /// An arrow drops what was being typed: the arrow wins.
    private func step(_ action: () -> Void) {
        text = shown
        refused = false
        editing = false
        action()
    }

    private func show(_ value: Value) {
        shown = format(value)
        text = shown
    }
}

private struct StepperShape: ViewModifier {
    let plain: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if plain {
            content.frame(height: Tokens.controlHeight)
        } else {
            content.controlCapsule()
        }
    }
}

/// "Auto" by the tempo's name: lit while the click follows Apple's beats; clicked, it goes back to them.
private struct AutoChip: View {
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(Copy.clickTempoAuto)
                .font(Typography.controlChip)
                .padding(.horizontal, 6)
                .frame(height: Tokens.controlLabelHeight)
                .background(Capsule().fill(on ? AnyShapeStyle(Color.accentColor.opacity(0.25)) : AnyShapeStyle(.clear)))
                .overlay(Capsule().strokeBorder(.secondary.opacity(on ? 0 : 0.6), lineWidth: 0.5))
                .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The meter: a capsule that opens the menu (Apple's, the common ones, "Other meter…"). A meter the menu does not
/// have, or "Other meter…", shows two fields, "7 / 8", with the menu's arrow at the right.
private struct MeterControl: View {
    let meter: Meter
    let detected: Meter?
    let fromSong: Bool
    let onSet: (Meter) -> Void
    let onFromSong: () -> Void

    @State private var typing = false
    @State private var refused = false
    @State private var anchor = MenuAnchor()

    private var showsFields: Bool { typing || !(fromSong || Meter.common.contains(meter)) }

    var body: some View {
        ControlBox(label: Copy.meter, refusedLabel: Copy.meterExample, refused: refused, accessory: { EmptyView() }) {
            // A ZStack, not a Group: a Group gives each branch a background of its own, and after "Other meter…"
            // the anchor could be left on the menu button's, gone with it, and the arrow opened nothing.
            ZStack {
                if showsFields { fields } else { menuButton }
            }
            .background(MenuAnchorView(anchor: anchor))
        }
    }

    /// Apple's meter shows "Auto", like the tempo; the menu says which one it is, "Auto (4/4)".
    private var menuButton: some View {
        Button(action: showMenu) {
            HStack(spacing: Tokens.spaceXS) {
                Text(fromSong ? Copy.clickTempoAuto : meter.text)
                    .font(Typography.controlValue)
                Image(systemName: "chevron.down")
                    .font(Typography.controlChevron)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .controlCapsule()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Copy.meter)
        .accessibilityValue(fromSong ? Copy.meterFromSong(detected) : meter.text)
    }

    private var fields: some View {
        HStack(spacing: 0) {
            HStack(spacing: Tokens.spaceXS) {
                CommitField(value: meter.beats, label: Copy.meterBeats, format: { "\($0)" },
                            parse: { Meter.number(typed: $0).flatMap { Meter(beats: $0, unit: meter.unit) }?.beats },
                            refused: $refused) { beats in
                    if let value = Meter(beats: beats, unit: meter.unit) { onSet(value) }
                }
                Text(verbatim: "/")
                    .font(Typography.controlValue)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                CommitField(value: meter.unit, label: Copy.meterUnit, format: { "\($0)" },
                            parse: { Meter.number(typed: $0).flatMap { Meter(beats: meter.beats, unit: $0) }?.unit },
                            refused: $refused) { unit in
                    if let value = Meter(beats: meter.beats, unit: unit) { onSet(value) }
                }
            }
            .frame(maxWidth: .infinity)
            Button(action: showMenu) {
                Image(systemName: "chevron.down")
                    .font(Typography.controlChevron)
                    .foregroundStyle(.secondary)
                    .frame(width: Tokens.controlHeight, height: Tokens.controlHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Copy.meter)
        }
        .controlCapsule()
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(MenuAction.item(Copy.meterFromSong(detected), on: fromSong) {
            typing = false
            onFromSong()
        })
        menu.addItem(.separator())
        for common in Meter.common {
            menu.addItem(MenuAction.item(common.text, on: !fromSong && common == meter) {
                typing = false
                onSet(common)
            })
        }
        menu.addItem(.separator())
        menu.addItem(MenuAction.item(Copy.meterOther, on: false) { typing = true })
        anchor.popUp(menu)
    }
}

/// A small field without arrows, for the meter: Return or leaving it applies what is typed; Escape drops it; a value
/// `parse` refuses sets `refused` (the name shows why) and puts the value back.
private struct CommitField<Value: Equatable>: View {
    let value: Value
    let label: String
    let format: (Value) -> String
    let parse: (String) -> Value?
    @Binding var refused: Bool
    let onSet: (Value) -> Void

    @State private var text = ""
    @State private var shown = ""
    @FocusState private var editing: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(Typography.controlValue)
            .multilineTextAlignment(.center)
            .frame(width: 24)
            .focused($editing)
            // Return applies and leaves the field: the text does not stay selected.
            .onSubmit {
                apply()
                editing = false
            }
            .onExitCommand {
                show(value)
                refused = false
                editing = false
            }
            .onChange(of: editing) { _, now in
                if now { refused = false } else { apply() }
            }
            .onChange(of: text) { _, now in
                if now != shown { refused = false }
            }
            .accessibilityLabel(label)
            .accessibilityValue(format(value))
            .onAppear { show(value) }
            .onChange(of: value) { _, now in
                if !editing || text == shown { show(now) }
            }
    }

    private func apply() {
        guard text != shown else { return }
        if let typed = parse(text) {
            refused = false
            if typed != value { onSet(typed) }
            show(typed)
        } else {
            refused = true
            show(value)
        }
    }

    private func show(_ value: Value) {
        shown = format(value)
        text = shown
    }
}

// MARK: - The meter's menu

/// Where the meter's menu opens: right under the capsule, as wide as it. The system menu, so it appears at once
/// and looks like the app's other menus.
@MainActor private final class MenuAnchor {
    weak var view: NSView?

    func popUp(_ menu: NSMenu) {
        guard let view else { return }
        menu.minimumWidth = view.bounds.width
        let below = NSPoint(x: 0, y: view.isFlipped ? view.bounds.height + 4 : -4)
        menu.popUp(positioning: nil, at: below, in: view)
    }
}

private struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
    }
}

/// A menu item running a closure; the item keeps it alive (`target` is weak).
private final class MenuAction: NSObject {
    private let run: () -> Void

    private init(_ run: @escaping () -> Void) { self.run = run }

    @objc private func runAction() { run() }

    @MainActor static func item(_ title: String, on: Bool, run: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.runAction), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        item.state = on ? .on : .off
        return item
    }
}
