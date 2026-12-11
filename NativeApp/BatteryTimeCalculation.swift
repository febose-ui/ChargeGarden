import Foundation

/// The dashboard time tile's own estimate. macOS only reports a directional estimate in narrow
/// states and knows nothing about ChargeGarden's target limit, so a plugged/held battery often
/// gets no useful answer at all. This calculation uses the same measured battery capacity,
/// voltage and power as the rest of the app. It deliberately labels a plugged-idle runtime as
/// "if unplugged": while the adapter is carrying the Mac there is no real countdown to empty.
enum BatteryTimeCalculation {
    enum Kind: Equatable {
        case chargingToLimit
        case runtimeIfUnplugged
        case runtimeOnBattery
    }
    struct Estimate: Equatable {
        var kind: Kind
        var minutes: Int
    }

    static func estimate(snapshot: BatterySnapshot, targetLimit: Int) -> Estimate? {
        guard snapshot.available, snapshot.capacity > 0, snapshot.voltage.isFinite, snapshot.voltage > 0,
              (1...100).contains(snapshot.percent) else { return nil }
        let capacityWh = Double(snapshot.capacity) / 1000 * snapshot.voltage
        guard capacityWh.isFinite, capacityWh > 0 else { return nil }
        let percent = Double(snapshot.percent)
        let target = Double(min(100, max(1, targetLimit)))

        let charging = (snapshot.chargingKnown && snapshot.charging) || (snapshot.sourceKnown && snapshot.plugged && snapshot.watts > 0.5)
        if charging, percent < target, snapshot.watts > 0.5 {
            let hours = capacityWh * (target - percent) / 100 / snapshot.watts
            if let minutes = roundedMinutes(hours) { return Estimate(kind: .chargingToLimit, minutes: minutes) }
        }

        guard let consumption = snapshot.consumptionWatts, consumption.isFinite, consumption > MeasuredConsumption.minimumWatts else { return nil }
        let hours = capacityWh * percent / 100 / consumption
        guard let minutes = roundedMinutes(hours) else { return nil }
        let onBattery = (snapshot.sourceKnown && !snapshot.plugged) || snapshot.watts < -0.5
        return Estimate(kind: onBattery ? .runtimeOnBattery : .runtimeIfUnplugged, minutes: minutes)
    }

    private static func roundedMinutes(_ hours: Double) -> Int? {
        guard hours.isFinite, hours > 0, hours * 60 < Double(Int.max) else { return nil }
        return max(1, Int((hours * 60).rounded()))
    }
}

/// One-sentence presentation of ChargeGarden's measured time estimate for the Level chart.
/// The measured value wins only for a live read; stale, paused or failed reads keep the shared
/// freshness-aware fallback instead of presenting an old calculation as current.
enum BatteryTimeCalculationCopy {
    static func text(measured: BatteryTimeCalculation.Estimate?, targetLimit: Int,
                     freshness: BatterySystemTimeEstimateReadout.Freshness, fallback: String) -> String {
        guard case .live = freshness, let measured else { return fallback }
        return liveText(measured, targetLimit: targetLimit)
    }

    static func liveText(_ estimate: BatteryTimeCalculation.Estimate, targetLimit: Int) -> String {
        let duration = DisplayFormat.compactDuration(minutes: estimate.minutes)
        switch estimate.kind {
        case .chargingToLimit:
            return CopyText.format("Time to {target} limit: {duration}", values: [
                "target": DisplayFormat.percent(Double(targetLimit)),
                "duration": duration
            ])
        case .runtimeIfUnplugged:
            return CopyText.format("Battery runtime if unplugged: {duration}", values: ["duration": duration])
        case .runtimeOnBattery:
            return CopyText.format("Time Remaining: {duration}", values: ["duration": duration])
        }
    }
}
