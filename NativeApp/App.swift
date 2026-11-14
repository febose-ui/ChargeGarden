import SwiftUI
import AppKit
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Show ChargeGarden's notifications even while the app is frontmost.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list] }
    private var quitting = false
    private var statusController: StatusBarController?
    func applicationDidFinishLaunching(_ notification: Notification) {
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
        if !model.state.preferences.showOnStartup { DispatchQueue.main.async { NSApplication.shared.windows.filter { $0.title == "ChargeGarden" }.forEach { $0.orderOut(nil) } } }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        sender.windows.first(where: { $0.title == "ChargeGarden" })?.makeKeyAndOrderFront(nil)
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = BatteryModel.shared
        guard !quitting, model.gardenReady, model.state.preferences.stopOnQuit && model.directControl || model.careValues["manualSleep"] as? Bool == true else { model.finishUI(); return .terminateNow }
        quitting = true
        Task {
            do {
                if model.state.preferences.stopOnQuit && model.directControl { try await model.perform(.init(action: .pause)) }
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
    @StateObject private var model = BatteryModel.shared
    var body: some Scene {
        WindowGroup("ChargeGarden") {
            ReferenceAppView(model: model).onOpenURL { url in
                do { let request = try AutomationRequest(url: url); Task { await model.run(request) } }
                catch { model.message = error.localizedDescription }
            }
        }.defaultSize(width: 1000, height: 810).windowResizability(.contentMinSize)
    }
}
#endif
