import SwiftUI
import Charts
import AppKit

struct SpecificationsWidget: View, Equatable {
    /// Immutable presentation snapshot. These cards show slow-moving hardware facts, so observing
    /// the whole BatteryModel made every battery watt/percent tick rebuild three dashboard cards.
    /// The exact rendered strings are the equality inputs: a real adapter/health/capacity change
    /// still invalidates the card, while unrelated live power movement does not.
    var type: String
    private let cardTitle: String
    private let rows: [(String, String)]
    private let note: String?

    init(model: BatteryModel, type: String) {
        self.type = type
        cardTitle = type == "health" ? AppText.WidgetSpecifications.batteryHealth : type == "adapter" ? AppText.WidgetSpecifications.powerAdapterSpecs : AppText.WidgetSpecifications.batterySpecs
        rows = Self.rows(model: model, type: type)
        note = Self.note(model: model, type: type)
    }

    private static func rows(model: BatteryModel, type: String) -> [(String, String)] {
        switch type {
        case "health": return model.healthReadout.fields
        case "adapter":
            // While unplugged the live adapter readings are not measurements — don't show 0.00 A /
            // 0 W as if they were. Keep cached identity, mark live values as unavailable.
            let available = model.battery.available
            let plugged = available && model.battery.plugged
            return [(AppText.WidgetSpecifications.name, model.battery.adapterName ?? AppText.WidgetSpecifications.unavailable), (AppText.WidgetSpecifications.manufacturer, model.battery.adapterManufacturer), (AppText.WidgetSpecifications.adapterFirmware, model.battery.adapterFirmware ?? AppText.WidgetSpecifications.unavailable),
                    (AppText.WidgetSpecifications.current, plugged ? model.metric("adapterCurrent") : "—"), (AppText.WidgetSpecifications.voltage, plugged ? model.metric("adapterVoltage") : "—"), (AppText.WidgetSpecifications.power, plugged ? model.metric("adapterPower") : "—"),
                    (AppText.WidgetSpecifications.ratedPower, model.battery.adapterMaxWatts > 0 ? DisplayFormat.watts(model.battery.adapterMaxWatts, digits: 0) : "—")]
        default: return model.state.preferences.specificationFields.map { key in (MenuMetric.catalog.first(where: { $0.id == key })?.title ?? key.capitalized, model.metric(key)) }
        }
    }

    private static func note(model: BatteryModel, type: String) -> String? {
        if type == "health" { return model.healthReadout.note }
        guard type == "adapter" else { return nil }
        if !model.battery.available { return AppText.WidgetSpecifications.powerSourceNotYetReadAdapterReadings }
        if model.readoutAttemptFailed { return AppText.WidgetSpecifications.lastKnownAdapterReadingsTheLatestRefresh }
        if !model.battery.plugged { return AppText.WidgetSpecifications.unpluggedConnectAChargerToSeeLive }
        return nil
    }

    private static func rowsEqual(_ lhs: [(String, String)], _ rhs: [(String, String)]) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.type == rhs.type && lhs.cardTitle == rhs.cardTitle && rowsEqual(lhs.rows, rhs.rows) && lhs.note == rhs.note
    }

    var body: some View {
        CareCard(title: cardTitle, symbol: type == "health" ? "heart" : type == "adapter" ? "powerplug" : "bolt") {
            SpecRows(rows: rows)
            if let note { Text(note).dsFont(style: .caption2).foregroundStyle(.secondary) }
        }
    }
}
/// Headline state above a telemetry chart. Health and cycles can be absent from an otherwise
/// valid sample, so their headline may describe the latest measured value inside the visible
/// window instead of the latest point. A missing value never becomes zero, and no sample outside
/// the selected window is consulted.
