import SwiftUI
import AppKit

struct AdvancedSleepSettings: View {
    @ObservedObject var model: BatteryModel
    @State private var showAdvanced = false
    func flag(_ key: String) -> Bool { model.config[key] as? Bool == true }
    var body: some View {
        CareCard(title: AppText.ReferenceLayout.sleepBehavior, symbol: "moon.zzz") {
            Toggle(AppText.ReferenceLayout.stopChargingWhenSleeping, isOn: Binding(get: { flag("disableChargingPreSleep") }, set: { on in Task { await model.backendDaemonSetting("/disable-charging-pre-sleep", body: Data(on ? "true".utf8 : "false".utf8)) } }))
                .disabled(!model.ready || !model.capabilities.sleepHooks || model.busy)
                .settingsSearchAnchor("sleep")
            Text(AppText.ReferenceLayout.chargingPausesRightBeforeTheMacSleeps).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.disableSleepUntilChargeLimit, isOn: Binding(get: { flag("preventSystemSleep") }, set: { on in Task { await model.backendDaemonSetting("/prevent-system-sleep", body: Data(on ? "true".utf8 : "false".utf8)) } }))
                .disabled(!model.ready || !model.capabilities.sleepHooks || model.busy)
            Text(AppText.ReferenceLayout.whilePluggedInAndChargingTowardYour).dsFont(style: .caption).foregroundStyle(.secondary)
        }
        ManualSleepWidget(model: model)
        CareCard(title: AppText.ReferenceLayout.manualSleepControl, symbol: "moon") {
            ScaledStepper(title: AppText.ReferenceLayout.reEnableSleep(at: model.state.preferences.sleepBatteryThreshold), value: model.preference(\.sleepBatteryThreshold), range: 5...95)
            Toggle(AppText.ReferenceLayout.reEnableSleepWhenUnplugged, isOn: model.preference(\.sleepOnUnplug))
            Text(AppText.ReferenceLayout.withThisOnSleepControlEndsAs).dsFont(style: .caption).foregroundStyle(.secondary)
        }
        CareCard(title: AppText.ReferenceLayout.advanced, symbol: "slider.horizontal.3") {
            DisclosureGroup(AppText.ReferenceLayout.showAdvancedSettings, isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    Text(AppText.ReferenceLayout.theseApplyWheneverChargegardenKeepsYourMac).dsFont(style: .caption).foregroundStyle(.secondary)
                    ScaledMenuPicker(title: AppText.ReferenceLayout.allowDisplaySleepAndScreenSaver, selection: model.preference(\.keepDisplayAwake), options: [
                        (title: AppText.ReferenceLayout.followMacos, value: false),
                        (title: AppText.ReferenceLayout.never, value: true)
                    ])
                    Toggle(AppText.ReferenceLayout.muteWhenDisplayIsOffAndSleep, isOn: model.preference(\.muteDuringDisplaySleep))
                    Toggle(AppText.ReferenceLayout.lockScreenWhenLidClosedWhileSleep, isOn: model.preference(\.lockWhenLidClosed))
                    Text(AppText.ReferenceLayout.locksWhenYouCloseTheLidWhile).dsFont(style: .caption).foregroundStyle(.secondary)
                    Toggle(AppText.ReferenceLayout.stopChargingWhenAppClosed, isOn: model.preference(\.stopOnQuit)).disabled(!model.directControl || !model.gardenReady)
                    Text(AppText.ReferenceLayout.onQuittingChargegardenStopsChargingAtThe).dsFont(style: .caption).foregroundStyle(.secondary)
                    Text(AppText.ReferenceLayout.whileTheMacIsShutDownNo).dsFont(style: .caption).foregroundStyle(.secondary)
                    Toggle(AppText.ReferenceLayout.dischargeWithLidClosed, isOn: Binding(get: { model.care?.keepAwakeDuringDischarge ?? false }, set: { value in Task { await model.changeCare(["keepAwakeDuringDischarge": value]) } })).disabled(!model.gardenReady || !model.capabilities.adapterControl || model.busy)
                    Text(AppText.ReferenceLayout.keepsTheMacAwakeDuringDischargeSo).dsFont(style: .caption).foregroundStyle(.secondary)
                }.padding(.top, DS.Inset.rowVertical)
            }
        }
    }
}

struct EnergyOptions: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: AppText.ReferenceLayout.energyUse, symbol: "waveform.path.ecg") {
            ScaledMenuPicker(title: AppText.ReferenceLayout.showAppsAbove, selection: model.preference(\.energyUsageThreshold), options: [
                (title: AppText.ReferenceLayout.lowUsage, value: "low"),
                (title: AppText.ReferenceLayout.mediumUsageMacosDefault, value: "medium"),
                (title: AppText.ReferenceLayout.highUsage, value: "high")
            ])
            Text(AppText.ReferenceLayout.lowListsAppsWithLightEnergyUse).dsFont(style: .caption).foregroundStyle(.secondary)
            Toggle(AppText.ReferenceLayout.includeBackgroundProcesses, isOn: model.preference(\.includeBackground))
            Text(AppText.ReferenceLayout.alsoListsBackgroundProcessesAndSystemServices).dsFont(style: .caption).foregroundStyle(.secondary)
            ScaledMenuPicker(title: AppText.ReferenceLayout.powerModeWidget, selection: model.preference(\.compactPowerMode), options: [
                (title: AppText.Common.full, value: false),
                (title: AppText.ReferenceLayout.compactOnlyWhileLowOrHighPower, value: true)
            ])
            Text(AppText.ReferenceLayout.fullAlwaysShowsPowerModeControlsCompact).dsFont(style: .caption).foregroundStyle(.secondary)
        }
    }
}
