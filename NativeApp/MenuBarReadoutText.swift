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
        let percentage = BatteryReadoutCopy.percentageAccessibility(percent: battery.percent, available: hasReading)
        // Every fragment goes through the copy table: VoiceOver reads this whole sentence, and
        // before relay5 the freshness clauses were spliced in as raw English inside Portuguese.
        let reading = retained && hasReading && !status.isPowerSource
            ? CopyText.format("Last known {percentage}", values: ["percentage": percentage]) : percentage
        let notEnforced = model.limitEnforcement == .notEnforced
        let unsupported = model.limitEnforcement == .unsupported
        let enforcementDescription = notEnforced ? LimitEnforcementCopy.menuDescription : unsupported ? LimitEnforcementCopy.unsupportedMenuDescription : nil
        description = "ChargeGarden · " + model.statusAccessibilityTitle + (enforcementDescription.map { " · " + $0 } ?? "") + " · " + reading
            + CopyText.format(" · battery reading {status}", values: ["status": freshness.title])
            + (failed ? CopyText.tr(" · latest refresh failed") : "") + (refreshing ? CopyText.tr(" · refreshing") : "")
        var tipParts = ["ChargeGarden · " + status.title]
        if hasReading {
            tipParts.append(BatteryReadoutCopy.percentageText(percent: battery.percent, available: hasReading))
            if battery.batteryPowerReported, battery.watts.isFinite, abs(battery.watts) >= 0.5 { tipParts.append(DisplayFormat.watts(battery.watts, digits: 0, signed: true)) }
            if battery.temperature != nil { tipParts.append(model.temperatureText(battery.temperature)) }
        }
        let enforcementToolTip = notEnforced ? LimitEnforcementCopy.menuToolTip(limit: model.currentLimit) : unsupported ? LimitEnforcementCopy.unsupportedDetail : nil
        toolTip = tipParts.joined(separator: " · ") + "\n" + (enforcementToolTip.map { $0 + "\n" } ?? "")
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
