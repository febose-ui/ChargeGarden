#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func powerFlowTransitionChecks() async throws {
        // Power Flow through the shared readout: a partial read never becomes a power source,
        // a wake/source transition labels the retained flow as waiting, and a successful read
        // begun after the event recovers it. The provider is a fixture; the backend is untouched.
        let sourceAC = PowerSourceFixtureSnapshots.ac
        let sourceAboveLimit = PowerSourceFixtureSnapshots.aboveLimit
        let sourceAtLimit = PowerSourceFixtureSnapshots.atLimit
        let sourceBattery = PowerSourceFixtureSnapshots.battery
        let sourceCharging = PowerSourceFixtureSnapshots.charging
        let sourcePartial = PowerSourceFixtureSnapshots.partial
        let sourceSupplement = PowerSourceFixtureSnapshots.supplement
        let sourceWeak = PowerSourceFixtureSnapshots.weakAdapter
        let transitionClock = FakeClock(readoutStart)
        let transitionReader = FixtureBatteryReader([sourceAtLimit, sourceBattery, sourceAtLimit, sourcePartial, sourceCharging, sourceAboveLimit, sourceSupplement, sourceWeak, sourceAC])
        let transitionFake = FakeBackend()
        let transitionModel = BatteryModel(backend: transitionFake, store: StateStore(url: temp.appendingPathComponent("readout-flow-transitions.json")), startPolling: false, batteryReader: { await transitionReader.next() }, now: { transitionClock.now }, monotonicNow: { transitionClock.now.timeIntervalSinceReferenceDate })
        transitionModel.showReadoutForChecks()
        transitionModel.state.preferences.target = 80
        let transitionDaily = transitionModel.dailyStats.entries
        transitionModel.recordBatterySnapshot(sourceAC, at: readoutStart)
        @MainActor func flowSurfaces(_ label: String) {
            for width in [CGFloat(408), CGFloat(328)] {
                let card = sourceLayout(AnyView(PowerFlowView(model: transitionModel, tracksVisibility: false).frame(width: width)), width: width)
                let bar = sourceLayout(AnyView(PowerFlowBar(model: transitionModel, tracksVisibility: false).frame(width: width)), width: width)
                check(card.image != nil && card.hosted != nil && card.size.width <= width && card.size.height > 0, "The Power Flow card renders at \(Int(width)) pt \(label)")
                check(bar.image != nil && bar.hosted != nil && bar.size.width <= width && bar.size.height > 0, "The Power Flow bar renders at \(Int(width)) pt \(label)")
                print("Power Flow \(label): \(Int(width)) card=\(card.size.width)x\(card.size.height) bar=\(bar.size.width)x\(bar.size.height)")
            }
        }
        transitionModel.noteReadoutEvent(.wake, at: readoutStart.addingTimeInterval(1))
        transitionClock.advance(2)
        let wakeFlow = transitionModel.powerFlow
        check(wakeFlow.flowCase == .pluggedIdle && wakeFlow.lastKnown && wakeFlow.displayCaption.contains("after wake") && wakeFlow.displayCaption.contains("waiting for a fresh reading") && wakeFlow.accessibilityCaption.contains("after wake") && !wakeFlow.displayCaption.contains("At your limit"),
              "A pre-wake sample is shown as last known, waiting for a fresh reading, and does not claim the limit")
        let wakeCallsBefore = await transitionReader.callCount()
        flowSurfaces("while waiting after wake")
        let wakeCallsAfter = await transitionReader.callCount()
        check(wakeCallsAfter == wakeCallsBefore, "Rendering the waiting flow surfaces adds no provider reads")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout(allowReuse: false)
        let wakeRecovered = transitionModel.powerFlow
        check(wakeRecovered.flowCase == .atLimit && wakeRecovered.freshness == .current && !wakeRecovered.lastKnown && wakeRecovered.displayCaption.contains("At your limit") && !wakeRecovered.displayCaption.contains("waiting") && transitionModel.readout.eventAwaitingRefresh == nil,
              "A read begun after wake recovers the flow and applies the explicit limit evidence")
        flowSurfaces("at the limit")
        transitionModel.noteReadoutEvent(.powerSource, at: transitionClock.now)
        transitionClock.advance(1)
        let sourceWaiting = transitionModel.powerFlow
        check(sourceWaiting.flowCase == .atLimit && sourceWaiting.lastKnown && sourceWaiting.displayCaption.contains("after a power-source change") && sourceWaiting.displayCaption.contains("waiting for a fresh reading"),
              "A source transition labels the retained flow as last known until a post-event read lands")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout(allowReuse: false)
        let sourceRecovered = transitionModel.powerFlow
        check(sourceRecovered.flowCase == .onBattery && sourceRecovered.freshness == .current && !sourceRecovered.lastKnown && sourceRecovered.displayCaption == "On battery: the battery is the only source." && transitionModel.readout.eventAwaitingRefresh == nil,
              "A read begun after the source transition recovers the unplugged flow")
        transitionModel.recordBatterySnapshot(BatterySnapshot(), at: transitionClock.now)
        let transitionFailedFlow = transitionModel.powerFlow
        check(transitionFailedFlow.flowCase == .onBattery && transitionFailedFlow.freshness == .lastKnown(attemptFailed: true) && transitionFailedFlow.lastKnown && transitionFailedFlow.displayCaption.contains("latest refresh failed") && transitionFailedFlow.accessibilityCaption.contains("latest refresh failed"),
              "A failed refresh keeps the retained unplugged flow and names the failure on both captions")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout(allowReuse: false)
        let failureRecovered = transitionModel.powerFlow
        check(failureRecovered.flowCase == .atLimit && failureRecovered.freshness == .current && !failureRecovered.lastKnown && !failureRecovered.displayCaption.contains("latest refresh failed"),
              "A successful retry clears the failed-flow wording")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout(allowReuse: false)
        let partialFlow = transitionModel.powerFlow
        check(partialFlow.flowCase == .sourceUnknown && partialFlow.isNeutral && !partialFlow.lastKnown && partialFlow.adapterToMac == 0 && partialFlow.adapterToBattery == 0 && partialFlow.batteryToMac == 0 && partialFlow.displayCaption.contains("Power source not reported") && partialFlow.accessibilityCaption.contains("Power source not reported") && !partialFlow.displayCaption.contains("On battery"),
              "A fresh partial read without ExternalConnected is neutral and never becomes On battery")
        let partialCallsBefore = await transitionReader.callCount()
        flowSurfaces("while the source is unreported")
        let partialCallsAfter = await transitionReader.callCount()
        check(partialCallsAfter == partialCallsBefore, "Rendering the source-unknown flow surfaces adds no provider reads")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout(allowReuse: false)
        let chargingFlow = transitionModel.powerFlow
        check(chargingFlow.flowCase == .charging && chargingFlow.freshness == .current && chargingFlow.batteryWatts == 18 && chargingFlow.displayCaption.contains("Charging") && !chargingFlow.displayCaption.contains("Power source not reported"),
              "A complete charging read recovers the flow after the partial read")
        flowSurfaces("while charging")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout(allowReuse: false)
        let aboveFlow = transitionModel.powerFlow
        check(aboveFlow.flowCase == .pluggedIdle && !aboveFlow.displayCaption.contains("At your limit") && aboveFlow.displayCaption.contains("battery is idle"),
              "A level above the configured limit is not called at the limit")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout(allowReuse: false)
        let supplementFlow = transitionModel.powerFlow
        check(supplementFlow.flowCase == .batterySupplement && supplementFlow.batteryToMac == 5.004 && supplementFlow.displayCaption.contains("supplying some of the power") && !supplementFlow.displayCaption.contains("Charger too weak"),
              "Supplemental battery power without capacity evidence is neutral")
        flowSurfaces("with supplemental battery power")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout(allowReuse: false)
        let weakFlow = transitionModel.powerFlow
        check(weakFlow.flowCase == .chargerTooWeak && weakFlow.displayCaption.contains("Charger too weak") && weakFlow.adapterToMac == 30 && weakFlow.batteryToMac == 5.004,
              "A measured load above the adapter's reported capacity is called a weak charger")
        flowSurfaces("with a weak charger")
        var invalidReading = sourceAC
        invalidReading.adapterWatts = .nan
        invalidReading.systemWatts = .infinity
        invalidReading.watts = .nan
        transitionModel.recordBatterySnapshot(invalidReading, at: transitionClock.now)
        let invalidFlow = transitionModel.powerFlow
        check(invalidFlow.flowCase == .adapterUnmeasured && invalidFlow.isNeutral && invalidFlow.batteryWatts == nil && invalidFlow.macWatts.isFinite && invalidFlow.adapterToMac.isFinite && invalidFlow.adapterToBattery.isFinite && invalidFlow.batteryToMac.isFinite && invalidFlow.batteryWattsText == "—" && invalidFlow.macWattsText == "—",
              "Invalid readings stay unmeasured and render no non-finite wattage")
        flowSurfaces("with invalid readings")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout(allowReuse: false)
        let invalidRecovered = transitionModel.powerFlow
        check(invalidRecovered.flowCase == .pluggedIdle && invalidRecovered.batteryWatts == 0 && invalidRecovered.displayCaption.contains("battery is idle"),
              "A valid read after invalid values recovers the flow")
        check(invalidRecovered.accessibilityCaption == "Power flow. " + invalidRecovered.displayCaption
              && wakeRecovered.accessibilityCaption == "Power flow. " + wakeRecovered.displayCaption
              && supplementFlow.accessibilityCaption == "Power flow. " + supplementFlow.displayCaption
              && weakFlow.accessibilityCaption == "Power flow. " + weakFlow.displayCaption
              && partialFlow.accessibilityCaption == "Power flow. " + partialFlow.displayCaption
              && wakeFlow.accessibilityCaption == wakeFlow.displayCaption
              && transitionFailedFlow.accessibilityCaption == transitionFailedFlow.displayCaption,
              "The card and accessibility captions agree for current, source-unknown, waiting and failed flows")
        check(transitionFake.calls.isEmpty, "The Power Flow transition checks perform no helper or CLI calls")
        check(!transitionModel.telemetry.dirty, "The Power Flow transition checks write no telemetry")
        check(transitionModel.dailyStats.entries == transitionDaily, "The Power Flow transition checks write no daily history")
        let transitionCalls = await transitionReader.callCount()
        check(transitionCalls == 9, "Power Flow transitions used exactly one provider read per refresh and renders added none")
        print("Power Flow transition provider calls: \(transitionCalls)")
        print("Power Flow captions: idle=[\(invalidRecovered.displayCaption)] atLimit=[\(wakeRecovered.displayCaption)] charging=[\(chargingFlow.displayCaption)] supplement=[\(supplementFlow.displayCaption)] weak=[\(weakFlow.displayCaption)] partial=[\(partialFlow.displayCaption)] failed=[\(transitionFailedFlow.displayCaption)] invalid=[\(invalidFlow.displayCaption)]")
    }
}
#endif
