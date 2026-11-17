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
        created.title = "ChargeGarden"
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
        DispatchQueue.main.async { BatteryModel.shared.visibilityChanged() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Show ChargeGarden's notifications even while the app is frontmost.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list] }
    private var quitting = false
    private var statusController: StatusBarController?
    /// chargegarden://action?name=… runs an action; chargegarden://popover toggles the popover.
    /// State-changing actions are never auto-run from a link: they need an in-app confirmation
    /// (or an explicit per-action allowlist). Popover and read-only paths stay prompt-free.
    func application(_ application: NSApplication, open urls: [URL]) {
        let model = BatteryModel.shared
        for url in urls {
            switch URLActionGate.decide(url, allowlist: model.state.preferences.urlActionAllowlist) {
            case .popover(let wanted):
                // chargegarden://popover toggles; ?state=open / ?state=closed set it explicitly.
                if wanted == nil || (wanted == "open") != (statusController?.popoverIsShown ?? false) { statusController?.togglePopover() }
            case .run(let request):
                Task { await model.run(request) }
            case .confirm(let request):
                guard confirmURLAction(request, model: model) else {
                    model.message = "Blocked a link asking to \(request.action.title.lowercased()). No battery settings were changed."
                    continue
                }
                Task { await model.run(request) }
            case .invalid(let message):
                model.message = message
            }
        }
    }

    /// Modal, in-app confirmation for a state-changing URL action. Returns true only after an
    /// explicit Allow. "Don't ask again" persists an action-scoped allowance (see
    /// `URLActionAllowlist`) — macOS does not expose the opening app for URL-scheme opens, so
    /// granting per action is the reliable equivalent of a per-source allowlist.
    @MainActor private func confirmURLAction(_ request: AutomationRequest, model: BatteryModel) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Allow this link to change battery settings?"
        alert.informativeText = "An app or web page asked ChargeGarden to \(request.action.title.lowercased()). Only allow this if you trust the source. ChargeGarden will not change charging from a link without your approval."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Cancel")
        let remember = NSButton(checkboxWithTitle: "Don't ask again for this action", target: nil, action: nil)
        remember.state = .off
        alert.accessoryView = remember
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        if remember.state == .on {
            model.state.preferences.urlActionAllowlist.allow(request.action)
            model.persist()
        }
        return true
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = BatteryModel.shared
        UNUserNotificationCenter.current().delegate = self
        if let directory = Snapshots.directory {
            NSApplication.shared.setActivationPolicy(.accessory)
            Task { await Snapshots.run(model: model, to: directory) }
            return
        }
        statusController = StatusBarController(model: model)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.statusController?.prewarmPopover() }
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
        // Show on Startup opens the popover; without a menu bar item the dashboard window opens instead.
        // The dashboard window is otherwise created lazily when opened from the popover or the Dock.
        let showPopover = model.state.preferences.showOnStartup && statusController?.statusItemVisible == true && model.state.preferences.onboardingCompleted
        let openDashboard = model.state.preferences.showOnStartup && !showPopover
        if openDashboard {
            DispatchQueue.main.async { DashboardWindowController.shared.show(model: model) }
        }
        if showPopover {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.statusController?.togglePopover() }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        DashboardWindowController.shared.show(model: BatteryModel.shared)
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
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
                let alert = NSAlert(); alert.messageText = "Charging could not be paused"; alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "Stay open"); alert.addButton(withTitle: "Quit anyway")
                sender.reply(toApplicationShouldTerminate: alert.runModal() == .alertSecondButtonReturn)
            }
        }
        return .terminateLater
    }
}
#if !SELF_TEST
@main struct ChargeGardenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    var body: some Scene {
        // An empty Settings scene is the only scene (the Dashboard is an on-demand NSWindow), but its
        // own "Settings…" item would open a blank window when the Dock icon is shown. Route ⌘, to
        // the Dashboard's General page instead.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") {
                        BatteryModel.shared.selectedTab = "general"
                        DashboardWindowController.shared.show(model: BatteryModel.shared)
                    }.keyboardShortcut(",", modifiers: .command)
                }
            }
    }
}
#endif
