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
        available ? "\(DisplayFormat.decimal(Double(percent), digits: 0)) percent" : "Battery percentage not read yet"
    }
    /// The charge card's level line. The placeholder replaces only the zeroed default
    /// snapshot; a real 0% is an available reading and still renders as "0%".
    static func chargeLevelText(percent: Int, target: Int, available: Bool) -> String {
        "\(percentageText(percent: percent, available: available)) / \(DisplayFormat.percent(Double(target)))"
    }
    static func chargeLevelAccessibility(percent: Int, target: Int, available: Bool) -> String {
        available ? "Battery \(percent)% of \(target)% target" : "Battery percentage not read yet; target \(target)%"
    }
    /// The ring's centre keeps the configured target visible even when the level is unknown.
    static func chargeTargetText(target: Int) -> String { "of \(target)%" }
    static func chargeRingAccessibility(percent: Int, limit: Int, available: Bool, sailingLower: Int?) -> String {
        let base = available ? "Battery \(percent) percent, charge limit \(limit) percent" : "Battery percentage not read yet, charge limit \(limit) percent"
        return base + (sailingLower.map { ", sailing from \($0) percent" } ?? "")
    }
    static func buttonTitle(refreshing: Bool) -> String { refreshing ? "Refreshing…" : "Retry" }
    static func accessibilityLabel(refreshing: Bool) -> String { refreshing ? "Refreshing battery reading" : "Retry battery reading" }
    static func accessibilityHint(refreshing: Bool) -> String {
        refreshing ? "A battery read is in progress. Retry will be available again if it fails."
                   : "Reads the battery again only; charging settings are not changed."
    }
    static func menuTitle(refreshing: Bool) -> String { refreshing ? "Refreshing Battery Reading…" : "Retry Battery Reading" }
    static func menuToolTip(refreshing: Bool) -> String {
        refreshing ? "A battery read is in progress. Retry will be available again if it fails."
                   : "Read the battery again only; charging settings are not changed."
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
        [("Design Capacity", designCapacity), ("Maximum Capacity", maximumCapacity), ("macOS Capacity", macOSCapacity),
         ("macOS Condition", condition), ("Cycle Count", cycleCount), ("Last Full Charge (observed)", lastFullCharge)]
    }

    init(snapshot: BatterySnapshot, lastFullCharge: String, lastKnown: Bool) {
        designCapacity = snapshot.designCapacityAvailable ? "\(snapshot.design) mAh" : "—"
        maximumCapacity = snapshot.maximumCapacityAvailable ? "\(snapshot.rawMaximumCapacity) mAh" : "—"
        macOSCapacity = snapshot.nominalCapacityAvailable ? "\(snapshot.capacity) mAh" : "—"
        condition = snapshot.conditionReported ? snapshot.condition : "—"
        cycleCount = snapshot.cycleCountReported ? String(snapshot.cycles) : "—"
        healthPercent = snapshot.healthAvailable ? "\(snapshot.maximumHealth)%" : "—"
        self.lastFullCharge = lastFullCharge
        if !snapshot.available {
            note = "Battery health not yet read — values will appear after the first successful battery reading."
        } else if lastKnown {
            note = "Last known battery health — the latest refresh failed."
        } else if designCapacity == "—" || maximumCapacity == "—" || macOSCapacity == "—" || condition == "—" || cycleCount == "—" || healthPercent == "—" {
            note = "Some battery-health fields were not reported by this Mac."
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
