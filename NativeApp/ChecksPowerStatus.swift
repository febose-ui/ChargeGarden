#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func powerStatusSurfaceChecks() async throws {
        // Status card and tooltip: observed plugged/not-charging is separate from the configured
        // limit; "at the limit" needs measured level plus known source/charging; explicit helper
        // modes are reported from their own flags; unknown source is never On battery; and the
        // shared readout's transition/failure freshness is prefixed as last known. Every surface
        // is hosted at normal and narrow widths; the tooltip is the real menu-bar tooltip.
        let sourceAC = PowerSourceFixtureSnapshots.ac
        let sourceAboveLimit = PowerSourceFixtureSnapshots.aboveLimit
        let sourceAtLimit = PowerSourceFixtureSnapshots.atLimit
        let sourceBattery = PowerSourceFixtureSnapshots.battery
        let sourceCharging = PowerSourceFixtureSnapshots.charging
        let sourcePartial = PowerSourceFixtureSnapshots.partial
        let sourceSupplement = PowerSourceFixtureSnapshots.supplement
        let sourceWeak = PowerSourceFixtureSnapshots.weakAdapter
        let statusClock = FakeClock(readoutStart)
        let statusReader = FixtureBatteryReader([sourceAC])
        let statusFake = FakeBackend()
        let statusModel = BatteryModel(backend: statusFake, store: StateStore(url: temp.appendingPathComponent("status-readout.json")), startPolling: false, batteryReader: { await statusReader.next() }, now: { statusClock.now }, monotonicNow: { statusClock.now.timeIntervalSinceReferenceDate })
        statusModel.showReadoutForChecks()
        statusModel.ready = true; statusModel.gardenReady = true
        statusModel.state.preferences.target = 80
        statusModel.state.preferences.menuItems = ["percentage"]
        let statusBar = StatusBarController(model: statusModel)
        let statusTelemetryWasDirty = statusModel.telemetry.dirty
        let statusDailyBefore = statusModel.dailyStats.entries
        let statusSchedulesBefore = statusModel.state.schedules
        @MainActor func statusSurfaces(_ label: String) {
            for width in [CGFloat(408), CGFloat(328)] {
                let card = sourceLayout(AnyView(StatusWidget(model: statusModel).frame(width: width)), width: width)
                check(card.image != nil && card.hosted != nil && card.size.width <= width && card.size.height > 0,
                      "The Status card renders at \(Int(width)) pt \(label)")
                print("Status card \(label): \(Int(width))=\(card.size.width)x\(card.size.height)")
            }
        }
        @MainActor func statusTooltip() -> String {
            statusBar.update()
            return statusBar.menuBarToolTip ?? ""
        }
        statusModel.recordBatterySnapshot(sourceAC, at: statusClock.now)
        let belowStatus = statusModel.statusReadout
        check(belowStatus.title == "Holding charge" && belowStatus.isPowerSource && belowStatus.freshness == .current
              && belowStatus.explanation.contains("Plugged in, not charging") && belowStatus.explanation.contains("80%")
              && !belowStatus.explanation.contains("At your 80% limit") && !belowStatus.explanation.contains("Running on battery"),
              "The Status card separates observed plugged/not-charging from the configured 80% limit")
        let belowTooltip = statusTooltip()
        check(belowTooltip.contains("Holding charge") && belowTooltip.contains("Plugged in, not charging") && !belowTooltip.contains("At your 80% limit") && !belowTooltip.contains("Running on battery"),
              "The menu-bar tooltip does not call a 76% holding sample at the 80% limit")
        statusSurfaces("below the limit")
        statusModel.recordBatterySnapshot(sourceAtLimit, at: statusClock.now)
        let atLimitStatus = statusModel.statusReadout
        check(atLimitStatus.title == "Holding charge" && atLimitStatus.explanation.contains("At your 80% limit") && atLimitStatus.explanation.contains("battery rests")
              && !atLimitStatus.explanation.contains("Running on battery"),
              "The Status card says at the limit only for a measured 80% sample")
        let atLimitTooltip = statusTooltip()
        check(atLimitTooltip.contains("At your 80% limit") && !atLimitTooltip.contains("Running on battery"),
              "The menu-bar tooltip says at the limit for the measured 80% sample")
        statusSurfaces("at the limit")
        statusModel.recordBatterySnapshot(sourceAboveLimit, at: statusClock.now)
        let aboveStatus = statusModel.statusReadout
        check(aboveStatus.explanation.contains("Above your 80% limit") && !aboveStatus.explanation.contains("At your 80% limit"),
              "The Status card distinguishes an 81% sample from the 80% limit")
        let aboveTooltip = statusTooltip()
        check(aboveTooltip.contains("Above your 80% limit") && !aboveTooltip.contains("At your 80% limit"),
              "The menu-bar tooltip distinguishes above the limit from at the limit")
        statusSurfaces("above the limit")
        statusModel.recordBatterySnapshot(sourcePartial, at: statusClock.now)
        let unknownStatus = statusModel.statusReadout
        check(unknownStatus.title == "Power source not reported" && unknownStatus.explanation.contains("didn't report whether the charger is connected")
              && !unknownStatus.explanation.contains("Running on battery") && !unknownStatus.explanation.contains("At your 80% limit")
              && statusModel.powerSourceReadout.isNeutral,
              "An unreported source is presented neutrally, never as On battery")
        let unknownTooltip = statusTooltip()
        check(unknownTooltip.contains("Power source not reported") && !unknownTooltip.contains("On battery") && !unknownTooltip.contains("At your 80% limit"),
              "The menu-bar tooltip does not guess an unreported power source")
        statusSurfaces("with an unreported source")
        statusModel.recordBatterySnapshot(sourceCharging, at: statusClock.now)
        let chargingStatus = statusModel.statusReadout
        check(chargingStatus.title == "Charging" && chargingStatus.explanation.contains("Charging to your 80% limit") && !chargingStatus.explanation.contains("At your 80% limit"),
              "A charging sample keeps its charging explanation without a limit claim")
        statusModel.recordBatterySnapshot(sourceBattery, at: statusClock.now)
        let batteryStatus = statusModel.statusReadout
        check(batteryStatus.title == "On battery" && batteryStatus.explanation.contains("Running on battery"),
              "A known unplugged sample still renders as On battery")
        let chargingUnknownSnapshot = BatterySnapshot.parse(["CurrentCapacity": 76, "ExternalConnected": true, "AppleRawExternalConnected": true, "Amperage": 0, "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 8000], "AdapterDetails": ["Watts": 35]])
        statusModel.recordBatterySnapshot(chargingUnknownSnapshot, at: statusClock.now)
        let chargingUnknownStatus = statusModel.statusReadout
        check(chargingUnknownStatus.title == "Plugged in · charging status not reported" && chargingUnknownStatus.explanation.contains("didn't report whether the battery is charging")
              && !chargingUnknownStatus.explanation.contains("At your 80% limit") && statusModel.powerSourceReadout.isNeutral,
              "A plugged sample without IsCharging never confirms the limit")
        statusSurfaces("with an unreported charging status")
        statusModel.recordBatterySnapshot(sourceSupplement, at: statusClock.now)
        let supplementStatus = statusModel.statusReadout
        check(supplementStatus.title == "Plugged in · battery supplying power" && supplementStatus.explanation.contains("supplying some of the power")
              && !supplementStatus.explanation.contains("can't keep up"),
              "Supplemental battery power without capacity evidence stays neutral")
        let supplementTooltip = statusTooltip()
        check(supplementTooltip.contains("supplying some of the power") && !supplementTooltip.contains("can't keep up"),
              "The menu-bar tooltip keeps supplemental drain neutral without capacity evidence")
        statusModel.recordBatterySnapshot(sourceWeak, at: statusClock.now)
        let weakStatus = statusModel.statusReadout
        check(weakStatus.title == "Plugged in · battery supplying power" && weakStatus.explanation.contains("can't keep up")
              && !weakStatus.explanation.contains("supplying some of the power"),
              "A measured load above the adapter's reported capacity supports the weak-charger sentence")
        statusSurfaces("with a weak charger")
        var pausedCare = GardenStatus(); pausedCare.status = "Charging paused"; pausedCare.paused = true
        statusModel.care = pausedCare
        statusModel.recordBatterySnapshot(sourceAC, at: statusClock.now)
        let pausedStatus = statusModel.statusReadout
        check(pausedStatus.title == "Charging paused" && !pausedStatus.isPowerSource && pausedStatus.explanation.contains("Charging is stopped")
              && !pausedStatus.explanation.contains("At your 80% limit"),
              "An explicit helper pause is preserved and not turned into a limit reason")
        let pausedTooltip = statusTooltip()
        check(pausedTooltip.contains("Charging paused") && pausedTooltip.contains("Charging is stopped") && !pausedTooltip.contains("At your 80% limit"),
              "The menu-bar tooltip preserves the explicit helper pause")
        statusSurfaces("with an explicit pause")
        statusModel.care = nil
        statusModel.config["lowerLimitDelta"] = 10
        let sailingSnapshot = BatterySnapshot.parse(["CurrentCapacity": 77, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "Amperage": 0, "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 8000], "AdapterDetails": ["Watts": 35]])
        statusModel.recordBatterySnapshot(sailingSnapshot, at: statusClock.now)
        let sailingStatus = statusModel.statusReadout
        check(sailingStatus.title == "Holding charge" && sailingStatus.explanation.contains("Sailing") && sailingStatus.explanation.contains("70% and 80%")
              && !sailingStatus.explanation.contains("At your 80% limit"),
              "Configured sailing keeps its explicit range and is not called at the limit")
        let sailingTooltip = statusTooltip()
        check(sailingTooltip.contains("Sailing") && sailingTooltip.contains("70% and 80%") && !sailingTooltip.contains("At your 80% limit"),
              "The menu-bar tooltip preserves configured sailing")
        statusSurfaces("while sailing")
        statusModel.config = [:]
        statusModel.recordBatterySnapshot(sourceAC, at: statusClock.now)
        check(statusModel.shortcutState == "Pause" && statusModel.liveState == .holding,
              "The Status presentation leaves the shortcut state and live-state decision unchanged")
        statusModel.ready = false; statusModel.gardenReady = false
        statusModel.recordBatterySnapshot(sourceAtLimit, at: statusClock.now)
        let helperOffStatus = statusModel.statusReadout
        check(helperOffStatus.explanation.contains("helper isn't connected") && !helperOffStatus.explanation.contains("At your 80% limit"),
              "Helper-off never claims the limit")
        let helperOffTooltip = statusTooltip()
        check(helperOffTooltip.contains("helper isn't connected") && !helperOffTooltip.contains("At your 80% limit"),
              "The menu-bar tooltip reports helper-off without a limit claim")
        statusSurfaces("with the helper off")
        statusModel.ready = true; statusModel.gardenReady = true
        statusModel.recordBatterySnapshot(sourceAC, at: statusClock.now)
        statusModel.noteReadoutEvent(.wake, at: statusClock.now)
        statusClock.advance(1)
        let wakeTransitionStatus = statusModel.statusReadout
        let wakeIsWaiting: Bool = {
            if case .lastKnown(let event, let failed) = wakeTransitionStatus.freshness { return event?.kind == .wake && !failed }
            return false
        }()
        check(wakeIsWaiting && wakeTransitionStatus.explanation.hasPrefix("Last known reading. Delayed after wake; waiting for a fresh reading. ")
              && wakeTransitionStatus.explanation.contains("Plugged in, not charging") && !wakeTransitionStatus.explanation.contains("At your 80% limit"),
              "A pending wake transition labels the retained Status sentence as last known and waiting")
        let wakeTooltip = statusTooltip()
        check(wakeTooltip.contains("after wake") && wakeTooltip.contains("waiting for a fresh reading") && !wakeTooltip.contains("At your 80% limit"),
              "The menu-bar tooltip names the pending wake transition")
        statusSurfaces("while waiting after wake")
        statusModel.recordBatterySnapshot(sourceAC, at: statusClock.now)
        let recoveredStatus = statusModel.statusReadout
        check(recoveredStatus.freshness == .current && !recoveredStatus.explanation.contains("Last known reading.") && statusModel.readout.eventAwaitingRefresh == nil,
              "A read begun after wake clears the Status last-known prefix")
        statusModel.noteReadoutEvent(.powerSource, at: statusClock.now)
        statusClock.advance(1)
        let sourceTransitionStatus = statusModel.statusReadout
        let sourceTransitionWaiting: Bool = {
            if case .lastKnown(let event, let failed) = sourceTransitionStatus.freshness { return event?.kind == .powerSource && !failed }
            return false
        }()
        check(sourceTransitionWaiting && sourceTransitionStatus.explanation.hasPrefix("Last known reading. Delayed after a power-source change; waiting for a fresh reading. "),
              "A pending power-source transition labels the retained Status sentence as last known and waiting")
        let sourceTransitionTooltip = statusTooltip()
        check(sourceTransitionTooltip.contains("after a power-source change") && sourceTransitionTooltip.contains("waiting for a fresh reading"),
              "The menu-bar tooltip names the pending power-source transition")
        statusModel.recordBatterySnapshot(sourceAC, at: statusClock.now)
        statusModel.recordBatterySnapshot(BatterySnapshot(), at: statusClock.now)
        let failedStatus = statusModel.statusReadout
        let failedIsLastKnown: Bool = {
            if case .lastKnown(nil, true) = failedStatus.freshness { return true }
            return false
        }()
        check(statusModel.readoutAttemptFailed && failedIsLastKnown && failedStatus.title == "Last known: Holding charge"
              && failedStatus.explanation.hasPrefix("Last known reading. The latest refresh failed. ")
              && failedStatus.explanation.contains("Plugged in, not charging") && !failedStatus.explanation.contains("At your 80% limit"),
              "A failed refresh retains the known Status sentence and labels it last known and failed")
        let failedTooltip = statusTooltip()
        check(failedTooltip.contains("Last known: Holding charge") && failedTooltip.contains("The latest refresh failed") && failedTooltip.contains("latest refresh failed"),
              "The menu-bar tooltip names the failed latest refresh")
        statusSurfaces("after a failed refresh")
        statusModel.recordBatterySnapshot(sourceAtLimit, at: statusClock.now)
        check(statusModel.statusReadout.freshness == .current && statusModel.statusReadout.title == "Holding charge" && !statusModel.readoutAttemptFailed,
              "A successful retry clears the Status last-known and failed wording")
        statusClock.advance(20)
        let agedStatus = statusModel.statusReadout
        check(agedStatus.freshness == .lastKnown(event: nil, attemptFailed: false) && agedStatus.explanation.hasPrefix("Last known reading. ")
              && !agedStatus.explanation.contains("The latest refresh failed"),
              "A merely aged sample is labelled last known without inventing a failure")
        let agedTooltip = statusTooltip()
        check(agedTooltip.contains("Battery reading delayed") && agedTooltip.contains("last successful refresh") && !agedTooltip.contains("latest refresh failed"),
              "The menu-bar tooltip labels an aged sample as delayed")
        statusClock.advance(200)
        let expiredStatus = statusModel.statusReadout
        check(expiredStatus.freshness == .lastKnown(event: nil, attemptFailed: false) && expiredStatus.explanation.hasPrefix("Last known reading. ")
              && expiredStatus.explanation.contains("At your 80% limit"),
              "A known value beyond the unavailable window stays explicitly last known")
        let expiredTooltip = statusTooltip()
        check(expiredTooltip.contains("Battery reading unavailable") && expiredTooltip.contains("Last known reading."),
              "The menu-bar tooltip keeps the known stale value and names the unavailable readout")
        var emptyInputs = ChargePolicy.Inputs(percent: 0, charging: false, physicalAdapter: false, externalPower: false, batteryWatts: 0, limit: 80, sailingDelta: 0)
        emptyInputs.available = false
        let emptyStatus = StatusReadout(inputs: emptyInputs, powerSource: PowerSourceReadout(available: false, charging: false, plugged: false, lastKnown: false),
                                        modeTitle: nil, readout: BatteryReadout(), status: .unavailable)
        check(emptyStatus.freshness == .unavailable && emptyStatus.title == "Power source not yet read"
              && emptyStatus.explanation.contains("has not been read yet") && !emptyStatus.explanation.contains("Running on battery"),
              "No successful sample keeps the Status card unread, not On battery")
        let inconsistentSource = PowerSourceReadout(available: true, sourceKnown: true, charging: true, chargingKnown: true, plugged: false, batteryWatts: 0, lastKnown: false)
        check(inconsistentSource.state == .inconsistent && inconsistentSource.isNeutral && inconsistentSource.title == "Power source and charging readings disagree",
              "Contradictory source and charging readings stay neutral")
        let unknownChargingDrain = PowerSourceReadout(available: true, sourceKnown: true, charging: false, chargingKnown: false, plugged: true, batteryWatts: -5, lastKnown: false)
        check(unknownChargingDrain.state == .supplementing && unknownChargingDrain.title == "Plugged in · battery supplying power",
              "Measured drain with an unreported charging flag stays a supplement, matching the sentence")
        let lastKnownSupplement = PowerSourceReadout(available: true, sourceKnown: true, charging: false, chargingKnown: true, plugged: true, batteryWatts: -5, lastKnown: true)
        check(lastKnownSupplement.state == .supplementing && lastKnownSupplement.statusTitle == "Last known: Plugged in · battery supplying power"
              && lastKnownSupplement.accessibilityTitle == "Last known power source: plugged in, battery supplying power",
              "A retained supplemental reading is labelled last known")
        statusModel.recordBatterySnapshot(sourceAC, at: statusClock.now)
        let statusProviderCalls = await statusReader.callCount()
        check(statusProviderCalls == 0, "The Status presentation checks add no battery-provider reads")
        check(statusFake.calls.isEmpty, "The Status presentation checks perform no helper or CLI calls")
        check(statusModel.telemetry.dirty == statusTelemetryWasDirty, "The Status presentation checks write no telemetry")
        check(statusModel.dailyStats.entries == statusDailyBefore, "The Status presentation checks write no daily history")
        check(statusModel.state.schedules == statusSchedulesBefore && statusModel.state.preferences.target == 80,
              "The Status presentation checks leave schedules and the configured target untouched")
        print("Status card summary: below=[\(belowStatus.explanation)] atLimit=[\(atLimitStatus.explanation)] above=[\(aboveStatus.explanation)] unknown=[\(unknownStatus.explanation)] paused=[\(pausedStatus.explanation)] sailing=[\(sailingStatus.explanation)] helperOff=[\(helperOffStatus.explanation)] wake=[\(wakeTransitionStatus.explanation)] failed=[\(failedStatus.explanation)] aged=[\(agedStatus.explanation)] providerCalls=\(statusProviderCalls) helperCalls=0")
    }
}
#endif
