// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import Foundation
import Observation
import StelixCore
import UniformTypeIdentifiers

/// The user's sounds for the click as the panel sees them, the same for the Live and the Studio: the files, the picker and
/// what went wrong with the last one. The notes of Stelix's own are each mode's. The preparation lives in `ClickSample` and `ClickSoundStore` (StelixCore, tested).
@MainActor @Observable final class ClickSoundModel {
    static let choiceKey = "click.sound"

    enum Part { case beat, accent }

    private(set) var choice: ClickSoundChoice
    /// Why the last file was refused: the sound is the one before it.
    private(set) var problem: ClickSample.Problem?
    /// The sound's rows are shown in place of the rhythm's.
    var isOpen = false {
        didSet { if !isOpen { problem = nil } }
    }

    @ObservationIgnored weak var panel: PanelHolding?
    /// Each mode sends its engine the files with its own notes.
    /// `soon`: more changes may follow at once (an arrow pressed again), and they can go to the engine together.
    @ObservationIgnored var onChange: (_ soon: Bool) -> Void = { _ in }
    @ObservationIgnored private let store: ClickSoundStore
    /// `nil`: nothing is remembered (a snapshot, the demo engine).
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var choosing = false

    init(store: ClickSoundStore, defaults: UserDefaults?) {
        self.store = store
        self.defaults = defaults
        let stored = defaults?.data(forKey: Self.choiceKey).flatMap { try? JSONDecoder().decode(ClickSoundChoice.self, from: $0) }
        choice = store.tidied(stored ?? ClickSoundChoice())
    }

    /// For the engine and the save.
    func settings(_ notes: ClickNotes) -> ClickSoundSettings { store.settings(choice, notes: notes) }

    func item(_ part: Part) -> ClickSoundChoice.Item? {
        part == .beat ? choice.beat : choice.accent
    }

    /// How much the accent made from the beat's file is moved.
    func setAccentShift(_ shift: Transpose) {
        var new = choice
        new.accentSemitones = shift.semitones
        apply(new, soon: true)
    }

    /// Back to the sound without a file: Stelix's own or, for the accent, the beat's, moved.
    func clear(_ part: Part) {
        problem = nil
        set(part, nil)
    }

    /// `NSOpenPanel` with `begin`, like the Studio's Choose File: the panel stays open and the picker goes above it.
    func chooseFile(_ part: Part) {
        guard !choosing, panel?.holdOpen != true else { return }
        choosing = true
        panel?.holdOpen = true
        NSApp.activate()

        let open = NSOpenPanel()
        open.allowedContentTypes = [.audio]
        open.allowsMultipleSelection = false
        open.canChooseDirectories = false
        if let level = panel?.windowLevel { open.level = NSWindow.Level(rawValue: level.rawValue + 1) }
        open.begin { [weak self] response in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.choosing = false
                self.panel?.holdOpen = false
                self.panel?.reopen()
                if response == .OK, let url = open.url { self.load(url, part) }
            }
        }
    }

    private func load(_ url: URL, _ part: Part) {
        problem = nil
        let store = store
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { () -> Result<ClickSoundChoice.Item, ClickSample.Problem> in
                do throws(ClickSample.Problem) { return .success(try store.load(url)) } catch { return .failure(error) }
            }.value
            switch loaded {
            case .success(let item): set(part, item)
            case .failure(let problem): self.problem = problem
            }
        }
    }

    private func set(_ part: Part, _ item: ClickSoundChoice.Item?) {
        var new = choice
        switch part {
        case .beat: new.beat = item
        case .accent: new.accent = item
        }
        apply(new, soon: false)
    }

    private func apply(_ new: ClickSoundChoice, soon: Bool) {
        guard new != choice else { return }
        choice = new
        if let data = try? JSONEncoder().encode(new) { defaults?.set(data, forKey: Self.choiceKey) }
        onChange(soon)
    }
}

/// The notes and semitones changed arrow after arrow go to the engine together: each change restarts what the Studio plays.
@MainActor final class ClickNoteSender {
    static let delay = Duration.milliseconds(200)
    private var task: Task<Void, Never>?

    func schedule(_ send: @escaping @MainActor () -> Void) {
        task?.cancel()
        task = Task {
            try? await Task.sleep(for: Self.delay)
            if !Task.isCancelled { send() }
        }
    }
}

extension ClickNotes {
    subscript(part: ClickSoundModel.Part) -> ClickPitch {
        get { part == .beat ? beat : accent }
        set {
            switch part {
            case .beat: beat = newValue
            case .accent: accent = newValue
            }
        }
    }
}
