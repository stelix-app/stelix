// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import AppKit
import os
import StelixCore

/// Launch arguments:
/// - `--demo-engine`: uses `DemoEngine` instead of the StelixEngine process;
/// - `--open-panel <mode>`: opens the panel on the given mode;
/// - `--snapshot <path.png> <mode>`: with DemoEngine, opens the panel on the mode, waits 1.5 s,
///   saves the content as PNG and exits.
/// - `--no-models`: the models folder is an empty temporary one, as on a Mac that never
///   downloaded them (snapshots of the banner).
/// - `--show <settings|about|notice|settings-all|update>`: in a snapshot, opens Settings, About,
///   the download notice of the mode's level, Settings with the notice of Download All, or
///   Settings with "Stelix X available" for a made-up newer version (the update window is a window
///   of its own: it is looked at live, with `scripts/update-test-feed.sh`).
/// - `--show welcome`: opens the welcome window, seen or not, without counting as having seen it
///   (not in a snapshot); `--welcome-slide <1-7>` starts from that slide.
/// - `--show donation`: opens the donation window; `--show donation-due`: it opens the first time the panel
///   closes with nothing going on, as after weeks of use. Preferences of their own, emptied at every launch.
/// - `--update-feed <url>`: asks this address instead of the repository's latest release, for the
///   local test of updates (http://127.0.0.1 allowed). The signature check stays. The folder and the
///   preferences of the updates are its own, kept from one launch to the next: an update of the real app
///   waiting to be installed is not touched. Install and Restart opens the app without arguments.
/// - `--stats-feed <url>`: sends the statistics to this address, on this Mac only (http://127.0.0.1),
///   with a made-up key and preferences of their own: the real consent and the real key are not touched.
struct LaunchOptions {
    enum Show: String {
        case settings, about, notice, settingsAll = "settings-all", update, welcome, donation
        case donationDue = "donation-due"
    }

    var demoEngine = false
    var openPanel: Mode?
    var snapshot: (url: URL, mode: Mode)?
    var noModels = false
    var show: Show?
    var welcomeSlide: Int?
    var updateFeed: URL?
    var statsFeed: URL?

    static func parse(_ arguments: [String]) -> LaunchOptions {
        var options = LaunchOptions()
        var rest = arguments.dropFirst()[...]
        while let argument = rest.popFirst() {
            switch argument {
            case "--demo-engine":
                options.demoEngine = true
            case "--no-models":
                options.noModels = true
            case "--show":
                options.show = rest.popFirst().flatMap(Show.init(rawValue:))
            case "--welcome-slide":
                options.welcomeSlide = rest.popFirst().flatMap { Int($0) }
            case "--update-feed":
                options.updateFeed = rest.popFirst().flatMap(URL.init(string:))
            case "--stats-feed":
                // An address that is not one still keeps the real one out.
                options.statsFeed = rest.popFirst().flatMap(URL.init(string:)) ?? URL(filePath: "/")
            case "--open-panel":
                options.openPanel = rest.popFirst().flatMap(Mode.init(rawValue:))
            case "--snapshot":
                if let path = rest.popFirst(), let mode = rest.popFirst().flatMap(Mode.init(rawValue:)) {
                    options.snapshot = (URL(fileURLWithPath: path), mode)
                    options.demoEngine = true
                }
            case let other where other.hasPrefix("--stats-"):
                // A slip in a test of the statistics must not become a real message.
                options.statsFeed = URL(filePath: "/")
            default:
                break // system arguments (-NSDocumentRevisionsDebugMode etc.)
            }
        }
        return options
    }
}

@main
@MainActor final class StelixApp: NSObject, NSApplicationDelegate {
    private static let log = Logger(subsystem: "io.github.stelix-app.stelix", category: "app")
    private static var shared: StelixApp?

    private let options: LaunchOptions
    /// Falso in --snapshot e --demo-engine.
    private let ownsScratch: Bool
    private let router = EventRouter()
    private let live: LiveViewModel
    private let studio: StudioViewModel
    private let clickSound: ClickSoundModel
    private let modeController: ModeController
    private let models: ModelsModel
    private let updates: UpdateCenter?
    private let updateData: UpdateData
    /// Nil without a key: no consent to ask, no toggle, nothing sent.
    private let stats: StatsCenter?
    private var hourlyTimer: Timer?
    private var updateWindow: UpdateWindowController?
    /// What opens the update window goes through here: it waits for the welcome window to close.
    private var updateGate: UpdateGate?
    /// What's New, after an update that installed by itself: it waits for the welcome window too.
    private var whatsNewWindow: UpdateWindowController?
    private var whatsNewGate: UpdateGate?
    private var welcomeWindow: WelcomeWindowController?
    /// Nil in a snapshot, with the DemoEngine and with a test feed: nothing is counted and the window never opens.
    private let donation: DonationPrompt?
    private var donationWindow: UpdateWindowController?
    private var donationTask: Task<Void, Never>?
    private let settings = SettingsModel()
    private let panel: PanelController
    private var statusItem: StatusItemController?
    private var sigterm: DispatchSourceSignal?
    private var sleepWatcher: SystemSleepWatcher?
    private var isTerminating = false
    /// Read at launch: after an update has taken its place, nothing is asked of the bundle any more.
    private let bundleURL = Bundle.main.bundleURL

    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let delegate = StelixApp(options: .parse(CommandLine.arguments))
        shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    init(options: LaunchOptions) {
        self.options = options
        let demo = options.demoEngine
        let defaults = options.snapshot == nil ? UserDefaults.standard : Self.snapshotDefaults()
        // Snapshot and DemoEngine do not touch the temporary folder: a real Stelix may be open.
        let ownsScratch = options.snapshot == nil && !demo
        self.ownsScratch = ownsScratch
        // Nor the user's sounds.
        let clickSound = ClickSoundModel(
            store: ClickSoundStore(folder: ownsScratch ? .applicationSupportDirectory.appending(path: "Stelix/Click")
                : FileManager.default.temporaryDirectory.appending(path: "Stelix-click-\(UUID().uuidString)")),
            defaults: ownsScratch ? defaults : nil)
        self.clickSound = clickSound
        let live = LiveViewModel(defaults: defaults, clickSound: clickSound)
        let studio = StudioViewModel(defaults: defaults, clickSound: clickSound)
        self.live = live
        self.studio = studio
        // Without models the Studio snapshot stays at the start, where the banner is.
        let snapshotStudio = options.snapshot?.mode == .studio && !options.noModels
        modeController = ModeController(
            makeEngine: {
                live.resetForNewEngine()
                studio.resetForNewEngine()
                // The old engine is already off: what it left (a crash, a job cut short) goes, the stems
                // the Studio still shows stay.
                if ownsScratch { StudioScratch.clear(keeping: studio.keptFolder) }
                if demo { return DemoEngine() }
                let url = Bundle.main.url(forAuxiliaryExecutable: "StelixEngine")
                    ?? Bundle.main.bundleURL.appending(path: "Contents/MacOS/StelixEngine")
                return ProcessEngineConnection(executableURL: url)
            },
            startCommands: { mode in
                switch mode {
                case .live: live.startCommands
                // The Studio snapshot wants it listening: DemoEngine fakes a separation.
                case .studio where snapshotStudio: studio.takeStartCommands()
                    + [.separateFile(path: NSHomeDirectory() + "/Music/Stelix/demo/demo.wav", level: studio.level)]
                case .studio: studio.takeStartCommands()
                case .original: []
                }
            })
        let library = ModelLibrary(store: Self.modelStore(options), fetcher: URLSessionFetcher())
        models = ModelsModel(library: library, defaults: defaults)
        let updateData = Self.updateData(options, defaults: defaults)
        self.updateData = updateData
        let updates = Self.makeUpdates(options, data: updateData)
        self.updates = updates
        let stats = Self.makeStats(options, defaults: defaults)
        self.stats = stats
        donation = Self.makeDonation(options, defaults: defaults)
        panel = PanelController(controller: modeController, live: live, studio: studio, settings: settings,
                                models: models, clickSound: clickSound, updates: updates, stats: stats,
                                defaults: defaults)
        super.init()
        models.controller = modeController
        models.panel = panel
        clickSound.panel = panel
        clickSound.onChange = { [weak live, weak studio] soon in
            live?.clickFilesChanged(soon: soon)
            studio?.clickFilesChanged(soon: soon)
        }
        live.modelsMissing = { !library.missing(ModelCatalog.models(for: $0)).isEmpty }
        studio.missingModels = { library.missing(ModelCatalog.models(for: $0)) }
        // Only the Live is checked before its engine starts: the Studio's engine opens no tap and
        // loads no model until a job, which StudioViewModel holds back while a model is missing.
        // The files are looked at again each time: one removed by hand counts as missing.
        modeController.missingModels = { [live] mode in
            guard mode == .live else { return [] }
            library.refresh()
            return library.missing(ModelCatalog.models(for: live.level))
        }
        // The last choice wins: if the Live is still waiting for this level's model, it starts.
        library.onInstalled = { [modeController, live, studio] in
            if modeController.selected == .live, case .failed(let failure) = modeController.phase,
               failure.message == .missingWeights, library.missing(ModelCatalog.models(for: live.level)).isEmpty {
                modeController.select(.live)
            }
            studio.modelsArrived()
        }
        live.controller = modeController
        studio.controller = modeController
        studio.panel = panel
        if ownsScratch { studio.clearScratch = { StudioScratch.clear() } }
        router.live = live
        router.studio = studio
        router.mode = { [modeController] in modeController.selected }
        modeController.eventSink = { [router, weak self] event in
            self?.noteForDonation(event)
            router.route(event)
        }
        panel.onClosed = { [weak self] in self?.considerDonation() }
        settings.donate = { [weak self] in self?.openDonationPage() }
        // A section change waits for Save: the old engine, on exiting, prunes the temporary folder.
        modeController.beforeStop = { [studio] in await studio.finishSaving() }
    }

    /// `Models/` in Application Support, or an empty temporary one with `--no-models`.
    private static func modelStore(_ options: LaunchOptions) -> ModelStore {
        guard options.noModels else { return ModelStore() }
        let empty = FileManager.default.temporaryDirectory.appending(path: "Stelix-no-models-\(UUID().uuidString)")
        return ModelStore(destination: empty, sources: [])
    }

    /// Where an update waits to be installed, and the choices about updates.
    private struct UpdateData {
        let work: URL
        let defaults: UserDefaults
    }

    /// Next to the models: the README's uninstall already removes that folder. A test has its own, or it would
    /// throw away an update the user's Stelix has ready, or install a test version over it.
    private static func updateData(_ options: LaunchOptions, defaults: UserDefaults) -> UpdateData {
        if options.snapshot != nil || options.demoEngine {
            let work = FileManager.default.temporaryDirectory.appending(path: "Stelix-updates-\(UUID().uuidString)")
            return UpdateData(work: work, defaults: options.snapshot != nil ? defaults : emptyDefaults("update-demo"))
        }
        let folder = URL.applicationSupportDirectory.appending(path: "Stelix")
        if options.updateFeed != nil {
            return UpdateData(work: folder.appending(path: "Updates-test"),
                              defaults: UserDefaults(suiteName: "io.github.stelix-app.stelix.update-test")
                                  ?? emptyDefaults("update-test"))
        }
        return UpdateData(work: folder.appending(path: "Updates"), defaults: defaults)
    }

    /// The update check, or nil while there's nowhere to ask (no public repository yet)
    /// or the app has no version. A snapshot gets a made-up newer release and no network.
    private static func makeUpdates(_ options: LaunchOptions, data: UpdateData) -> UpdateCenter? {
        let info = Bundle.main.infoDictionary
        guard let current = (info?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init) else { return nil }
        let fm = FileManager.default
        let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appending(path: "Downloads")
        if options.snapshot != nil {
            // Every snapshot has it (the menu and Check Now in Settings); only --show update finds one.
            return UpdateCenter(current: current, source: SnapshotReleaseSource(current: current),
                                fetcher: URLSessionFetcher(), verifier: nil, installer: nil,
                                defaults: data.defaults, downloads: downloads, work: data.work)
        }
        guard let feed = options.updateFeed ?? AppInfo.repositoryURL.flatMap(GitHubRelease.latestURL(repository:))
        else { return nil }
        let loopback = options.updateFeed.map(GitHubRelease.isLoopback) ?? false
        let allows: @Sendable (URL?) -> Bool = { url in
            ModelFetchPolicy.allows(url) || loopback && url.map(GitHubRelease.isLoopback) == true
        }
        let verifier = DiskImageCheck.runningApp()
        // The DemoEngine's app never replaces itself: the DMG goes to Downloads.
        let installer = options.demoEngine ? nil : verifier.map {
            UpdateInstaller(target: Bundle.main.bundleURL, verifier: $0)
        }
        return UpdateCenter(current: current, source: URLSessionReleaseSource(url: feed, allowLoopback: loopback),
                            fetcher: URLSessionFetcher(allows: allows),
                            quietFetcher: URLSessionFetcher(allows: allows, quiet: true), verifier: verifier,
                            installer: installer, defaults: data.defaults,
                            downloads: downloads, work: data.work, appName: Copy.appName, allowLoopback: loopback)
    }

    /// The statistics, or nil in a build without a key (only the releases have one). Snapshots and the
    /// DemoEngine show them without network, and forget the answer.
    private static func makeStats(_ options: LaunchOptions, defaults: UserDefaults) -> StatsCenter? {
        if options.snapshot != nil || options.demoEngine {
            let apart = options.snapshot != nil ? defaults : emptyDefaults("demo")
            guard apart !== UserDefaults.standard else { return nil }
            return StatsCenter(sender: SilentStatsSender(), facts: StatsFacts.current, defaults: apart)
        }
        if let feed = options.statsFeed {
            guard GitHubRelease.isLoopback(feed), let key = StatsKey("A-EU-0000000000") else { return nil }
            return StatsCenter(sender: URLSessionStatsSender(url: feed, key: key, allowLoopback: true),
                               facts: StatsFacts.current, defaults: statsTestDefaults)
        }
        guard let key = StatsKey(Bundle.main.infoDictionary?["StelixStatsKey"] as? String) else { return nil }
        return StatsCenter(sender: URLSessionStatsSender(url: StatsRequest.endpoint, key: key),
                           facts: StatsFacts.current, defaults: defaults)
    }

    /// The rule of the donation window, on the real preferences only when nothing is being tested.
    private static func makeDonation(_ options: LaunchOptions, defaults: UserDefaults) -> DonationPrompt? {
        guard options.snapshot == nil else { return nil }
        if options.show == .donation || options.show == .donationDue {
            let apart = emptyDefaults("donation-test")
            guard apart !== UserDefaults.standard else { return nil }
            if options.show == .donationDue {
                for day in 0..<DonationPrompt.neededDays {
                    let date = Date(timeIntervalSinceNow: -DonationPrompt.firstWait - Double(day) * 24 * 3600)
                    let past = DonationPrompt(defaults: apart, now: { date })
                    past.launched()
                    past.used()
                }
            }
            return DonationPrompt(defaults: apart)
        }
        guard !options.demoEngine, options.updateFeed == nil, options.statsFeed == nil else { return nil }
        return DonationPrompt(defaults: defaults)
    }

    private static let openPanelNotification = SingleInstance.openPanelNotification(
        bundleID: Bundle.main.bundleIdentifier ?? "io.github.stelix-app.stelix")

    /// Another running Stelix of this user, if this one has to give way to it.
    private static func otherInstance() -> NSRunningApplication? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated }
        let me = NSRunningApplication.current
        let instances = (running + [me]).map {
            SingleInstance.Instance(pid: $0.processIdentifier, launched: $0.launchDate)
        }
        guard let pid = SingleInstance.other(among: instances, me: me.processIdentifier) else { return nil }
        return running.first { $0.processIdentifier == pid }
    }

    /// Snapshots always start from the default values, without touching the user's.
    private static func snapshotDefaults() -> UserDefaults {
        emptyDefaults("snapshot")
    }

    /// For `--stats-feed`: kept from one launch to the next, apart from the real ones.
    private static var statsTestDefaults: UserDefaults {
        UserDefaults(suiteName: "io.github.stelix-app.stelix.stats-test") ?? emptyDefaults("stats-test")
    }

    private static func emptyDefaults(_ domain: String) -> UserDefaults {
        let name = "io.github.stelix-app.stelix.\(domain)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Another Stelix is already running: before touching anything, it is asked to open its panel and this
        // one exits (`SingleInstance`). `exit`, not `terminate`: terminate would empty the temporary folder.
        if ownsScratch, let other = Self.otherInstance() {
            Self.log.notice("another instance is running (pid \(other.processIdentifier, privacy: .public)): exiting")
            DistributedNotificationCenter.default().postNotificationName(
                Self.openPanelNotification, object: nil, userInfo: nil, deliverImmediately: true)
            other.activate()
            exit(0)
        }
        // What was left by a crash or a kill -9.
        if ownsScratch {
            StudioScratch.clear()
            models.library.clearLeftovers()
            if let updates {
                // The record of the update is among the leftovers.
                prepareWhatsNew(current: updates.current)
                updates.clearLeftovers()
                DiskImageCheck.detachLeftovers()
            }
        }
        statusItem = StatusItemController(panel: panel, controller: modeController, live: live, studio: studio,
                                          library: models.library, updates: updates)
        if options.snapshot == nil, let updates {
            updateWindow = UpdateWindowController(updates: updates)
            let gate = UpdateGate(isWanted: { updates.showsDot }, open: { [weak self] in self?.presentUpdate($0) })
            updateGate = gate
            updates.present = { gate.present($0) }
            // The run loop, never a Task: see `applicationShouldTerminate`.
            updates.quitToInstall = {
                RunLoop.main.perform {
                    MainActor.assumeIsolated { NSApp.terminate(nil) }
                }
            }
        }
        donation?.launched()
        // Before the first check for updates, so that its window waits.
        openWelcomeIfNeeded()
        whatsNewGate?.present(.automatic)
        if ownsScratch { startHourlyChecks() }
        installSigterm()
        if ownsScratch {
            // No process tap across system sleep: Live goes off and comes back, a recording stops.
            let watcher = SystemSleepWatcher(
                willSleep: { [modeController, studio] in
                    await studio.stopRecordingForSleep()
                    await modeController.systemWillSleep()
                },
                didWake: { [modeController] in modeController.systemDidWake() })
            watcher.start()
            sleepWatcher = watcher
        }
        if ownsScratch {
            DistributedNotificationCenter.default().addObserver(
                forName: Self.openPanelNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { StelixApp.shared?.statusItem?.open() }
            }
        }

        if options.show == .donation, donation != nil { openDonation() }
        if let snapshot = options.snapshot {
            takeSnapshot(of: snapshot.mode, to: snapshot.url)
        } else if let mode = options.openPanel {
            modeController.select(mode)
            statusItem?.open()
            if options.show == .notice { models.library.requestDownload(ModelID.allCases) }
        }
    }

    /// The welcome window: by itself (`WelcomeFirstRun`) or with `--show welcome`. By itself, it counts as
    /// seen as soon as it opens, and the consent as soon as it is on screen. It may be the consent alone.
    private func openWelcomeIfNeeded() {
        guard options.snapshot == nil else { return }
        let firstRun = WelcomeFirstRun(defaults: options.statsFeed == nil ? .standard : Self.statsTestDefaults)
        let asked = options.show == .welcome
        // Whoever has already answered is not asked again.
        let consent = stats.map { asked || !$0.answered } ?? false
        var opening = WelcomeFirstRun.Opening.all
        if !asked {
            guard ownsScratch, options.openPanel == nil, let due = firstRun.opening(consent: consent) else { return }
            opening = due
            firstRun.markOpened(opening)
        }
        let alone = opening == .consentOnly
        let state = WelcomeState(consent: consent, consentOnly: alone, doubleClick: NSEvent.doubleClickInterval)
        if !asked { state.onConsent = { firstRun.markConsentSeen() } }
        if let number = options.welcomeSlide, let slide = WelcomeSlide(rawValue: number - 1) { state.show(slide) }
        let welcome = WelcomeWindowController(
            state: state,
            autoInstall: AutoInstallChoice(updates: updates),
            onClose: { [weak self] in
                self?.welcomeWindow = nil
                self?.updateGate?.release()
                self?.whatsNewGate?.release()
            },
            onAnswer: { [weak self] allowed in self?.stats?.answer(allowed) },
            onDone: { [weak self] in
                // The consent alone is a question: answered, there is nothing to go on to.
                guard !alone else { return }
                self?.panel.givesBackKeyboard = true
                self?.statusItem?.open()
            })
        welcomeWindow = welcome
        updateGate?.hold()
        whatsNewGate?.hold()
        donation?.otherWindowShown()
        welcome.show()
    }

    /// The notes of a version nobody saw installing: their window opens once, after the welcome window if
    /// there is one.
    private func prepareWhatsNew(current: AppVersion) {
        guard let news = WhatsNew.take(work: updateData.work, current: current, defaults: updateData.defaults) else { return }
        let window = UpdateWindowController(whatsNew: news)
        whatsNewWindow = window
        whatsNewGate = UpdateGate(isWanted: { true }, open: { [donation] _ in
            donation?.otherWindowShown()
            window.show(activating: false)
        })
    }

    // MARK: - Donations

    /// What counts as a day of use, and Live turning itself off: with the panel closed, a moment to ask.
    private func noteForDonation(_ event: Event) {
        switch event {
        case .live(.running), .stemsReady: donation?.used()
        case .live(.stoppedForSilence): considerDonation()
        default: break
        }
    }

    /// The panel has closed, or Live went off by itself. A moment later, so that a panel opened again, or a
    /// window that made the panel close, comes first.
    private func considerDonation() {
        guard donation != nil else { return }
        donationTask?.cancel()
        donationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, self.donation?.isDue == true, self.donationMoment.isFree else { return }
            self.openDonation()
        }
    }

    /// With a file picker open the panel counts as open, even if the menu bar icon has closed it.
    private var donationMoment: DonationMoment {
        DonationMoment(panelOpen: panel.isVisible || panel.holdOpen, liveSelected: modeController.selected == .live,
                       studioBusy: studio.busy, updateWaiting: updates?.showsDot ?? false,
                       otherWindowOpen: NSApp.windows.contains { $0 is DialogWindow && $0.isVisible },
                       quitting: isTerminating)
    }

    /// By itself, without taking the keyboard. Opening it is enough to count as asked: a quit, or a crash,
    /// doesn't bring it back. An update found meanwhile waits for it to close.
    private func openDonation() {
        donation?.asked()
        updateGate?.hold()
        let window = donationWindow ?? UpdateWindowController(
            donate: { [weak self] in self?.openDonationPage() },
            onClosed: { [weak self] in self?.updateGate?.release() })
        donationWindow = window
        window.show(activating: false)
    }

    private func openDonationPage() {
        donation?.asked()
        NSWorkspace.shared.open(AppInfo.donationURL)
    }

    /// The update window: by itself without taking the keyboard; from Settings (or Check Now) in
    /// front, with the panel closed (a click on the window would close it anyway). A Check Now
    /// that answers after the panel was closed opens it like an automatic one: the user may be
    /// typing elsewhere by then.
    private func presentUpdate(_ how: UpdateCenter.Presentation) {
        let activate = how == .requested && panel.isVisible
        if activate { panel.hide() }
        donation?.otherWindowShown()
        updateWindow?.show(activating: activate)
    }

    /// At launch and then every hour, a look at whether a day has passed since the last check
    /// (`UpdateCenter.checkIfDue`): a Mac that stays on for weeks still hears of a new version. And at
    /// whether a week has passed since the last statistics (`StatsCenter.sendIfDue`), if they are on.
    private func startHourlyChecks() {
        guard updates != nil || stats != nil else { return }
        let check: @MainActor @Sendable () -> Void = { [updates, stats] in
            if let updates { Task { await updates.checkIfDue() } }
            if let stats { Task { await stats.sendIfDue() } }
        }
        check()
        let timer = Timer(timeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in check() }
        }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common)
        hourlyTimer = timer
    }

    /// Answers `.terminateLater` and finishes in a MainActor Task. That is why `NSApp.terminate`
    /// must never be called from inside a Task or a MainActor job: terminate opens a nested
    /// run loop that waits for the answer, and the MainActor jobs that give it would no longer start
    /// (this is the block seen with SIGTERM). Call it from an AppKit action or from
    /// `RunLoop.main.perform`, as `installSigterm` does.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateLater }
        isTerminating = true
        panel.hide()
        Task {
            await studio.finishSaving(cancellingTransposed: true)
            await modeController.shutdown()
            if ownsScratch {
                StudioScratch.clear()
                installUpdate()
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// The last thing before exiting, with the engine and the sidecar gone: a staged update takes the place of
    /// the app. If the user asked for a restart, a small shell waits for this process to end and opens the
    /// app, also when the swap failed: then the old one says so.
    private func installUpdate() {
        guard let updates else { return }
        switch updates.installAtQuit() {
        case .none:
            return
        case .installed(let relaunch):
            Self.log.notice("update installed, relaunch: \(relaunch, privacy: .public)")
            if relaunch { openAfterExit() }
        case .failed(let relaunch):
            Self.log.error("update not installed, relaunch: \(relaunch, privacy: .public)")
            if relaunch { openAfterExit() }
        }
    }

    private func openAfterExit() {
        let command = UpdateInstaller.relaunch(pid: getpid(), app: bundleURL)
        let process = Process()
        process.executableURL = command.tool
        process.arguments = command.arguments
        do {
            try process.run()
        } catch {
            Self.log.error("the app can't be opened again")
        }
    }

    /// SIGTERM takes the same path as ⌘Q: engine shut down before exiting.
    private func installSigterm() {
        // A handler that does nothing, not SIG_IGN: the engine starts with SIGTERM at default.
        SignalCatch.withoutAction(SIGTERM)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            // Not inside the GCD block: terminate opens a nested run loop that waits for
            // shutdown(), and the MainActor jobs go through the same main queue. From the run loop, yes.
            RunLoop.main.perform {
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
        }
        source.resume()
        sigterm = source
    }

    private func takeSnapshot(of mode: Mode, to url: URL) {
        panel.plainBackground = true
        // A click elsewhere on the Mac (someone using it) would close the panel before the PNG.
        panel.holdOpen = true
        modeController.select(mode)
        // Without a visible menu bar (e.g. from a script) the panel opens at the center of the screen.
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let anchor = statusItem?.anchor ?? .zero
        panel.show(anchor: anchor == .zero ? NSRect(x: screen.midX, y: screen.maxY, width: 0, height: 0) : anchor)
        switch options.show {
        case .settings:
            settings.open()
        case .about:
            settings.open()
            settings.showAbout()
        case .settingsAll:
            settings.open()
            models.library.requestDownload(ModelID.allCases)
        case .update:
            settings.open()
            Task { [updates] in await updates?.checkNow() }
        case .notice:
            switch mode {
            case .original: models.library.requestDownload(ModelID.allCases)
            case .live: models.library.requestDownload(ModelCatalog.models(for: live.level))
            case .studio: models.library.requestDownload(ModelCatalog.models(for: studio.level))
            }
        case .welcome, .donation, .donationDue, nil:
            break
        }
        Task {
            // The Studio arrives listening after DemoEngine's fake separation (about 2.9 s).
            try? await Task.sleep(for: .milliseconds(mode == .studio ? 3500 : 2500))
            var code: Int32 = 1
            if let png = panel.renderPNG() {
                do {
                    try png.write(to: url)
                    code = 0
                } catch {
                    Self.log.error("snapshot: \(error.localizedDescription, privacy: .public)")
                }
            }
            await modeController.shutdown()
            exit(code)
        }
    }
}
