#if SELF_TEST
import Foundation

// Relay9 ui-a11y checks: source-level regressions for the keyboard/VoiceOver contracts that
// cannot be driven without opening windows. These remain deterministic and never create an
// NSApplication, status item or view host.
@MainActor func swarmUIAccessibilityChecks() {
    let appDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    func source(_ name: String) -> String {
        (try? String(contentsOf: appDirectory.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    let statusBar = source("StatusBarController.swift") + source("StatusBarModels.swift")
    expect(statusBar.contains("NSAccessibility.post") && statusBar.contains("announcementRequested"),
           "status transitions are posted as VoiceOver announcements")
    expect(statusBar.contains("setAccessibilityLabel") && statusBar.contains("setAccessibilityValue"),
           "separate menu-bar metric items expose both an accessible label and value")
    expect(statusBar.contains("metricAccessibilityToolTip"),
           "separate menu-bar metric tooltips follow the live value")

    // The planner is the behavioural part of the announcement contract: launch never speaks,
    // repeated publications of the same state never repeat it, and a real transition speaks once.
    var planner = AccessibilityAnnouncementPlanner()
    expect(planner.plan(key: "charging", message: "Charging") == nil,
           "VoiceOver announcement planner stays silent for the initial state")
    expect(planner.plan(key: "charging", message: "Charging") == nil,
           "VoiceOver announcement planner does not repeat an unchanged state")
    expect(planner.plan(key: "holding", message: "Holding charge") == "Holding charge",
           "VoiceOver announcement planner announces a real transition once")
    expect(planner.plan(key: "holding", message: "Holding charge") == nil,
           "VoiceOver announcement planner does not announce the new state again")
    expect(planner.plan(key: "charging", message: "Charging") == "Charging",
           "VoiceOver announcement planner treats a later reverse transition as a new state")
    expect(StatusBarAccessibility.metricAccessibilityToolTip(title: "Power", value: "12.3 W") == "ChargeGarden · Power · 12.3 W",
           "separate metric tooltip includes the live value")
    expect(StatusBarAccessibility.metricAccessibilityToolTip(title: "Power", value: "") == "ChargeGarden · Power",
           "separate metric tooltip omits an empty value")
    expect(StatusBarAccessibility.announcementMessage(title: "Charging", freshness: .delayed, attemptFailed: true)
           == "Charging · battery reading delayed · latest refresh failed",
           "VoiceOver state announcements include stale-read and failure context")
    expect(StatusBarAccessibility.announcementMessage(title: "Charging", freshness: .current, attemptFailed: false) == "Charging",
           "VoiceOver state announcements stay concise for a current successful read")

    let energy = source("WidgetEnergy.swift")
    expect(energy.contains("@FocusState") && energy.contains("focusedQuit") && energy.contains(".focused($focusedQuit"),
           "energy quit controls become visible when keyboard focus reaches them")
    expect(energy.contains("quitVisible") && energy.contains("hovered == row.pid"),
           "energy quit controls keep hover disclosure while adding focus disclosure")

    let popover = source("Popover.swift")
    expect(popover.contains("PopoverHeaderActionFocus") && popover.contains(".focused($headerActionFocus"),
           "popover edit and done controls participate in managed keyboard focus")
    expect(popover.contains("headerActionFocus = editing ? .done : .edit"),
           "leaving popover edit mode restores keyboard focus to the edit control")
    expect(popover.contains("!editing") && popover.contains("editHandle"),
           "the bottom edit handle is not a keyboard stop while editing is already active")
}
#endif
