import Foundation

/// Optional helper endpoints must fail honestly: no stale calibration phase and no stale energy
/// mode survives an IPC or payload failure, while recovery clears the explicit unavailable state.
@MainActor func helperOptionalFailureRegression() async {
    func makeModel(_ fake: SwarmIntentBackend, _ name: String) -> BatteryModel {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cg-helper-failures-\(name)-\(UUID().uuidString).json")
        return BatteryModel(backend: fake, store: StateStore(url: file), startPolling: false,
                            expectedHelperRelease: nil, batteryReader: { BatterySnapshot() },
                            dailyStats: DailyStatsStore(url: file.deletingLastPathComponent().appendingPathComponent("daily-\(UUID().uuidString).json")))
    }

    do {
        let fake = SwarmIntentBackend()
        fake.failTelemetryReadOnce = true
        let model = makeModel(fake, "telemetry")
        await model.refresh()
        expect(model.calibrationReadFailed && model.calibrationActive && model.calibration.isEmpty,
               "helper failures: a failed calibration telemetry read is explicit, conservative and non-stale")
        expect(model.calibrationPhaseTitle == AppText.WidgetCalibration.stateUnavailable,
               "helper failures: unavailable calibration state is named instead of shown as Idle or stale")
        model.lastCalibrationPoll = Date.distantPast
        await model.refresh()
        expect(!model.calibrationReadFailed && !model.calibrationActive,
               "helper failures: a later successful calibration telemetry read recovers the unavailable state")

        fake.malformedTelemetryOnce = true
        model.lastCalibrationPoll = Date.distantPast
        model.lastCalibrationData = nil
        await model.refresh()
        expect(model.calibrationReadFailed && model.calibrationActive,
               "helper failures: malformed calibration telemetry is explicit rather than silently Idle")
    }

    do {
        let fake = SwarmIntentBackend()
        fake.failPowerReadOnce = true
        let model = makeModel(fake, "power")
        await model.refresh()
        expect(model.powerModesReadFailed && model.powerModes.isEmpty,
               "helper failures: a failed power-mode read is explicit and non-stale")
        model.lastActivityRead = Date.distantPast
        await model.refresh()
        expect(!model.powerModesReadFailed && model.powerModes["battery"] as? String == "automatic",
               "helper failures: a later successful power-mode read recovers the unavailable state")

        fake.malformedPowerOnce = true
        model.lastActivityRead = Date.distantPast
        model.lastPowerData = nil
        await model.refresh()
        expect(model.powerModesReadFailed && model.powerModes.isEmpty,
               "helper failures: malformed power-mode JSON is explicit and non-stale")

        fake.emptyPowerOnce = true
        model.lastActivityRead = Date.distantPast
        model.lastPowerData = nil
        await model.refresh()
        expect(model.powerModesReadFailed && model.powerModes.isEmpty,
               "helper failures: a power-mode payload missing both source modes is not presented as automatic")
    }
}
