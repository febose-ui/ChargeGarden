import SwiftUI
import Charts
import AppKit

struct PowerModeWidget: View {
    @ObservedObject var model: BatteryModel
    var forceExpanded = false
    var body: some View {
        let highSupported = model.powerModes["highSupported"] as? Bool ?? false
        if forceExpanded || !model.state.preferences.compactPowerMode || model.lowPowerBattery || model.lowPowerAdapter || model.powerModes["battery"] as? String == "high" || model.powerModes["adapter"] as? String == "high" {
            if highSupported {
                // Macs with High Power Mode: Automatic / Low / High per power source.
                CareCard(title: AppText.WidgetPowerMode.energyMode, symbol: "leaf") {
                    modePicker(AppText.WidgetPowerMode.onBattery, source: "battery", high: true)
                    modePicker(AppText.WidgetPowerMode.onPowerAdapter, source: "adapter", high: true)
                }
            } else {
                CareCard(title: AppText.WidgetPowerMode.lowPowerMode, symbol: "leaf") {
                    Picker(AppText.WidgetPowerMode.lowPowerMode, selection: Binding(get: { LowPowerPolicy.from(battery: model.powerModes["battery"] as? String, adapter: model.powerModes["adapter"] as? String) }, set: { policy in Task { await model.setLowPowerPolicy(policy) } })) {
                        ForEach(LowPowerPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.disabled(!model.gardenReady || model.busy || !model.lowPowerSupported)
                    if !model.gardenReady { Text(AppText.WidgetPowerMode.installTheHelperToChangeLowPower).dsFont(style: .caption2).foregroundStyle(.secondary) }
                    else if !model.lowPowerSupported { Text(AppText.WidgetPowerMode.thisMacDoesnTSupportLowPower).dsFont(style: .caption2).foregroundStyle(.secondary) }
                }
            }
        }
    }
    func modePicker(_ title: String, source: String, high: Bool) -> some View {
        Picker(title, selection: Binding(get: { model.powerModes[source] as? String ?? "automatic" }, set: { mode in Task { await model.setPowerMode(mode, source: source) } })) {
            Text(AppText.WidgetPowerMode.automatic).tag("automatic"); Text(AppText.WidgetPowerMode.lowPower).tag("low"); if high { Text(AppText.WidgetPowerMode.highPower).tag("high") }
        }.disabled(!model.gardenReady || model.busy)
    }
}
/// Apps Using Significant Energy (spec section 1). Helper processes count toward the app that
/// launched them, as in macOS; Quit appears when the pointer is over a row.
