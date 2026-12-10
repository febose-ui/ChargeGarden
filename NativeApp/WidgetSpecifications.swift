import SwiftUI
import Charts
import AppKit

struct SpecificationsWidget: View {
    @ObservedObject var model: BatteryModel
    var type: String
    var healthReadout: BatteryHealthReadout { model.healthReadout }
    var fields: [(String, String)] {
        switch type {
        case "health": return healthReadout.fields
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
    var healthNote: String? { type == "health" ? healthReadout.note : nil }
    var adapterNote: String? {
        guard type == "adapter" else { return nil }
        if !model.battery.available { return AppText.WidgetSpecifications.powerSourceNotYetReadAdapterReadings }
        if model.readoutAttemptFailed { return AppText.WidgetSpecifications.lastKnownAdapterReadingsTheLatestRefresh }
        if !model.battery.plugged { return AppText.WidgetSpecifications.unpluggedConnectAChargerToSeeLive }
        return nil
    }
    var cardNote: String? { healthNote ?? adapterNote }
    var body: some View {
        CareCard(title: type == "health" ? AppText.WidgetSpecifications.batteryHealth : type == "adapter" ? AppText.WidgetSpecifications.powerAdapterSpecs : AppText.WidgetSpecifications.batterySpecs, symbol: type == "health" ? "heart" : type == "adapter" ? "powerplug" : "bolt") {
            SpecRows(rows: fields)
            if let note = cardNote { Text(note).dsFont(style: .caption2).foregroundStyle(.secondary) }
        }
    }
}
/// Headline state above a telemetry chart. Health and cycles can be absent from an otherwise
/// valid sample, so their headline may describe the latest measured value inside the visible
/// window instead of the latest point. A missing value never becomes zero, and no sample outside
/// the selected window is consulted.
