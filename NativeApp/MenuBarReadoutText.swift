import AppKit
import SwiftUI
import Combine
import os

struct MenuBarReadoutText: Equatable {
    var description: String
    var toolTip: String

    /// `battery` is the snapshot the menu bar draws (the shared readout's last successful one).
    @MainActor init(model: BatteryModel, battery: BatterySnapshot, now: Date) {
        let freshness = model.readoutStatus(now: now)
        let failed = model.readoutAttemptFailed
        let hasReading = battery.available
        let refreshing = model.readoutRefreshing
        let status = model.statusReadout
        // Same classification as the Status heading and sentence: a power-source heading already
        // says "Last known power source…"; a mode heading (Calibration, Top Up, …) carries no
        // reading freshness, so the percentage itself is marked whenever the reading is retained,
        // not only after a failed refresh.
        let retained: Bool = { if case .lastKnown = status.freshness { return true } else { return false } }()
        let retainedPrefix = retained && hasReading && !status.isPowerSource ? "Last known " : ""
        let notEnforced = model.limitEnforcement == .notEnforced
        description = "ChargeGarden · " + model.statusAccessibilityTitle + (notEnforced ? " · " + LimitEnforcementCopy.menuDescription : "") + " · " + retainedPrefix + BatteryReadoutCopy.percentageAccessibility(percent: battery.percent, available: hasReading) + " · battery reading " + freshness.title + (failed ? " · latest refresh failed" : "") + (refreshing ? " · refreshing" : "")
        var tipParts = ["ChargeGarden · " + status.title]
        if hasReading {
            tipParts.append(BatteryReadoutCopy.percentageText(percent: battery.percent, available: hasReading))
            if battery.watts.isFinite, abs(battery.watts) >= 0.5 { tipParts.append(DisplayFormat.watts(battery.watts, digits: 0, signed: true)) }
            if battery.temperature != nil { tipParts.append(model.temperatureText(battery.temperature)) }
        }
        toolTip = tipParts.joined(separator: " · ") + "\n" + (notEnforced ? LimitEnforcementCopy.menuToolTip(limit: model.currentLimit) + "\n" : "")
            + status.explanation + "\n" + model.readoutLine(now: now)
    }

    /// The context menu's Retry item, or nil when the readout needs no retry. Disabled while the
    /// shared read is pending, matching the popover button.
    @MainActor static func retryItem(model: BatteryModel) -> (title: String, enabled: Bool, toolTip: String)? {
        guard model.readoutNeedsRetry() else { return nil }
        let refreshing = model.readoutRefreshing
        return (BatteryReadoutCopy.menuTitle(refreshing: refreshing), !refreshing, BatteryReadoutCopy.menuToolTip(refreshing: refreshing))
    }
}
