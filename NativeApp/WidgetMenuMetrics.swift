import SwiftUI
import Charts
import AppKit

struct MenuMetric: Identifiable {
    let id: String; let title: String; let symbol: String
    static let catalog: [Self] = [
        .init(id: "percentage", title: "Battery Percentage", symbol: "percent"), .init(id: "hardware", title: "Hardware Percentage", symbol: "gauge"), .init(id: "temperature", title: "Temperature", symbol: "thermometer"), .init(id: "remaining", title: "Time to Full / Remaining", symbol: "clock"),
        .init(id: "health", title: "Maximum Capacity", symbol: "heart"), .init(id: "capacity", title: "macOS Capacity", symbol: "battery.100percent"), .init(id: "condition", title: "macOS Condition", symbol: "cross.case"), .init(id: "cycles", title: "Cycle Count", symbol: "clock.arrow.circlepath"),
        .init(id: "current", title: "Battery Current", symbol: "bolt"), .init(id: "voltage", title: "Battery Voltage", symbol: "bolt"), .init(id: "power", title: "Battery Power", symbol: "bolt.fill"), .init(id: "system", title: "System Load", symbol: "laptopcomputer"),
        .init(id: "adapterCurrent", title: "Adapter Current", symbol: "powerplug"), .init(id: "adapterVoltage", title: "Adapter Voltage", symbol: "powerplug"), .init(id: "adapterPower", title: "Adapter Power", symbol: "powerplug"),
        .init(id: "calibration", title: "Calibration Status", symbol: "slider.vertical.3"), .init(id: "heat", title: "Heat Protection Status", symbol: "thermometer.sun"), .init(id: "sailing", title: "Sailing Status", symbol: "paperplane"), .init(id: "topUp", title: "Top Up Status", symbol: "plus.circle")
    ]
}


/// The dashed sailing range under the charge-limit slider (spec: Sailing Mode).
/// The dashed sailing band for the level graph: charging pauses inside this range. nil when
/// sailing is off, the limit is 100, or the band would be empty or inverted — limits below
/// 20% can leave no room below the 20% band floor, and an inverted range must never reach
/// the chart or the slider's dashed line.

enum SailingBand {
    static func range(upper: Double, delta: Int) -> ClosedRange<Double>? {
        guard delta > 0, upper < 100 else { return nil }
        let lower = max(20, upper - Double(delta))
        return lower < upper ? lower...upper : nil
    }
}
