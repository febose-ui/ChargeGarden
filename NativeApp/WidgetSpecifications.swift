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
            return [("Name", model.battery.adapterName), ("Manufacturer", model.battery.adapterManufacturer), ("Adapter Firmware", model.battery.adapterFirmware ?? "Unavailable"),
                    ("Current", plugged ? model.metric("adapterCurrent") : "—"), ("Voltage", plugged ? model.metric("adapterVoltage") : "—"), ("Power", plugged ? model.metric("adapterPower") : "—"),
                    ("Rated Power", model.battery.adapterMaxWatts > 0 ? DisplayFormat.watts(model.battery.adapterMaxWatts, digits: 0) : "—")]
        default: return model.state.preferences.specificationFields.map { key in (MenuMetric.catalog.first(where: { $0.id == key })?.title ?? key.capitalized, model.metric(key)) }
        }
    }
    var healthNote: String? { type == "health" ? healthReadout.note : nil }
    var adapterNote: String? {
        guard type == "adapter" else { return nil }
        if !model.battery.available { return "Power source not yet read — adapter readings will appear after the first battery reading." }
        if model.readoutAttemptFailed { return "Last known adapter readings — the latest refresh failed." }
        if !model.battery.plugged { return "Unplugged — connect a charger to see live adapter readings." }
        return nil
    }
    var cardNote: String? { healthNote ?? adapterNote }
    var body: some View {
        CareCard(title: type == "health" ? "Battery Health" : type == "adapter" ? "Power Adapter Specs" : "Battery Specs", symbol: type == "health" ? "heart" : type == "adapter" ? "powerplug" : "bolt") {
            SpecRows(rows: fields)
            if let note = cardNote { Text(note).font(.caption2).foregroundStyle(.secondary) }
        }
    }
}
/// Headline state above a telemetry chart. Health and cycles can be absent from an otherwise
/// valid sample, so their headline may describe the latest measured value inside the visible
/// window instead of the latest point. A missing value never becomes zero, and no sample outside
/// the selected window is consulted.
