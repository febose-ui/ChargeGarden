import SwiftUI
import AppKit
import UserNotifications

@MainActor final class DashboardWindowController: NSObject, NSWindowDelegate {
    static let shared = DashboardWindowController()
    private(set) var window: NSWindow?
    func show(model: BatteryModel) {
        if let window {
            applyFrameAutosave(window, restore: model.state.preferences.restoreWindowLayout)
            NSApplication.shared.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: ReferenceAppView(model: model))
        let created = NSWindow(contentViewController: host)
        created.title = AppText.AppSurface.chargegarden
        created.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        created.setContentSize(NSSize(width: 1000, height: 810))
        created.minSize = NSSize(width: 920, height: 730)
        created.isReleasedWhenClosed = false
        created.delegate = self
        if !applyFrameAutosave(created, restore: model.state.preferences.restoreWindowLayout) { created.center() }
        window = created
        NSApplication.shared.activate(ignoringOtherApps: true)
        created.makeKeyAndOrderFront(nil)
        model.visibilityChanged()
    }
    @discardableResult
    func applyFrameAutosave(_ window: NSWindow, restore: Bool) -> Bool {
        let name = restore ? "ChargeGarden.Main" : ""
        if window.frameAutosaveName != name { return window.setFrameAutosaveName(name) }
        return false
    }
    var isVisible: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }
    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow, closed == window else { return }
        // Tear down SwiftUI + Charts + Metal backing stores whenever the Dashboard is closed.
        closed.contentViewController = nil
        window = nil
        URLCache.shared.removeAllCachedResponses()
        DispatchQueue.main.async { BatteryModel.shared.visibilityChanged() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Show ChargeGarden's notifications even while the app is frontmost.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list] }
    private var quitting = false
    private var statusController: StatusBarController?
    // LaunchServices can deliver popover links before the status item exists.
    private var pendingPopoverState: Bool?
    private var startupPopover: DispatchWorkItem?
    /// chargegarden://action?name=… runs an action; chargegarden://popover toggles the popover.
    /// Each state-changing link requires in-app confirmation. Popover links stay prompt-free.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard Snapshots.directory == nil else { return }
        let model = BatteryModel.shared
        for url in urls {
            switch URLActionGate.decide(url) {
            case .popover(let wanted):
                // chargegarden://popover toggles; ?state=open / ?state=closed set it explicitly.
                startupPopover?.cancel()
                if let statusController {
                    let shown = statusController.popoverIsShown
                    if URLActionGate.popoverTarget(wanted, shown: shown) != shown { statusController.togglePopover() }
                } else {
                    pendingPopoverState = URLActionGate.popoverTarget(wanted, shown: pendingPopoverState ?? false)
                }
            case .confirm(let request):
                guard confirmURLAction(request) else {
                    model.message = AppText.AppSurface.blockedLink(action: request.action.title.lowercased())
                    continue
                }
                Task { await model.run(request) }
            case .invalid(let message):
                model.message = message
            }
        }
    }

    /// Every incoming action has its own confirmation, with Cancel as the default.
    private func confirmURLAction(_ request: AutomationRequest) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AppText.AppSurface.allowThisLinkToChangeBatterySettings
        let action = request.action.title.lowercased()
        let description = request.action.needsTarget ? "\(action) (\(request.target)%)" : action
        alert.informativeText = AppText.AppSurface.linkConfirmation(description: description)
        alert.addButton(withTitle: AppText.Common.allow).keyEquivalent = ""
        alert.addButton(withTitle: AppText.Common.cancel).keyEquivalent = "\r"
        return alert.runModal() == .alertFirstButtonReturn
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let directory = Snapshots.directory {
            NSApplication.shared.setActivationPolicy(.accessory)
            Task { await Snapshots.run(model: BatteryModel(startPolling: false), to: directory) }
            return
        }
        let model = BatteryModel.shared
        UNUserNotificationCenter.current().delegate = self
        statusController = StatusBarController(model: model)
        if CommandLine.arguments.contains("--install-helper") || CommandLine.arguments.contains("--apply-longevity") {
            Task {
                if CommandLine.arguments.contains("--install-helper") { await model.install() }
                if CommandLine.arguments.contains("--apply-longevity") {
                    for _ in 0..<40 {
                        await model.refresh()
                        if model.gardenReady { break }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                    }
                    await model.enableLongevityProfile()
                }
            }
        }
        NSApplication.shared.setActivationPolicy(model.state.preferences.showDockIcon ? .regular : .accessory)
        if let pendingPopoverState {
            self.pendingPopoverState = nil
            if pendingPopoverState { scheduleStartupPopover() }
            return
        }
        guard !CommandLine.arguments.contains("--background") else { return }
        // Show on Startup opens the popover; without a menu bar item the dashboard window opens instead.
        // The dashboard window is otherwise created lazily when opened from the popover or the Dock.
        let showPopover = model.state.preferences.showOnStartup && statusController?.statusItemVisible == true && model.state.preferences.onboardingCompleted
        let openDashboard = model.state.preferences.showOnStartup && !showPopover
        if openDashboard {
            DispatchQueue.main.async { DashboardWindowController.shared.show(model: model) }
        }
        if showPopover { scheduleStartupPopover() }
    }
    private func scheduleStartupPopover() {
        let work = DispatchWorkItem { [weak self] in
            guard let controller = self?.statusController, !controller.popoverIsShown else { return }
            controller.togglePopover()
        }
        startupPopover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard Snapshots.directory == nil else { return false }
        DashboardWindowController.shared.show(model: BatteryModel.shared)
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Snapshots.directory == nil else { return .terminateNow }
        let model = BatteryModel.shared
        let pauseOnQuit = AppClosedPolicy.shouldPauseOnQuit(enabled: model.state.preferences.stopOnQuit, directControl: model.directControl, calibrating: model.calibrationActive, topUp: model.care?.topUp == true)
        guard !quitting, model.gardenReady, pauseOnQuit || model.careValues["manualSleep"] as? Bool == true else { model.finishUI(); return .terminateNow }
        quitting = true
        Task {
            do {
                if pauseOnQuit && model.care?.paused != true {
                    try await model.perform(.init(action: .stopCharging))
                    // Remember that this pause belongs to the quit, so the next launch releases it.
                    model.state.preferences.pausedForQuit = true; model.persist()
                }
                try await model.stopManualSleepForQuit()
                model.finishUI()
                sender.reply(toApplicationShouldTerminate: true)
            } catch {
                quitting = false
                let alert = NSAlert(); alert.messageText = AppText.AppSurface.chargingCouldNotBePaused; alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: AppText.AppSurface.stayOpen); alert.addButton(withTitle: AppText.AppSurface.quitAnyway)
                sender.reply(toApplicationShouldTerminate: alert.runModal() == .alertSecondButtonReturn)
            }
        }
        return .terminateLater
    }
}
#if !SELF_TEST
@main struct ChargeGardenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    /// Command titles are built from the copy table. Observing the model re-evaluates the app
    /// menu after a live language switch instead of leaving "Settings…" in the launch language
    /// until relaunch (relay7 R7-29).
    @ObservedObject private var copyModel = BatteryModel.shared
    private func open(_ tab: String) {
        copyModel.settingsSearchTarget = nil
        copyModel.selectedTab = tab
        DashboardWindowController.shared.show(model: copyModel)
    }

    var body: some Scene {
        // An empty Settings scene is the only scene (the Dashboard is an on-demand NSWindow), but its
        // own "Settings…" item would open a blank window when the Dock icon is shown. Route ⌘, to
        // the Dashboard's General page instead.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button(AppText.Common.settings) { open("general") }
                        .keyboardShortcut(",", modifiers: .command)
                }
                CommandGroup(replacing: .help) {
                    Button(AppText.AppSurface.help) { open("help") }
                        .keyboardShortcut("?", modifiers: .command)
                }
                CommandMenu(AppText.AppSurface.go) {
                    ForEach(Array(NavSection.all.prefix(9).enumerated()), id: \.element.id) { index, section in
                        Button(section.title) { open(section.tabs.first?.id ?? section.id) }
                            .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                    }
                }
                CommandMenu(AppText.ReferenceLayout.battery) {
                    Button(AppText.AppSurface.refreshNow) { Task { await copyModel.refresh() } }
                        .keyboardShortcut("r", modifiers: .command)
                    Divider()
                    Button(AppText.StatusBarController.topUp) {
                        Task { await copyModel.run(.init(action: .topUp)) }
                    }.disabled(copyModel.menuTopUpBlocker != .none)
                    let paused = copyModel.care?.paused == true
                    Button(paused ? AppText.StatusBarController.startCharging : AppText.StatusBarController.stopCharging) {
                        Task { await copyModel.run(.init(action: paused ? .resume : .stopCharging)) }
                    }.disabled(copyModel.menuChargingBlocker != .none)
                }
            }
    }
}
#endif
