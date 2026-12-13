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
        /// Minutes after the honesty presentation cap. The raw quotient is not presented when it
        /// exceeds one day because instantaneous power cannot support multi-day precision.
        var minutes: Int
        /// Instantaneous or thinly sampled power is necessarily rough; every surface carries the
        /// same confidence bit instead of presenting spike-driven precision.
        var lowConfidence = false
        /// True when the measured quotient exceeded `presentationCapMinutes` and was capped.
        var cappedAtPresentationLimit = false
    }

    /// Measured power is too noisy for multi-day countdown precision. Cap presentation at one
    /// day and say “more than 24 hours” instead of turning a tiny measured rate into weeks of
    /// false certainty. Twenty-four hours is also the app's existing scheduling/time horizon.
    static let presentationCapMinutes = 24 * 60

    /// Smoothed measured rates over the user's existing estimate window. Consumption uses the
    /// shared MeasuredConsumption rule (SystemLoad first, signed discharge second); charge rate
    /// uses only real positive battery power. Missing battery operands do not become zero-rate
    /// samples because TelemetryPoint carries the explicit availability flag.
    struct RateWindow: Equatable {
        var consumptionWatts: Double?
        var chargeWatts: Double?
        var powerSamples: Int
    }
    static func rates(points: [TelemetryPoint], windowMinutes: Int, now: Date) -> RateWindow {
        guard windowMinutes > 0 else { return RateWindow(consumptionWatts: nil, chargeWatts: nil, powerSamples: 0) }
        let start = now.addingTimeInterval(-Double(windowMinutes) * 60)
        // Telemetry is time-ordered. Binary-search the window ends instead of scanning all of a
        // long/corrupt history on every hero, chart and menu-bar refresh.
        var lower = 0, upper = points.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if points[middle].time < start { lower = middle + 1 } else { upper = middle }
        }
        let first = lower
        upper = points.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if points[middle].time <= now { lower = middle + 1 } else { upper = middle }
        }
        let windowSamples = points[first..<lower]
        // Duplicate rows are repeated evidence of one instant, not independent measurements.
        // Keep the later row (TelemetryChronology's stable ordering rule) so a duplicated spike
        // cannot count twice and manufacture an averaged rate the battery never sustained.
        var samples: [TelemetryPoint] = []
        samples.reserveCapacity(windowSamples.count)
        for point in windowSamples {
            if let last = samples.last, last.time == point.time { samples[samples.count - 1] = point }
            else { samples.append(point) }
        }
        let consumption = samples.compactMap(\.consumptionWatts)
        let charge = samples.compactMap { point -> Double? in
            guard let watts = point.measuredBatteryWatts, watts.isFinite, watts > MeasuredConsumption.minimumWatts else { return nil }
            return watts
        }
        let powerBearingSamples = samples.filter { point in
            point.consumptionWatts != nil || (point.measuredBatteryWatts ?? 0) > MeasuredConsumption.minimumWatts
        }.count
        return RateWindow(consumptionWatts: consumption.isEmpty ? nil : consumption.reduce(0, +) / Double(consumption.count),
                          chargeWatts: charge.isEmpty ? nil : charge.reduce(0, +) / Double(charge.count),
                          powerSamples: powerBearingSamples)
    }

    /// The one measured estimate used by the hero, charts and menu bar. Optional rate arguments
    /// are smoothed inputs; absent smoothing falls back to the current measured rate and is
    /// marked low-confidence by the caller rather than silently changing the formula.
    static func estimate(snapshot: BatterySnapshot, targetLimit: Int,
                         consumptionWatts smoothedConsumption: Double? = nil,
                         chargeWatts smoothedCharge: Double? = nil,
                         lowConfidence: Bool = false) -> Estimate? {
        let fullChargeCapacity = snapshot.capacity > 0 ? snapshot.capacity : snapshot.rawMaximumCapacity
        guard snapshot.available, fullChargeCapacity > 0, snapshot.voltage.isFinite, snapshot.voltage > 0,
              (0...100).contains(snapshot.percent) else { return nil }
        let capacityWh = Double(fullChargeCapacity) / 1000 * snapshot.voltage
        guard capacityWh.isFinite, capacityWh > 0 else { return nil }
        let percent = Double(snapshot.percent)
        let target = Double(min(100, max(1, targetLimit)))

        let measuredWatts = snapshot.batteryPowerReported ? snapshot.watts : 0
        let charging = (snapshot.chargingKnown && snapshot.charging) || (snapshot.sourceKnown && snapshot.plugged && measuredWatts > 0.5)
        let chargeRate = smoothedCharge ?? measuredWatts
        if charging, percent < target, chargeRate > 0.5 {
            let hours = capacityWh * (target - percent) / 100 / chargeRate
            if let minutes = roundedMinutes(hours) {
                return Estimate(kind: .chargingToLimit, minutes: minutes.minutes, lowConfidence: lowConfidence, cappedAtPresentationLimit: minutes.capped)
            }
        }

        guard let consumption = smoothedConsumption ?? snapshot.consumptionWatts, consumption.isFinite, consumption > MeasuredConsumption.minimumWatts else { return nil }
        let hours = capacityWh * percent / 100 / consumption
        guard let minutes = roundedMinutes(hours) else { return nil }
        let onBattery = (snapshot.sourceKnown && !snapshot.plugged) || measuredWatts < -0.5
        return Estimate(kind: onBattery ? .runtimeOnBattery : .runtimeIfUnplugged, minutes: minutes.minutes, lowConfidence: lowConfidence, cappedAtPresentationLimit: minutes.capped)
    }

    private static func roundedMinutes(_ hours: Double) -> (minutes: Int, capped: Bool)? {
        guard hours.isFinite, hours > 0, hours * 60 < Double(Int.max) else { return nil }
        let exact = max(1, Int((hours * 60).rounded()))
        return (min(exact, presentationCapMinutes), exact > presentationCapMinutes)
    }
}

/// One-sentence presentation of ChargeGarden's measured time estimate for the Level chart.
/// The measured value wins only for a live read; stale, paused or failed reads keep the shared
/// freshness-aware fallback instead of presenting an old calculation as current.
enum BatteryTimeCalculationCopy {
    /// Full chart/specification sentence for the measured estimate. The fallback is never a
    /// different operating-system estimate: missing data says so, stale data is labelled last
    /// known, and a post-event transition waits rather than reusing the pre-event direction.
    static func text(measured: BatteryTimeCalculation.Estimate?, targetLimit: Int,
                     freshness: BatterySystemTimeEstimateReadout.Freshness) -> String {
        switch freshness {
        case .live:
            guard let measured else { return CopyText.tr("No measured time estimate") }
            return liveText(measured, targetLimit: targetLimit)
        case .unavailable:
            return CopyText.tr("Time estimate unavailable — no successful battery reading yet")
        case .waiting(let kind):
            return CopyText.format("Time estimate paused {event} — waiting for a fresh battery reading", values: ["event": kind.afterText])
        case .lastKnown(let date, let attemptFailed):
            guard let measured else {
                return attemptFailed ? CopyText.tr("Time estimate unavailable — latest refresh failed")
                                     : CopyText.tr("Time estimate unavailable — battery reading is out of date")
            }
            return CopyText.format("Last known: {estimate} · {time}", values: [
                "estimate": liveText(measured, targetLimit: targetLimit),
                "time": DisplayFormat.time(date)
            ])
        }
    }

    static func liveText(_ estimate: BatteryTimeCalculation.Estimate, targetLimit: Int) -> String {
        let duration = durationText(estimate)
        let value = estimate.lowConfidence && !estimate.cappedAtPresentationLimit ? CopyText.format("roughly {duration}", values: ["duration": duration]) : duration
        switch estimate.kind {
        case .chargingToLimit:
            return CopyText.format("Time to {target} limit: {duration}", values: [
                "target": DisplayFormat.percent(Double(targetLimit)),
                "duration": value
            ])
        case .runtimeIfUnplugged:
            return CopyText.format("Battery runtime if unplugged: {duration}", values: ["duration": value])
        case .runtimeOnBattery:
            return CopyText.format("Time Remaining: {duration}", values: ["duration": value])
        }
    }
    /// Full-surface duration text. The cap is explicit copy, not silent clamping.
    static func durationText(_ estimate: BatteryTimeCalculation.Estimate) -> String {
        estimate.cappedAtPresentationLimit ? CopyText.tr("more than 24 hours") : DisplayFormat.compactDuration(minutes: estimate.minutes)
    }

    /// Compact value used by tiles and the menu bar. `>24h` carries the same bound where a
    /// sentence cannot fit; chart/specification copy spells it out in the active copy language.
    static func compactDurationText(_ estimate: BatteryTimeCalculation.Estimate) -> String {
        guard !estimate.cappedAtPresentationLimit else { return ">24h" }
        if estimate.minutes >= 60 {
            return String(DisplayFormat.compactDuration(minutes: estimate.minutes).replacingOccurrences(of: "h" + DisplayFormat.unitSpace, with: "h").dropLast())
        }
        return DisplayFormat.decimal(Double(estimate.minutes), digits: 0) + "m"
    }

    /// Compact menu-bar form of the same measured estimate. The arrow is direction, `~` is the
    /// shared low-confidence marker; no separate macOS estimate is interleaved on this surface.
    static func menuText(_ estimate: BatteryTimeCalculation.Estimate) -> String {
        let arrow = estimate.kind == .chargingToLimit ? "↑" : "↓"
        return (estimate.lowConfidence && !estimate.cappedAtPresentationLimit ? "~" : "") + arrow + compactDurationText(estimate)
    }
}
