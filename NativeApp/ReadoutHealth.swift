import SwiftUI

/// Wording shared by the popover control and the AppKit menu item. Both surfaces describe the
/// same pending read, and the accessible label never claims a click was accepted when it was not.
enum BatteryReadoutCopy {
    /// Shown wherever a percentage would be until a successful sample exists. A real 0% is
    /// an available reading and still renders as "0%"; this placeholder only replaces the
    /// zeroed default snapshot, which is not a reading at all.
    static let noReadingPercentage = "—%"
    static func percentageText(percent: Int, available: Bool) -> String {
        available ? DisplayFormat.percent(Double(percent)) : noReadingPercentage
    }
    static func percentageAccessibility(percent: Int, available: Bool) -> String {
        // Spelled out, not "%": VoiceOver reads a bare percent sign in its own voice language,
        // which can differ from the app's copy language (relay7 R7-19).
        available ? CopyText.format("{percent} percent", values: ["percent": DisplayFormat.decimal(Double(percent), digits: 0)]) : CopyText.tr("Battery percentage not read yet")
    }
    /// The charge card's level line. The placeholder replaces only the zeroed default
    /// snapshot; a real 0% is an available reading and still renders as "0%".
    static func chargeLevelText(percent: Int, target: Int, available: Bool) -> String {
        "\(percentageText(percent: percent, available: available)) / \(DisplayFormat.percent(Double(target)))"
    }
    static func chargeLevelAccessibility(percent: Int, target: Int, available: Bool) -> String {
        available ? CopyText.format("Battery {percent} percent of {target} percent target", values: ["percent": DisplayFormat.decimal(Double(percent), digits: 0), "target": DisplayFormat.decimal(Double(target), digits: 0)]) : CopyText.format("Battery percentage not read yet; target {target} percent", values: ["target": DisplayFormat.decimal(Double(target), digits: 0)])
    }
    /// The ring's centre keeps the configured target visible even when the level is unknown.
    static func chargeTargetText(target: Int) -> String { CopyText.format("of {target}", values: ["target": DisplayFormat.percent(Double(target))]) }
    static func chargeRingAccessibility(percent: Int, limit: Int, available: Bool, sailingLower: Int?) -> String {
        let base = available ? CopyText.format("Battery {percent} percent, charge limit {limit} percent", values: ["percent": DisplayFormat.decimal(Double(percent), digits: 0), "limit": DisplayFormat.decimal(Double(limit), digits: 0)]) : CopyText.format("Battery percentage not read yet, charge limit {limit} percent", values: ["limit": DisplayFormat.decimal(Double(limit), digits: 0)])
        return base + (sailingLower.map { CopyText.format(", sailing from {lower} percent", values: ["lower": DisplayFormat.decimal(Double($0), digits: 0)]) } ?? "")
    }
    static func buttonTitle(refreshing: Bool) -> String { refreshing ? CopyText.tr("Refreshing…") : CopyText.tr("Retry") }
    static func accessibilityLabel(refreshing: Bool) -> String { refreshing ? CopyText.tr("Refreshing battery reading") : CopyText.tr("Retry battery reading") }
    static func accessibilityHint(refreshing: Bool) -> String {
        refreshing ? CopyText.tr("A battery read is in progress. Retry will be available again if it fails.")
                   : CopyText.tr("Reads the battery again only; charging settings are not changed.")
    }
    static func menuTitle(refreshing: Bool) -> String { refreshing ? CopyText.tr("Refreshing Battery Reading…") : CopyText.tr("Retry Battery Reading") }
    static func menuToolTip(refreshing: Bool) -> String {
        refreshing ? CopyText.tr("A battery read is in progress. Retry will be available again if it fails.")
                   : CopyText.tr("Read the battery again only; charging settings are not changed.")
    }
}

/// Presentation of the battery-health rows. Every value is keyed on the last successful snapshot
/// and on whether that snapshot actually carried the field: IOKit omits keys instead of reporting
/// a measured zero, so the model's 0/"Unknown" defaults must render as unavailable. A later failed
/// refresh keeps the last successful values and changes only the note to "Last known".
struct BatteryHealthReadout: Equatable {
    var designCapacity: String
    var maximumCapacity: String
    var macOSCapacity: String
    var condition: String
    var cycleCount: String
    var lastFullCharge: String
    /// The existing maximum-capacity health percentage, kept for the health surfaces that show it.
    /// It is only present when the snapshot carried operands for a real calculation.
    var healthPercent: String
    var note: String?

    var fields: [(String, String)] {
        [(CopyText.tr("Design Capacity"), designCapacity), (CopyText.tr("Maximum Capacity"), maximumCapacity), (CopyText.tr("macOS Capacity"), macOSCapacity),
         (CopyText.tr("macOS Condition"), condition), (CopyText.tr("Cycle Count"), cycleCount), (CopyText.tr("Last Full Charge (observed)"), lastFullCharge)]
    }

    init(snapshot: BatterySnapshot, lastFullCharge: String, lastKnown: Bool) {
        // Same locale-aware formatters as the menu-bar metrics, so the card and the menu bar can
        // never disagree on grouping ("4,600 mAh" vs "4600 mAh") or the percent sign's spacing.
        designCapacity = snapshot.designCapacityAvailable ? DisplayFormat.milliampHours(snapshot.design) : "—"
        maximumCapacity = snapshot.maximumCapacityAvailable ? DisplayFormat.milliampHours(snapshot.rawMaximumCapacity) : "—"
        macOSCapacity = snapshot.nominalCapacityAvailable ? DisplayFormat.milliampHours(snapshot.capacity) : "—"
        condition = MetricFormatting.conditionText(snapshot.condition, reported: snapshot.conditionReported)
        cycleCount = snapshot.cycleCountReported ? DisplayFormat.decimal(Double(snapshot.cycles), digits: 0, grouped: true) : "—"
        healthPercent = snapshot.healthAvailable ? DisplayFormat.percent(Double(snapshot.maximumHealth)) : "—"
        self.lastFullCharge = lastFullCharge
        if !snapshot.available {
            note = CopyText.tr("Battery health not yet read — values will appear after the first successful battery reading.")
        } else if lastKnown {
            note = CopyText.tr("Last known battery health — the latest refresh failed.")
        } else if designCapacity == "—" || maximumCapacity == "—" || macOSCapacity == "—" || condition == "—" || cycleCount == "—" || healthPercent == "—" {
            note = CopyText.tr("Some battery-health fields were not reported by this Mac.")
        } else {
            note = nil
        }
    }
}

/// Presentation of the charge card's battery level. `available` is the same availability flag
/// the header and menu bar use: false means no successful sample exists yet, while a real 0% is
/// available and renders as "0%". The configured target is independent of the reading, so it
/// stays visible (and the marker/tick stays in place) even while the level is unknown.
struct ChargeLevelReadout: Equatable {
    var percent: Int
    var target: Int
    var available: Bool
    var sailingLower: Int?
    var percentageText: String { BatteryReadoutCopy.percentageText(percent: percent, available: available) }
    var fraction: Double { available ? Double(min(100, max(0, percent))) / 100 : 0 }
    var levelText: String { BatteryReadoutCopy.chargeLevelText(percent: percent, target: target, available: available) }
    var levelAccessibility: String { BatteryReadoutCopy.chargeLevelAccessibility(percent: percent, target: target, available: available) }
    var ringTargetText: String { BatteryReadoutCopy.chargeTargetText(target: target) }
    var ringAccessibility: String { BatteryReadoutCopy.chargeRingAccessibility(percent: percent, limit: target, available: available, sailingLower: sailingLower) }
}
