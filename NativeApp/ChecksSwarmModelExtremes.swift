// Headless battery-extreme regressions: boundary charge levels, tiny adapters, missing power
// data and very old batteries. Pure model derivations only; no hardware or window access.
#if SELF_TEST
import Foundation

@MainActor func swarmModelExtremeChecks() async {
    // 0% is a real level. It cannot produce a positive runtime, but while charging it has
    // enough information for a time-to-limit estimate; rejecting it wholesale loses that.
    do {
        var snapshot = BatterySnapshot()
        snapshot.available = true
        snapshot.percent = 0
        snapshot.capacity = 5_000
        snapshot.voltage = 12
        snapshot.sourceKnown = true
        snapshot.plugged = true
        snapshot.chargingKnown = true
        snapshot.charging = true
        snapshot.currentAmps = 1
        snapshot.watts = 10
        let estimate = BatteryTimeCalculation.estimate(snapshot: snapshot, targetLimit: 80)
        expect(estimate?.kind == .chargingToLimit && estimate != nil && estimate!.minutes > 0,
               "battery extremes: a charging 0% battery still gets a time-to-limit estimate")
    }

    // A 5 W adapter under a 25 W load cannot keep up even when the battery contributes only a
    // fraction of a watt in this sample. The measured capacity mismatch is affirmative evidence;
    // it must not fall through to a neutral “not charging” sentence.
    do {
        var inputs = ChargePolicy.Inputs(percent: 64, charging: false, physicalAdapter: true,
                                         externalPower: true, batteryWatts: -0.2, limit: 80, sailingDelta: 0)
        inputs.systemWatts = 25
        inputs.adapterCapacityWatts = 5
        expect(ChargePolicy.explanation(inputs).contains("can't keep up"),
               "battery extremes: a tiny adapter under heavier measured load is identified")
    }

    // Very old batteries can round to 0% health while still reporting a positive raw maximum.
    // That measured zero is different from missing health operands and must remain visible.
    do {
        var old = BatterySnapshot()
        old.available = true
        old.percent = 42
        old.design = 5_000
        old.rawMaximumCapacity = 20 // 0.4% of design: real, but rounds to 0% health
        old.capacity = 20
        expect(old.maximumHealth == 0 && old.healthAvailable,
               "battery extremes: a positive raw maximum that rounds to 0% health is still measured")
    }

    // Nominal capacity is the preferred smoothed full-charge capacity, but when that key is
    // absent the measured raw maximum is still capacity evidence. Missing one key must not turn
    // an otherwise complete power measurement into “no estimate”.
    do {
        var snapshot = BatterySnapshot()
        snapshot.available = true
        snapshot.percent = 50
        snapshot.capacity = 0
        snapshot.rawMaximumCapacity = 4_500
        snapshot.voltage = 12
        snapshot.sourceKnown = true
        snapshot.plugged = false
        snapshot.chargingKnown = true
        snapshot.charging = false
        snapshot.systemWatts = 9
        let estimate = BatteryTimeCalculation.estimate(snapshot: snapshot, targetLimit: 80)
        expect(estimate?.kind == .runtimeOnBattery && estimate != nil && estimate!.minutes > 0,
               "battery extremes: raw maximum capacity can support an estimate when nominal capacity is absent")
    }

    // Boundary and missing-power matrix: no derivation may be negative, non-finite, or a
    // fabricated precision estimate. Unknown remains nil/unknown rather than zero-looking data.
    do {
        for percent in [0, 100] {
            var snapshot = BatterySnapshot()
            snapshot.available = true
            snapshot.percent = percent
            snapshot.capacity = 5_000
            snapshot.voltage = 12
            snapshot.sourceKnown = true
            snapshot.plugged = true
            snapshot.chargingKnown = true
            snapshot.charging = false
            snapshot.watts = 0
            snapshot.systemWatts = 0
            snapshot.currentAmps = 0
            expect(BatteryTimeCalculation.estimate(snapshot: snapshot, targetLimit: 80) == nil,
                   "battery extremes: zero power at \(percent)% produces no made-up estimate")
        }
    }

    // R4 red evidence: a tiny but real measured consumption rate must not become a precise
    // multi-week runtime. Presentation is capped at one day and says so in full and compact copy.
    do {
        var snapshot = BatterySnapshot()
        snapshot.available = true
        snapshot.percent = 80
        snapshot.capacity = 5_000
        snapshot.voltage = 12
        snapshot.sourceKnown = true
        snapshot.plugged = false
        snapshot.chargingKnown = true
        snapshot.charging = false
        snapshot.systemWatts = 0.101
        let estimate = BatteryTimeCalculation.estimate(snapshot: snapshot, targetLimit: 80)
        expect(estimate != nil && estimate!.minutes <= 1_440,
               "R4 numbers: measured runtime is capped at 24 hours rather than pretending multi-day precision")
        expect(estimate.map { BatteryTimeCalculationCopy.liveText($0, targetLimit: 80).contains("more than 24 hours") } == true,
               "R4 numbers: capped measured runtime says more than 24 hours")
        expect(estimate.map { BatteryTimeCalculationCopy.menuText($0).contains(">24h") } == true,
               "R4 numbers: capped measured runtime compact copy cannot show an absurd exact duration")
    }
}
#endif
