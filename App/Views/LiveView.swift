// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import StelixCore
import SwiftUI

/// The Live section: model, delay, preset, four stems (and the click, from macOS 27) and statistics.
/// No boxes: groups are separated with space.
struct LiveView: View {
    let live: LiveViewModel

    /// The statistics are for testing: visible only while holding ⌥.
    @State private var optionHeld = NSEvent.modifierFlags.contains(.option)
    @State private var flagsMonitor: Any?
    /// The first solo hides the hint under the stems for good (`SoloHint`).
    @AppStorage(SoloHint.seenKey) private var soloHintSeen = false

    private var phase: LivePhase { live.phase ?? .warming }
    private static let commonTime = Meter(beats: 4, unit: 4)!

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceM) {
            if live.permissionSuspected {
                PermissionBanner { live.openAudioPrivacySettings() }
            }

            LiveLevelSection(live: live)

            delayBlock

            Divider()

            PresetBar(selected: live.mix.matchingPreset) { live.apply($0) }

            VStack(alignment: .leading, spacing: Tokens.spaceS) {
                // The click, where it exists, last: the mix has it only then.
                ForEach(LiveViewModel.tracks, id: \.self) { stem in
                    if let control = live.mix.controls[stem] {
                        StemRow(
                            stem: stem,
                            control: control,
                            meter: phase == .running ? live.meter(stem) : nil,
                            onToggle: { live.setEnabled(stem, $0) },
                            onSolo: {
                                live.hold(stem)
                                soloHintSeen = true
                            },
                            onVolume: { live.setVolume(stem, $0) })
                    }
                }
                // Seen each time the click is turned on, with the Controls open or closed; gone with it. While the click
                // gets in sync it says so instead.
                if live.mix.controls[.click]?.enabled == true {
                    ClickNote(text: live.clickSyncing ? Copy.liveClickSyncing : Copy.liveClickNote)
                }
                // Directly under the last stem, the Studio's box: tempo and key where the analysis
                // exists, the transpose everywhere, as wide as the Studio's.
                ControlsSection(bpm: phase == .running ? live.tempo : nil,
                                key: phase == .running ? live.key?.transposed(by: live.transpose.semitones) : nil,
                                storageKey: ControlsState.liveKey) {
                    HStack(alignment: .top, spacing: Tokens.spaceS) {
                        StepperControl(label: Copy.transpose, rangeLabel: Copy.transposeRange,
                                       value: live.transpose, format: Copy.transposeValue,
                                       parse: { Transpose(typed: $0) }, spoken: Copy.transposeSpoken,
                                       canRaise: live.transpose.canRaise, canLower: live.transpose.canLower,
                                       onRaise: { live.raiseTranspose() }, onLower: { live.lowerTranspose() },
                                       onSet: { live.setTranspose($0) })
                        TuningControl(heard: phase == .running ? live.tuning.heard : nil, chosen: live.tuning.isChosen,
                                      onChoose: { live.chooseTuning($0) },
                                      onBackToTheSong: { live.tuningBackToTheSong() })
                    }
                    if MusicAnalysis.available {
                        // The Live has no meter of its own to show: "Auto", and the fields start from 4/4.
                        ClickControls(meter: live.clickMeter.meter ?? Self.commonTime, detected: nil,
                                      fromSong: live.clickMeter.meter == nil,
                                      accent: live.clickMeter.accent,
                                      bpm: live.shownClickBPM, auto: live.clickMeter.bpm == nil,
                                      onMeter: { live.setMeter($0) },
                                      onMeterFromSong: { live.resetMeter() },
                                      onAccent: { live.setAccent($0) },
                                      onAuto: { live.setClickAuto() },
                                      onStep: { live.stepClickBPM(up: $0) },
                                      onBPM: { live.setClickBPM($0) },
                                      sound: live.clickSound, notes: live.clickNotes,
                                      onNote: { live.setClickNote($0, $1) })
                    }
                }
                AnalysisNotice()
                SoloHint()
            }

            if let stats = live.stats, optionHeld || stats.outputIsBluetooth {
                VStack(alignment: .leading, spacing: Tokens.spaceS) {
                    if optionHeld {
                        Text(statsLine(stats))
                            .font(Typography.stat)
                            .foregroundStyle(.secondary)
                    }
                    if stats.outputIsBluetooth {
                        HStack(spacing: Tokens.spaceXS) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(Copy.liveBluetooth).foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .onAppear {
            flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                let held = event.modifierFlags.contains(.option)
                MainActor.assumeIsolated { optionHeld = held }
                return event
            }
        }
        .onDisappear {
            if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
            flagsMonitor = nil
        }
    }

    // MARK: - Ritardo

    /// Until the model plays, the row says what it is doing, with the bar below. When it plays,
    /// the delay and the green check. Fixed height: the change moves nothing.
    private var delayBlock: some View {
        Group {
            if let status = phaseStatus {
                VStack(alignment: .leading, spacing: Tokens.spaceS) {
                    Text(status)
                        .font(Typography.liveStatus)
                        .foregroundStyle(.secondary)
                    if case .filling(let fraction) = phase {
                        BufferFill(fraction: min(max(fraction, 0), 1))
                    } else if phase == .waitingForAudio {
                        BufferFill(fraction: 0)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Tokens.spaceS) {
                    Text(Copy.liveDelay)
                        .font(Typography.delayLabel)
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                        // Debug: ⌥ + click measures the real delay, with no visible affordance.
                        .onTapGesture {
                            if NSEvent.modifierFlags.contains(.option) { live.measureDelay() }
                        }
                    Text(delayText)
                        .font(Typography.delay)
                    Spacer()
                    if phase == .running {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.green)
                            .accessibilityLabel(Copy.liveReady)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.delayBlockHeight, alignment: .leading)
    }

    private static let delayBlockHeight: CGFloat = 40

    private var delayText: String {
        if phase == .running, let stats = live.stats { return Copy.delay(stats.delaySeconds) }
        return Copy.noValue
    }

    /// The sentence in place of the delay, until the model plays.
    private var phaseStatus: String? {
        switch phase {
        case .warming: Copy.liveWarming
        case .filling: Copy.liveFilling
        case .waitingForAudio: Copy.liveWaitingForAudio
        case .rebuilding: Copy.liveRebuilding
        case .running, .stopped, .stoppedForSilence: nil
        }
    }

    // MARK: - Statistiche

    private func statsLine(_ stats: LiveStats) -> String {
        var line = "\(Copy.statLoad) \(Copy.percent(stats.load))"
            + " · \(Copy.statModel) \(Copy.milliseconds(stats.modelMs))"
            + " · \(Copy.count(stats.underruns)) \(Copy.statUnderruns)"
        switch live.measurement {
        case .measuring: line += " · \(Copy.measuring)"
        case .done(let seconds): line += " · \(Copy.measured) \(Copy.delay(seconds))"
        case .failed(let failure): line += " · \(Copy.failure(failure))"
        case nil: break
        }
        return line
    }
}

/// "Model" and the level picker. Also shown alone, under the banner, when the level lacks its model.
struct LiveLevelSection: View {
    let live: LiveViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceS) {
            Text(Copy.liveModel)
                .font(.callout)
                .foregroundStyle(.secondary)
            GlassSegments(items: LiveLevel.allCases, selected: live.level, title: Copy.name) { live.selectLevel($0) }
        }
    }
}

