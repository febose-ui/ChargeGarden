import Foundation
// Central copy for view surfaces. These values deliberately preserve the exact wording that
// used to live at each call site; dynamic sentences are typed functions beside these constants.
// Keeping copy in AppText makes terminology consistent and gives future translation extraction
// one complete inventory instead of hundreds of anonymous literals.

extension AppText {
    enum PowerFlow {
        static var adapterMac: String { CopyText.tr("Adapter → Mac") }
        static var adapterBattery: String { CopyText.tr("Adapter → Battery") }
        static var batteryMac: String { CopyText.tr("Battery → Mac") }
        static var powerSourceNotYetRead: String { CopyText.tr("Power source not yet read") }
        static var powerSourceNotReported: String { CopyText.tr("Power source not reported") }
        static var pluggedInAdapterPowerNotReported: String { CopyText.tr("Plugged in · adapter power not reported") }
        static var lastKnownFailed: String { CopyText.tr("last known · failed") }
        static var lastKnown: String { CopyText.tr("last known") }
        static var waitingAfterWake: String { CopyText.tr("waiting after wake") }
        static var waitingAfterPowerChange: String { CopyText.tr("waiting after power change") }
        static var powerSourceNotYetReadSentence: String { CopyText.tr("Power source not yet read.") }
        static var powerSourceNotReportedThisReadingDidn: String { CopyText.tr("Power source not reported: this reading didn't say whether the charger is connected.") }
        static var pluggedInTheChargerIsConnectedBut: String { CopyText.tr("Plugged in: the charger is connected, but adapter power isn't reported yet.") }
        static var pluggedInBatteryPowerIsnTReported: String { CopyText.tr("Plugged in: battery power isn't reported for this reading.") }
        static var pluggedInTheBatteryIsIdleNo: String { CopyText.tr("Plugged in: the battery is idle; no charge or discharge is measured.") }
        static var atYourLimitTheChargerPowersThe: String { CopyText.tr("At your limit: the charger powers the Mac directly and the battery rests.") }
        static var chargingTheChargerRunsTheMacAnd: String { CopyText.tr("Charging: the charger runs the Mac and the rest goes into the battery.") }
        static var onBatteryTheBatteryIsTheOnly: String { CopyText.tr("On battery: the battery is the only source, but its power isn't reported.") }
        static var onBatteryTheBatteryIsTheOnlySource: String { CopyText.tr("On battery: the battery is the only source.") }
        static var pluggedInTheBatteryIsSupplyingSome: String { CopyText.tr("Plugged in: the battery is supplying some of the power right now.") }
        static var chargerTooWeakTheBatteryCoversWhat: String { CopyText.tr("Charger too weak: the battery covers what the charger can't.") }
        static var lastKnownPowerFlowTheLatestRefresh: String { CopyText.tr("Last known power flow; the latest refresh failed") }
        static var lastKnownPowerFlow: String { CopyText.tr("Last known power flow") }
        static var lastKnownPowerFlowPrefix: String { CopyText.tr("Last known power flow ") }
        static var waitingForAFreshReading: String { CopyText.tr(", waiting for a fresh reading") }
        static var theLatestRefreshFailed: String { CopyText.tr("; the latest refresh failed") }
        static var powerFlow: String { CopyText.tr("Power flow. ") }
        static var soc: String { CopyText.tr("SoC") }
        static var display: String { CopyText.tr("Display") }
        static var usb: String { CopyText.tr("USB") }
        static var other: String { CopyText.tr("Other") }
        static var hidePowerFlow: String { CopyText.tr("Hide Power Flow") }
        static var showPowerFlow: String { CopyText.tr("Show Power Flow") }
        static var hideWhatIsUsingThePower: String { CopyText.tr("Hide what is using the power") }
        static var showWhatIsUsingThePower: String { CopyText.tr("Show what is using the power") }
        static var powerFlowTitle: String { CopyText.tr("Power Flow") }
        static var adapter: String { CopyText.tr("Adapter") }
        static var unplugged: String { CopyText.tr("Unplugged") }
        static var unknown: String { CopyText.tr("Unknown") }
        static var notRead: String { CopyText.tr("Not read") }
        static var theLastKnownReadingDidnTInclude: String { CopyText.tr("The last known reading didn't include a power breakdown.") }
        static var thisMacDoesnTReportAPower: String { CopyText.tr("This Mac doesn't report a power breakdown.") }
        static var measuring: String { CopyText.tr("Measuring…") }
        static var chargerConversionLoss: String { CopyText.tr("Charger conversion loss") }
        static var socIsTheChipCpuGpuNeural: String { CopyText.tr("SoC is the chip (CPU, GPU, Neural Engine, memory). Display and USB appear when the Mac reports them; Other is everything not measured separately. Streams under 1 W are hidden.") }
        static var battery: String { CopyText.tr("Battery") }
        static var mac: String { CopyText.tr("Mac") }
        static var charging: String { CopyText.tr("Charging") }
        static var discharging: String { CopyText.tr("Discharging") }
        static func socWatts(_ watts: Double) -> String { CopyText.format("SoC {watts}", values: ["watts": DisplayFormat.watts(watts)]) }
        static var notMeasured: String { CopyText.tr("not measured") }
    }
}

extension AppText {
    enum WidgetCalibration {
        static var limit: String { CopyText.tr("Limit") }
        static var calibrationMode: String { CopyText.tr("Calibration Mode") }
        static var chargeFullyDischargeTo10ChargeFully: String { CopyText.tr("Charge fully → discharge to 10% → charge fully → return to limit") }
        static var resume: String { CopyText.tr("Resume") }
        static var pause: String { CopyText.tr("Pause") }
        static var startCalibration: String { CopyText.tr("Start Calibration…") }
        static var startCalibrationConfirmation: String { CopyText.tr("Start Calibration?") }
        static var start: String { CopyText.tr("Start") }
        static var keepThePowerAdapterConnectedTheFull: String { CopyText.tr("Keep the power adapter connected. The full cycle can take several hours.") }
        static var progressLabel: String { CopyText.tr("Calibration progress") }
        static func progressValue(step: Int, count: Int, stage: String) -> String {
            CopyText.format("Step {step} of {count}: {stage}", values: ["step": "\(step)", "count": "\(count)", "stage": stage])
        }
        static var stoppedDetail: String { CopyText.tr("Calibration stopped before it finished. Check the power adapter, then stop it and try again.") }
        static var stateUnavailable: String { CopyText.tr("Calibration state unavailable") }
        static var stateUnavailableDetail: String { CopyText.tr("ChargeGarden could not read the helper's calibration state. Charge controls stay paused until it answers again.") }
    }
}

extension AppText {
    enum WidgetCharge {
        static var discharge: String { CopyText.tr("Discharge") }
        static var theHelperRestoresAdapterPowerWhenThe: String { CopyText.tr("The helper restores adapter power when the target is reached.") }
        static var chargeLimit: String { CopyText.tr("Charge Limit") }
        static var chargeLimitLabel: String { CopyText.tr("Charge limit") }
        static var presets: String { CopyText.tr("Presets") }
        static var chargeLimitSlider: String { CopyText.tr("Charge limit slider") }
        static var target: String { CopyText.tr("Target") }
        static var chargeLimitPercentage: String { CopyText.tr("Charge limit percentage") }
        static var cancelTopUp: String { CopyText.tr("Cancel Top Up") }
        static var topUp: String { CopyText.tr("Top Up") }
        static var restoreYourRegularChargeLimit: String { CopyText.tr("Restore your regular charge limit") }
        static var chargeTo100Once: String { CopyText.tr("Charge to 100% once") }
        static var stopDischarge: String { CopyText.tr("Stop Discharge") }
        static var dischargeAction: String { CopyText.tr("Discharge…") }
        static var resumeCharging: String { CopyText.tr("Resume Charging") }
        static var stopCharging: String { CopyText.tr("Stop Charging") }
        static var directControlUnavailable: String { CopyText.tr("This helper can't pause charging directly.") }
        static var targetMustBeBelowLevel: String { CopyText.tr("Enter a target below the current battery level.") }
        static var applyChargeLimit: String { CopyText.tr("Apply charge limit") }
        static var newChargeLimitsMustBe80Or: String { CopyText.tr("New charge limits must be 80% or higher.") }
        static var macOSIsRunningABatteryCalibration: String { CopyText.tr("macOS is running a battery calibration") }
        static var onPower: String { CopyText.tr("On power") }
        static var noTimeEstimate: String { CopyText.tr("No time estimate") }
        static var roughEstimate: String { CopyText.tr("rough estimate") }
        static var lastKnownFailed: String { CopyText.tr("last known · failed") }
        static var lastKnown: String { CopyText.tr("last known") }
        static func toLimit(_ target: Int) -> String { CopyText.format("to {target} limit", values: ["target": DisplayFormat.percent(Double(target))]) }
        static var ifUnplugged: String { CopyText.tr("if unplugged") }
        static var time: String { CopyText.tr("Time") }
        static var temperature: String { CopyText.tr("Temperature") }
    }
}

extension AppText {
    enum WidgetEnergy {
        static var appsUsingSignificantEnergy: String { CopyText.tr("Apps Using Significant Energy") }
        static var noAppsAboveTheSelectedEnergyLevel: String { CopyText.tr("No apps above the selected energy level.") }
        static var lowerTheThresholdInEnergyUseOr: String { CopyText.tr("Lower the threshold in Energy Use, or check again while apps are busier.") }
        static var quit: String { CopyText.tr("Quit") }
        static var measuredEnergyImpactMacosPowermetricsAveragedOver: String { CopyText.tr("Measured energy impact (macOS powermetrics), averaged over recent samples.") }
        static var installTheHelperToMeasureEnergyUsage: String { CopyText.tr("Install the helper to measure energy usage.") }
        static var updateTheHelperToMeasureEnergyUsage: String { CopyText.tr("Update the helper to measure energy usage.") }
        static var energySamplerUnavailable: String { CopyText.tr("Energy sampler unavailable") }
        /// The written form of a sampler failure. Its translated template MUST keep the
        /// translated `energySamplerUnavailable` prefix, because `contentState` uses that
        /// prefix to decide whether the detailed reason may be shown; the harness pins this
        /// in both languages.
        static func energySamplerUnavailableReason(_ error: String) -> String {
            CopyText.format("Energy sampler unavailable: {error}", values: ["error": error])
        }
        static var energyMeasurementIsnTAvailableRightNow: String { CopyText.tr("Energy measurement isn't available right now.") }
        static var high: String { CopyText.tr("High") }
        static var medium: String { CopyText.tr("Medium") }
        static var low: String { CopyText.tr("Low") }
    }
}

extension AppText {
    enum WidgetManualSleep {
        static var sleepControl: String { CopyText.tr("Sleep Control") }
        static var preventingSleep: String { CopyText.tr("Preventing Sleep") }
        static var sleep: String { CopyText.tr("Sleep") }
        static var untilYouStopIt: String { CopyText.tr("Until you stop it (∞)") }
        static var yourMacSleepsNormally: String { CopyText.tr("Your Mac sleeps normally.") }
        static var prevent: String { CopyText.tr("Prevent") }
        static var indefinitely: String { CopyText.tr("Indefinitely (∞)") }
        static var custom: String { CopyText.tr("Custom…") }
        static var preventSleepFor: String { CopyText.tr("Prevent sleep for") }
        static var start: String { CopyText.tr("Start") }
    }
}

extension AppText {
    enum WidgetPowerMode {
        static var energyMode: String { CopyText.tr("Energy Mode") }
        static var onBattery: String { CopyText.tr("On Battery") }
        static var onPowerAdapter: String { CopyText.tr("On Power Adapter") }
        static var lowPowerMode: String { CopyText.tr("Low Power Mode") }
        static var lowPowerModePolicy: String { CopyText.tr("Low Power Mode policy") }
        static var installTheHelperToChangeLowPower: String { CopyText.tr("Install the helper to change Low Power Mode.") }
        static var thisMacDoesnTSupportLowPower: String { CopyText.tr("This Mac doesn't support Low Power Mode.") }
        static var automatic: String { CopyText.tr("Automatic") }
        static var lowPower: String { CopyText.tr("Low Power") }
        static var highPower: String { CopyText.tr("High Power") }
        static var stateUnavailable: String { CopyText.tr("Energy mode state unavailable") }
        static var stateUnavailableDetail: String { CopyText.tr("ChargeGarden could not read the current power mode. Controls are disabled until the helper answers again.") }
    }
}

extension AppText {
    enum WidgetSpecifications {
        static var name: String { CopyText.tr("Name") }
        static var manufacturer: String { CopyText.tr("Manufacturer") }
        static var adapterFirmware: String { CopyText.tr("Adapter Firmware") }
        static var unavailable: String { CopyText.tr("Unavailable") }
        static var current: String { CopyText.tr("Current") }
        static var voltage: String { CopyText.tr("Voltage") }
        static var power: String { CopyText.tr("Power") }
        static var ratedPower: String { CopyText.tr("Rated Power") }
        static var powerSourceNotYetReadAdapterReadings: String { CopyText.tr("Power source not yet read — adapter readings will appear after the first battery reading.") }
        static var lastKnownAdapterReadingsTheLatestRefresh: String { CopyText.tr("Last known adapter readings — the latest refresh failed.") }
        static var unpluggedConnectAChargerToSeeLive: String { CopyText.tr("Unplugged — connect a charger to see live adapter readings.") }
        static var batteryHealth: String { CopyText.tr("Battery Health") }
        static var powerAdapterSpecs: String { CopyText.tr("Power Adapter Specs") }
        static var batterySpecs: String { CopyText.tr("Battery Specs") }
    }
}

extension AppText {
    enum WidgetsChartsGraph {
        static var leftAndRightArrowStepThroughRecorded: String { CopyText.tr("Left and Right Arrow step through recorded samples; Escape stops inspecting.") }
        static var estimate: String { CopyText.tr("Estimate") }
        static var current: String { CopyText.tr("Current") }
        static var average15M: String { CopyText.tr("Average · 15 m") }
        static var average1H: String { CopyText.tr("Average · 1 h") }
        static var inspectSamples: String { CopyText.tr("Inspect samples") }
        static var noSamplesInThisWindow: String { CopyText.tr("No samples in this window") }
        static var showsTheExactRecordedSampleAndIts: String { CopyText.tr("Shows the exact recorded sample and its timestamp.") }
        static var showsTheExactRecordedSampleUsePrevious: String { CopyText.tr("Shows the exact recorded sample. Use Previous sample and Next sample to step through history.") }
    }
}

extension AppText {
    enum WidgetsChartsInspection {
        static var previousSampleLeftArrowWhileTheChart: String { CopyText.tr("Previous sample (Left Arrow while the chart is focused)") }
        static var previousSample: String { CopyText.tr("Previous sample") }
        static var nextSampleRightArrowWhileTheChart: String { CopyText.tr("Next sample (Right Arrow while the chart is focused)") }
        static var nextSample: String { CopyText.tr("Next sample") }
        static var sampleInspection: String { CopyText.tr("Sample inspection") }
        static var stopInspectingEscapeWhileTheChartIs: String { CopyText.tr("Stop inspecting (Escape while the chart is focused)") }
        static var stopInspectingSamples: String { CopyText.tr("Stop inspecting samples") }
    }
}

extension AppText {
    enum WidgetsChartsTelemetryChart {
        static var from: String { CopyText.tr("From") }
        static var to: String { CopyText.tr("To") }
        static var lower: String { CopyText.tr("Lower") }
        static var upper: String { CopyText.tr("Upper") }
        static var time: String { CopyText.tr("Time") }
        static var segment: String { CopyText.tr("Segment") }
        static var noSamplesFrom: String { CopyText.tr("No samples from") }
        static var noSamplesTo: String { CopyText.tr("No samples to") }
        static var noSamples: String { CopyText.tr("No samples") }
        static var lastSampleBeforeNoSampleInterval: String { CopyText.tr("Last sample before no-sample interval") }
        static var inspectedSample: String { CopyText.tr("Inspected sample") }
        static var noReading: String { CopyText.tr("No reading") }
        static var noMeasuredSamples: String { CopyText.tr(": no measured samples.") }
    }
}

extension AppText {
    enum WidgetsCore {
        static var chargeControl: String { CopyText.tr("Charge control") }
        static var status: String { CopyText.tr("Status") }
        static var specifications: String { CopyText.tr("Specifications") }
        static var batteryHealth: String { CopyText.tr("Battery Health") }
        static var healthGauge: String { CopyText.tr("Health Gauge") }
        static var powerAdapterSpecs: String { CopyText.tr("Power Adapter Specs") }
        static var powerFlow: String { CopyText.tr("Power Flow") }
        static var energyMode: String { CopyText.tr("Energy Mode") }
        static var batteryLevel: String { CopyText.tr("Battery Level") }
        static var batteryCycles: String { CopyText.tr("Battery Cycles") }
        static var batteryTemperature: String { CopyText.tr("Battery Temperature") }
        static var powerConsumption: String { CopyText.tr("Power Consumption") }
        static var maximumCapacity: String { CopyText.tr("Maximum Capacity") }
        static var highUsageApps: String { CopyText.tr("High Usage Apps") }
        static var calibrationMode: String { CopyText.tr("Calibration Mode") }
        static var sleepControl: String { CopyText.tr("Sleep Control") }
        static var dragToReorder: String { CopyText.tr("Drag to reorder") }
        static var moveUp: String { CopyText.tr("Move up") }
        static var moveDown: String { CopyText.tr("Move down") }
        static var removeWidget: String { CopyText.tr("Remove widget") }
        static var dashboard: String { CopyText.tr("Dashboard") }
        static var addWidget: String { CopyText.tr("Add Widget") }
        static var editLayout: String { CopyText.tr("Edit Layout") }
        static var widgets: String { CopyText.tr("Widgets") }
        static var yourDashboardIsEmpty: String { CopyText.tr("Your dashboard is empty") }
        static var useAddWidgetToChooseWhatTo: String { CopyText.tr("Use Add Widget to choose what to show.") }
    }
}
