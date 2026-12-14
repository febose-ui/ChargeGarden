import Foundation

/// Pure decision rules shared by the menu bar, popover, Shortcuts, URL actions and schedules.
/// Everything here is side-effect free so the self-test build can check each rule from the
/// feature spec without touching the hardware.
enum ChargePolicy {
    static func typedTarget(_ text: String, in range: ClosedRange<Int>) -> Int? {
        guard let target = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), range.contains(target) else { return nil }
        return target
    }

    /// The four states the Live Status icon shows (spec: "Live Status Icons").
    enum LiveState: String, CaseIterable, Equatable {
        case charging          // plugged in, energy from the adapter, battery charging
        case holding           // plugged in, energy from the adapter, charging paused
        case pluggedDischarging // plugged in, but the battery is powering the Mac (Discharge, or adapter too weak)
        case onBattery         // unplugged
        var title: String {
            switch self {
            case .charging: return CopyText.tr("Plugged in · charging")
            case .holding: return CopyText.tr("Plugged in · holding charge")
            case .pluggedDischarging: return CopyText.tr("Plugged in · running on battery")
            case .onBattery: return CopyText.tr("On battery")
            }
        }
    }
    struct Inputs: Equatable {
        var percent: Int
        var charging: Bool
        /// A cable/charger is physically attached (stays true while ChargeGarden switches the adapter off).
        var physicalAdapter: Bool
        /// macOS currently takes power from the adapter (false while Discharge has it switched off).
        var externalPower: Bool
        /// Battery power in watts; negative while the battery supplies the Mac.
        var batteryWatts: Double
        var limit: Int
        var sailingDelta: Int
        var topUp = false
        var heatHeld = false
        var paused = false
        var discharging = false
        var calibrating = false
        var helperAvailable = true
        /// Desktop-Mac evidence: there is no battery to charge or monitor. Distinct from a
        /// temporary telemetry failure and deliberately not inferred from an unavailable read.
        var batteryMissing = false
        /// Affirmative helper/firmware compatibility evidence. Unknown capabilities stay true so
        /// an older helper is not misclassified as unsupported hardware.
        var chargeControlSupported = true
        /// Explicit availability/source facts from the last successful reading. They default to
        /// true so the pure decision rules keep their existing behavior; presentation passes the
        /// real flags so a missing key is never turned into a power state.
        var available = true
        var sourceKnown = true
        var chargingKnown = true
        /// Measured system load and the adapter's reported rated watts. Only a measured load
        /// above the reported capacity is evidence that the charger cannot keep up.
        var systemWatts: Double?
        var adapterCapacityWatts: Double?
    }

    /// A plugged-in Mac counts as "discharging" when the adapter is switched off by Discharge, or
    /// when it draws more than 0.5 W from the battery (charger too weak for the load).
    static func liveState(_ s: Inputs) -> LiveState {
        guard s.physicalAdapter else { return .onBattery }
        if s.charging { return .charging }
        if s.discharging || !s.externalPower || s.batteryWatts < -0.5 { return .pluggedDischarging }
        return .holding
    }

    /// Sailing is "active" only while it is what keeps the battery from charging: plugged in, not
    /// charging, inside the sailing range below the limit, and no other mode owns charging.
    static func sailingActive(_ s: Inputs) -> Bool {
        guard s.chargeControlSupported, s.sailingDelta > 0, s.physicalAdapter, s.externalPower, !s.charging else { return false }
        guard !s.topUp, !s.heatHeld, !s.paused, !s.discharging, !s.calibrating, s.limit < 100 else { return false }
        let lower = max(20, s.limit - s.sailingDelta)
        return s.percent < s.limit && s.percent >= lower
    }

    /// Values for the Shortcuts "Get State" action (spec order: Charging, Pause, Sailing,
    /// Discharging, Topup, HeatProtect, Calibration, Exit).
    static func shortcutState(_ s: Inputs) -> String {
        if s.batteryMissing || !s.helperAvailable { return "Exit" }
        if s.calibrating { return "Calibration" }
        if s.heatHeld { return "HeatProtect" }
        if s.topUp { return "Topup" }
        if s.discharging || (s.physicalAdapter && !s.externalPower) { return "Discharging" }
        if s.charging { return "Charging" }
        if sailingActive(s) { return "Sailing" }
        if !s.physicalAdapter { return "Discharging" }
        return "Pause"
    }

    /// "Pause Charging" (Shortcuts / Schedule) sets the charge limit to the current percentage.
    static func pauseTarget(percent: Int) -> Int { min(100, max(20, percent)) }

    enum DischargePlan: Equatable { case discharge(Int), setLimit(Int) }
    /// Schedule "Discharge to": below the current level it discharges; at or above it, it only sets
    /// the limit so the Mac charges toward it (spec: Schedule → Task Actions).
    static func dischargePlan(target: Int, percent: Int) -> DischargePlan {
        target < percent ? .discharge(target) : .setLimit(target)
    }

    /// Plain-words status for the Status widget and tooltip. Explicit helper modes are reported
    /// from their own flags and are never inferred from a power reading. Without a successful
    /// reading, or without a reported power source/charging status, the sentence stays neutral
    /// instead of guessing a state. "At your limit" is asserted only when the observed level is
    /// exactly the configured limit, charging is explicitly stopped, and the source is known;
    /// "charger can't keep up" only when a measured system load exceeds the adapter's reported
    /// capacity. Otherwise the same readings get neutral, setting-versus-measurement wording.
    static func explanation(_ s: Inputs) -> String {
        if s.batteryMissing { return CopyText.tr("This Mac has no battery, so charging control and battery monitoring are unavailable. You can use the Mac normally on adapter power; no ChargeGarden action is needed.") }
        if !s.helperAvailable { return CopyText.tr("The charging helper isn't connected, so ChargeGarden is only watching the battery.") }
        if !s.chargeControlSupported { return CopyText.tr("This Mac's firmware does not expose charge control, so ChargeGarden can't enforce the configured limit here. Battery monitoring still works; use macOS Battery Settings for built-in charging options.") }
        if s.calibrating { return CopyText.format("Calibration Mode is running. It charges to full, discharges to 10%, charges to full again and then returns to your {limit} limit.", values: ["limit": DisplayFormat.percent(Double(s.limit))]) }
        if s.heatHeld { return CopyText.tr("The battery is too warm, so charging is paused until it cools down (checked every 5 minutes).") }
        if s.topUp { return s.percent >= 100 ? CopyText.tr("Top Up reached 100% and holds it while you stay plugged in. Unplug to go back to your usual limit.") : CopyText.tr("Top Up is charging to 100% once. When you unplug, your usual limit comes back.") }
        if s.discharging { return CopyText.format("Discharging to {limit} while plugged in: the adapter is switched off until the battery gets there.", values: ["limit": DisplayFormat.percent(Double(s.limit))]) }
        if s.paused { return CopyText.tr("Charging is stopped. Start charging again from the popover or menu bar.") }
        if s.chargingKnown && sailingActive(s) { return CopyText.format("Sailing: the battery rests between {lower} and {limit} and only charges again at the lower edge.", values: ["lower": DisplayFormat.percent(Double(max(20, s.limit - s.sailingDelta))), "limit": DisplayFormat.percent(Double(s.limit))]) }
        guard s.available else { return CopyText.tr("The power source has not been read yet. ChargeGarden will update it when a battery reading succeeds.") }
        guard s.sourceKnown else { return CopyText.tr("This reading didn't report whether the charger is connected, so ChargeGarden won't guess the power source.") }
        if !s.externalPower && s.chargingKnown && s.charging { return CopyText.tr("This reading says the Mac is unplugged but also charging, so ChargeGarden won't guess the power source.") }
        if !s.externalPower { return CopyText.format("Running on battery. Your {limit} limit applies again when you plug in.", values: ["limit": DisplayFormat.percent(Double(s.limit))]) }
        if s.chargingKnown && s.charging { return s.limit >= 100 ? CopyText.tr("Charging to 100%.") : CopyText.format("Charging to your {limit} limit.", values: ["limit": DisplayFormat.percent(Double(s.limit))]) }
        if s.batteryWatts < -0.1, chargerCapacityExceeded(s) {
            return CopyText.tr("Plugged in, but the charger can't keep up, so the battery is helping power your Mac.")
        }
        if s.batteryWatts < -0.5 {
            return CopyText.tr("Plugged in, and the battery is supplying some of the power right now.")
        }
        guard s.chargingKnown else { return CopyText.format("Plugged in, but this reading didn't report whether the battery is charging. Your {limit} limit is the configured setting.", values: ["limit": DisplayFormat.percent(Double(s.limit))]) }
        if s.percent > s.limit { return CopyText.format("Above your {limit} limit; charging is stopped. Use Discharge to bring it down.", values: ["limit": DisplayFormat.percent(Double(s.limit))]) }
        if s.percent == s.limit { return CopyText.format("At your {limit} limit. Your Mac runs on adapter power and the battery rests.", values: ["limit": DisplayFormat.percent(Double(s.limit))]) }
        return CopyText.format("Plugged in, not charging. Your {limit} limit is the configured setting; this reading doesn't confirm why charging stopped.", values: ["limit": DisplayFormat.percent(Double(s.limit))])
    }

    /// A measured system load above the adapter's own reported rated watts is the only evidence
    /// used for "charger can't keep up". A missing, non-finite or non-positive value is not
    /// evidence, and neither is measured battery drain on its own.
    private static func chargerCapacityExceeded(_ s: Inputs) -> Bool {
        guard let system = s.systemWatts, system.isFinite, system >= 0,
              let capacity = s.adapterCapacityWatts, capacity.isFinite, capacity > 0 else { return false }
        return system > capacity
    }
}

/// "Stop Charging when App Closed" (spec section 20). ChargeGarden's root helper keeps enforcing the
/// charge limit whether or not the app runs, so with the option off the Mac keeps charging to the
/// limit (never to 100 %). With it on, charging stops at the current level when the app quits —
/// even below the limit — and normal charging comes back the next time the app starts.
enum AppClosedPolicy {
    static func shouldPauseOnQuit(enabled: Bool, directControl: Bool, calibrating: Bool, topUp: Bool) -> Bool {
        enabled && directControl && !calibrating && !topUp
    }
    /// On launch, release only a pause that ChargeGarden itself made when it quit.
    static func shouldResumeOnLaunch(pausedForQuit: Bool, helperPaused: Bool) -> Bool { pausedForQuit && helperPaused }
}

/// Fast User Switching (spec section 8): only the user whose session is on screen may change charging.
enum SessionPolicy {
    static func automationsAllowed(sessionActive: Bool) -> Bool { sessionActive }
    /// When a user switches back to their own account, their own limit is re-applied if it differs.
    static func reapplyLimit(enabled: Bool, sessionActive: Bool, calibrating: Bool, ownLimit: Int, helperLimit: Int?, topUp: Bool) -> Bool {
        enabled && sessionActive && !calibrating && !topUp && helperLimit != ownLimit
    }
}

extension ScheduledTask {
    /// First run for a task saved now. A start time already in the past is not "missed": repeating
    /// tasks move to their next occurrence and one-shot tasks run right away.
    func firstRun(now: Date, calendar: Calendar = .current) -> Date {
        if start > now { return start }
        if repeatRule == .once { return now }
        return next(after: now, calendar: calendar) ?? now
    }
}

extension Date {
    /// Parses Go's RFC 3339 JSON times, with or without fractional seconds.
    static func goJSON(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}

/// Settings → MagSafe LED (spec: Control MagSafe LED). The helper stores one mode (System /
/// Indicate Charge Limit / Always Off) plus an Off During Sleep flag; the settings page shows an
/// "Indicate Charge Limit" switch and an LED Setting of Normal / Off During Sleep / Always Off.
enum MagSafeSettings {
    enum LEDSetting: String, CaseIterable { case normal, offDuringSleep, alwaysOff
        var title: String { self == .normal ? CopyText.tr("Normal") : self == .offDuringSleep ? CopyText.tr("Off During Sleep") : CopyText.tr("Always Off") }
    }
    /// The `batt magsafe-led` argument for a combination of the two controls.
    static func helperMode(indicate: Bool, setting: LEDSetting) -> String {
        setting == .alwaysOff ? "always-off" : indicate ? "enable" : "disable"
    }
    static func setting(mode: String, offDuringSleep: Bool) -> LEDSetting {
        mode == "always-off" ? .alwaysOff : offDuringSleep ? .offDuringSleep : .normal
    }
    static func indicate(mode: String, remembered: Bool) -> Bool {
        mode == "enabled" || (mode == "always-off" && remembered)
    }
}

/// Low Power Mode on Macs without High Power Mode (spec: one setting with four choices).
enum LowPowerPolicy: String, CaseIterable {
    case never, always, battery, adapter
    var title: String {
        switch self {
        case .never: return CopyText.tr("Always Off")
        case .always: return CopyText.tr("Always On")
        case .battery: return CopyText.tr("Only on Battery")
        case .adapter: return CopyText.tr("Only on Power Adapter")
        }
    }
    /// Reads the policy back from the per-source modes macOS stores.
    static func from(battery: String?, adapter: String?) -> LowPowerPolicy {
        switch (battery == "low", adapter == "low") {
        case (true, true): return .always
        case (true, false): return .battery
        case (false, true): return .adapter
        default: return .never
        }
    }
}
