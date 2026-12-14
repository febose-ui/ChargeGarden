import SwiftUI
import Charts
import AppKit

struct PowerModeWidget: View, Equatable {
    /// Not observed: battery percent/watts do not change this card. Immutable inputs capture every
    /// helper/preference value the body reads; the model reference remains only for mode actions.
    let model: BatteryModel
    var forceExpanded = false
    private let highSupported: Bool
    private let batteryMode: String
    private let adapterMode: String
    private let compactStyle: Bool
    private let lowBattery: Bool
    private let lowAdapter: Bool
    private let helperReady: Bool
    private let busy: Bool
    private let lowPowerSupported: Bool
    private let lowPowerSupportKnown: Bool
    private let copyLanguage: String
    private let readFailed: Bool

    init(model: BatteryModel, forceExpanded: Bool = false) {
        self.model = model
        self.forceExpanded = forceExpanded
        highSupported = model.powerModes["highSupported"] as? Bool ?? false
        batteryMode = model.powerModes["battery"] as? String ?? "automatic"
        adapterMode = model.powerModes["adapter"] as? String ?? "automatic"
        compactStyle = model.state.preferences.compactPowerMode
        lowBattery = model.lowPowerBattery
        lowAdapter = model.lowPowerAdapter
        helperReady = model.gardenReady
        busy = model.busy
        lowPowerSupported = model.lowPowerSupported
        lowPowerSupportKnown = model.lowPowerSupportKnown
        copyLanguage = model.state.preferences.copyLanguage
        readFailed = model.powerModesReadFailed
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.forceExpanded == rhs.forceExpanded && lhs.highSupported == rhs.highSupported &&
        lhs.batteryMode == rhs.batteryMode && lhs.adapterMode == rhs.adapterMode &&
        lhs.compactStyle == rhs.compactStyle && lhs.lowBattery == rhs.lowBattery && lhs.lowAdapter == rhs.lowAdapter &&
        lhs.helperReady == rhs.helperReady && lhs.busy == rhs.busy &&
        lhs.lowPowerSupported == rhs.lowPowerSupported && lhs.lowPowerSupportKnown == rhs.lowPowerSupportKnown && lhs.copyLanguage == rhs.copyLanguage && lhs.readFailed == rhs.readFailed
    }
    var body: some View {
        if readFailed {
            CareCard(title: AppText.WidgetPowerMode.energyMode, symbol: "leaf") {
                Text(AppText.WidgetPowerMode.stateUnavailable)
                    .dsFont(style: .callout, weight: .semibold)
                    .readableForeground(.orange)
                Text(AppText.WidgetPowerMode.stateUnavailableDetail)
                    .dsFont(style: .caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if forceExpanded || !compactStyle || lowBattery || lowAdapter || batteryMode == "high" || adapterMode == "high" {
            if highSupported {
                // Macs with High Power Mode: Automatic / Low / High per power source.
                CareCard(title: AppText.WidgetPowerMode.energyMode, symbol: "leaf") {
                    modePicker(AppText.WidgetPowerMode.onBattery, source: "battery", high: true)
                    modePicker(AppText.WidgetPowerMode.onPowerAdapter, source: "adapter", high: true)
                }
            } else {
                CareCard(title: AppText.WidgetPowerMode.lowPowerMode, symbol: "leaf") {
                    ScaledMenuPicker(title: AppText.WidgetPowerMode.lowPowerModePolicy, selection: Binding(get: { LowPowerPolicy.from(battery: batteryMode, adapter: adapterMode) }, set: { policy in Task<Void, Never> { await model.setLowPowerPolicy(policy) } }), options: LowPowerPolicy.allCases.map { (title: $0.title, value: $0) })
                    .disabled(!helperReady || busy || !lowPowerSupported)
                    if !helperReady { Text(AppText.WidgetPowerMode.installTheHelperToChangeLowPower).dsFont(style: .caption2).foregroundStyle(.secondary) }
                    else if !lowPowerSupportKnown { Text(AppText.FeatureDirectory.checkingHardwareSupport).dsFont(style: .caption2).foregroundStyle(.secondary) }
                    else if !lowPowerSupported { Text(AppText.WidgetPowerMode.thisMacDoesnTSupportLowPower).dsFont(style: .caption2).foregroundStyle(.secondary) }
                }
            }
        }
    }
    func modePicker(_ title: String, source: String, high: Bool) -> some View {
        var options: [(title: String, value: String)] = [
            (title: AppText.WidgetPowerMode.automatic, value: "automatic"),
            (title: AppText.WidgetPowerMode.lowPower, value: "low")
        ]
        if high { options.append((title: AppText.WidgetPowerMode.highPower, value: "high")) }
        return ScaledMenuPicker(title: title, selection: Binding(get: { source == "battery" ? batteryMode : adapterMode }, set: { mode in Task<Void, Never> { await model.setPowerMode(mode, source: source) } }), options: options)
        .disabled(!helperReady || busy)
    }
}
/// Apps Using Significant Energy (spec section 1). Helper processes count toward the app that
/// launched them, as in macOS; Quit appears when the pointer is over a row.
