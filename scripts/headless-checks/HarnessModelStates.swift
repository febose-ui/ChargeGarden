import Foundation
import SwiftUI
import AppKit
import Combine

/// Decorative continuous animation is gated on `uiVisible`. The visibility transition itself
/// must publish once even when the window is being hidden; otherwise a TimelineView or symbol
/// effect can keep running with the last visible inputs because nothing invalidates that view.
@MainActor func visibilityInvalidationRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-visibility-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 77
    let fixed = reading
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { fixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let initial = model.visibilityRevision
    model.popoverShown = true
    expect(model.uiVisible && model.visibilityRevision == initial + 1,
           "visibility: appearing publishes once so animations may start (revision \(model.visibilityRevision), initial \(initial))")
    model.popoverShown = false
    expect(!model.uiVisible && model.visibilityRevision == initial + 2,
           "visibility: hiding publishes once so continuous animation pauses (revision \(model.visibilityRevision), initial \(initial))")
    model.popoverShown = false
    expect(model.visibilityRevision == initial + 2, "visibility: an unchanged state does not redraw hidden windows")
}

/// Helper missing: every surface must say the limit is not enforced and give one next step;
/// while the first connection is pending, and with a connected (even older) helper, it must not.
@MainActor func helperMissingRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-helper-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let helper = RefusingHelper()
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 77
    reading.plugged = true; reading.sourceKnown = true; reading.charging = false; reading.chargingKnown = true
    let fixed = reading
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { fixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    _ = model.recordBatterySnapshot(fixed, at: Date(timeIntervalSinceReferenceDate: 790_000_000))
    model.state.preferences.target = 80
    let now = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func menu() -> MenuBarReadoutText { MenuBarReadoutText(model: model, battery: model.battery, now: now) }

    // Launch: nothing has answered or failed yet.
    expect(model.limitEnforcement == .connecting, "helper: before the first reply the state is connecting")
    expect(!menu().description.contains(LimitEnforcementCopy.menuDescription) && !menu().toolTip.contains(LimitEnforcementCopy.action),
           "helper: no 'not enforced' warning while still connecting")

    // A failed request: not installed, not running or not answering.
    model.helperUnreachable = true
    expect(model.limitEnforcement == .notEnforced, "helper: a failed request means the limit is not enforced")
    let missing = menu()
    expect(missing.description.contains("· limit not enforced, charging helper not connected ·"), "helper: VoiceOver says the limit is not enforced (\(missing.description))")
    expect(missing.toolTip.contains("Your 80% charge limit is paused") && missing.toolTip.contains("Install Helper…"),
           "helper: the tooltip says so and names the one next step (\(missing.toolTip))")
    expect(LimitEnforcementCopy.title(limit: model.currentLimit) == "Your 80% charge limit is paused", "helper: the banner title names the limit")
    expect(LimitEnforcementCopy.detail.contains("macOS will charge normally") && LimitEnforcementCopy.detail.contains("until it is connected"),
           "helper: the detail states the safe macOS fallback without alarm")
    expect(LimitEnforcementCopy.compactSummary.contains("Battery monitoring and insights still work") && LimitEnforcementCopy.compactSummary.contains("charge controls need the helper"),
           "helper: the compact copy says what still works and what is paused")
    expect(LimitEnforcementCopy.worksTitle == "Still available" && LimitEnforcementCopy.pausedTitle == "Needs the helper",
           "helper: the dashboard separates available monitoring from paused controls")
    expect(NSColor(model.stateHue).usingColorSpace(.sRGB) == NSColor(Hue.settings).usingColorSpace(.sRGB),
           "helper: the state colour is neutral, not the calm 'holding' teal")

    // Connected again (an older helper still applies the limit; only newer features need an update).
    model.ready = true; model.helperUnreachable = false; model.helperCurrent = false
    expect(model.limitEnforcement == .enforced, "helper: a connected older helper still enforces the limit")
    expect(!menu().description.contains(LimitEnforcementCopy.menuDescription) && !menu().toolTip.contains(LimitEnforcementCopy.action),
           "helper: no 'not enforced' warning once connected")
    expect(helper.calls.isEmpty, "helper: the checks never reach the helper (calls: \(helper.calls))")
}

/// Hardware-state truthfulness: affirmative unsupported firmware and affirmative no-battery
/// hardware are permanent availability states, not retryable empty readings. Unknown capabilities
/// stay permissive for older helpers, battery-changing actions are blocked with the correct
/// feature-specific reason, and copy never claims ChargeGarden is enforcing a limit it cannot enforce.
@MainActor func hardwareStateRegression() async {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-hardware-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let now = Date(timeIntervalSinceReferenceDate: 790_000_000)
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 77
    reading.plugged = true; reading.sourceKnown = true; reading.physicalAdapter = true
    reading.charging = false; reading.chargingKnown = true
    let fixed = reading
    let helper = RefusingHelper()
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { fixed }, now: { now },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    _ = model.recordBatterySnapshot(fixed, at: now, background: false)
    model.state.preferences.target = 80
    model.ready = true; model.gardenReady = true; model.helperUnreachable = false

    // Unknown compatibility is an older-helper transport gap, not affirmative unsupported hardware.
    model.capabilities = Capabilities()
    expect(!model.chargeControlUnsupported && model.limitEnforcement == .enforced,
           "hardware states: unknown compatibility stays permissive for older helpers")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                 physicalAdapter: true, chargingControl: true) == .none,
           "hardware states: Top Up remains available when charging control is supported")

    // A reachable helper whose compatibility response affirmatively says charge control is unsupported.
    model.capabilities.chargingControl = false
    model.capabilities.chargeControlMode = "unsupported"
    expect(model.chargeControlUnsupported && model.limitEnforcement == .unsupported,
           "hardware states: affirmative unsupported firmware is distinct from a missing helper")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                 physicalAdapter: true, chargingControl: false) == .firmware,
           "hardware states: unsupported charge-control firmware blocks Top Up")
    expect(ChargeActionAvailability.message(.firmware, for: .topUp) == AppText.ActionCopy.firmwareNoChargeControl,
           "hardware states: Top Up names missing charge control, not adapter control")
    expect(ChargeActionAvailability.message(.firmware, for: .discharge) == AppText.ActionCopy.firmwareNoAdapterControl,
           "hardware states: Discharge keeps the adapter-control reason")
    var policyInput = ChargePolicy.Inputs(percent: 77, charging: false, physicalAdapter: true, externalPower: true,
                                          batteryWatts: 0, limit: 80, sailingDelta: 5)
    policyInput.helperAvailable = true
    policyInput.chargeControlSupported = false
    expect(ChargePolicy.explanation(policyInput).contains("does not expose charge control")
           && ChargePolicy.explanation(policyInput).contains("Battery monitoring still works"),
           "hardware states: unsupported-firmware status says what is wrong and what still works")
    expect(!ChargePolicy.sailingActive(policyInput),
           "hardware states: unsupported firmware never pretends sailing is active")
    let unsupportedMenu = MenuBarReadoutText(model: model, battery: model.battery, now: now)
    expect(unsupportedMenu.description.contains(LimitEnforcementCopy.unsupportedMenuDescription)
           && unsupportedMenu.toolTip.contains(LimitEnforcementCopy.unsupportedDetail),
           "hardware states: menu VoiceOver/tooltip use unsupported-firmware copy")

    // A desktop Mac affirmatively has no smart-battery service. This differs from a laptop's
    // failed read: no retry is offered and no battery-changing action may proceed.
    var missing = BatterySnapshot(); missing.hardwareMissing = true
    _ = model.recordBatterySnapshot(missing, at: now, background: false)
    expect(model.batteryHardwareMissing && model.powerSourceReadout.state == .noBattery,
           "hardware states: no smart-battery service is an explicit no-battery state")
    expect(model.powerSourceReadout.isNeutral && model.powerSourceReadout.title == CopyText.tr("No battery found"),
           "hardware states: no-battery is neutral evidence, not a guessed power state")
    expect(!model.readoutNeedsRetry(now: now), "hardware states: no retry button is offered for absent hardware")
    expect(model.readoutLine(now: now).contains("No battery found on this Mac"),
           "hardware states: the freshness line explains absent hardware instead of a stale failure")
    expect(!model.canChangeChargeModes && !model.canSetChargeLimit,
           "hardware states: no-battery hardware disables charge-limit controls")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                 physicalAdapter: true, chargingControl: true, batteryMissing: true) == .noBattery,
           "hardware states: no-battery blocks Top Up")
    expect(ChargeActionAvailability.dischargeBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                     adapterControl: true, physicalAdapter: true, targetBelowLevel: true, batteryMissing: true) == .noBattery,
           "hardware states: no-battery blocks Discharge")
    expect(ChargeActionAvailability.stopBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                directControl: true, batteryMissing: true) == .noBattery,
           "hardware states: no-battery blocks Stop Charging")
    expect(ChargeActionAvailability.message(.noBattery, for: .topUp) == AppText.ActionCopy.noBatteryFound,
           "hardware states: no-battery blocker copy is shared")
    policyInput.chargeControlSupported = true
    policyInput.batteryMissing = true
    expect(ChargePolicy.shortcutState(policyInput) == "Exit" && ChargePolicy.explanation(policyInput).contains("has no battery"),
           "hardware states: Shortcuts and status do not invent a charging state without a battery")
    do {
        try await model.perform(AutomationRequest(action: .topUp))
        expect(false, "hardware states: performing Top Up without a battery must throw")
    } catch AutomationError.unsupported(let text) {
        expect(text == AppText.ActionCopy.noBatteryFound, "hardware states: the central no-battery preflight uses shared copy")
    } catch {
        expect(false, "hardware states: Top Up without a battery threw the wrong error: \(error)")
    }
    model.setHelperConnectionMessage(.helperError(.temperatureReadFailed))
    CopyText.setPreference("english")
    let englishHelperError = model.displayMessage
    CopyText.setPreference("portuguese")
    let portugueseHelperError = model.displayMessage
    CopyText.setPreference("english")
    expect(englishHelperError.contains("could not read the battery temperature")
           && portugueseHelperError.contains("não conseguiu ler a temperatura da bateria")
           && portugueseHelperError != englishHelperError,
           "hardware states: typed helper-error footer copy follows the active copy language")
    expect(helper.calls.isEmpty, "hardware states: the checks never reach the helper (calls: \(helper.calls))")
}
