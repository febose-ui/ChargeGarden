#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

/// Parsed power-source fixture snapshots shared by the power-source, power-flow and status
/// surface checks. BatterySnapshot.parse is deterministic, so hoisting them changes nothing.
enum PowerSourceFixtureSnapshots {
    static let battery = BatterySnapshot.parse(["CurrentCapacity": 64, "ExternalConnected": false, "AppleRawExternalConnected": false, "IsCharging": false, "Amperage": NSNumber(value: Int64(-1000)), "Voltage": 12000])
    static let ac = BatterySnapshot.parse(["CurrentCapacity": 76, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "Amperage": 0, "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 8000], "AdapterDetails": ["Watts": 35]])
    static let atLimit = BatterySnapshot.parse(["CurrentCapacity": 80, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "Amperage": 0, "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 8000], "AdapterDetails": ["Watts": 35]])
    static let aboveLimit = BatterySnapshot.parse(["CurrentCapacity": 81, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "Amperage": 0, "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 8000], "AdapterDetails": ["Watts": 35]])
    static let partial = BatterySnapshot.parse(["CurrentCapacity": 70, "AppleRawExternalConnected": true, "IsCharging": true, "Amperage": NSNumber(value: Int64(1000)), "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 8000], "AdapterDetails": ["Watts": 35]])
    static let charging = BatterySnapshot.parse(["CurrentCapacity": 70, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": true, "Amperage": NSNumber(value: Int64(1500)), "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 12000], "AdapterDetails": ["Watts": 35]])
    static let supplement = BatterySnapshot.parse(["CurrentCapacity": 70, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "Amperage": NSNumber(value: Int64(-417)), "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 35000], "AdapterDetails": ["Watts": 96]])
    static let weakAdapter = BatterySnapshot.parse(["CurrentCapacity": 70, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "Amperage": NSNumber(value: Int64(-417)), "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 35000], "AdapterDetails": ["Watts": 30]])
}

extension NativeCheckContext {
    func runPowerSourceChecks() async throws {
        try await powerSourcePresentationChecks()
        try await powerFlowTransitionChecks()
        try await powerStatusSurfaceChecks()
    }

        @MainActor func sourceLayout(_ view: AnyView, width: CGFloat, height: CGFloat = 900) -> (size: NSSize, image: NSImage?, hosted: NSImage?) {
            let (window, hosting) = hostedWindow(view, size: NSSize(width: width, height: height))
            hosting.layoutSubtreeIfNeeded()
            let size = hosting.fittingSize
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let image = renderer.nsImage
            let hosted = hostedImage(hosting)
            window.orderOut(nil)
            return (size, image, hosted)
        }

    func powerSourcePresentationChecks() async throws {
        // Power-source presentation: availability, not the zeroed snapshot, decides whether the
        // power source is known; real unplugged and plugged-not-charging samples stay distinct,
        // and a failed refresh labels the retained sample as last known.
        let sourceAC = PowerSourceFixtureSnapshots.ac
        let sourceBattery = PowerSourceFixtureSnapshots.battery
        let sourceClock = FakeClock(readoutStart)
        let sourceReader = FixtureBatteryReader([BatterySnapshot(), sourceBattery, sourceAC, BatterySnapshot()])
        let sourceFake = FakeBackend()
        let sourceModel = BatteryModel(backend: sourceFake, store: StateStore(url: temp.appendingPathComponent("readout-power-source.json")), startPolling: false, batteryReader: { await sourceReader.next() }, now: { sourceClock.now }, monotonicNow: { sourceClock.now.timeIntervalSinceReferenceDate })
        sourceModel.showReadoutForChecks()
        sourceModel.ready = true; sourceModel.gardenReady = true
        sourceModel.state.preferences.menuItems = ["percentage"]
        sourceModel.state.preferences.popoverWidgets = ["status"]
        let sourceBar = StatusBarController(model: sourceModel)
        sourceBar.update()
        @MainActor func sourceSurfaces(_ label: String) {
            let chargeNormal = sourceLayout(AnyView(ChargeWidget(model: sourceModel).frame(width: 408)), width: 408)
            let chargeNarrow = sourceLayout(AnyView(ChargeWidget(model: sourceModel).frame(width: 328)), width: 328)
            let statusNormal = sourceLayout(AnyView(StatusWidget(model: sourceModel).frame(width: 408)), width: 408)
            let statusNarrow = sourceLayout(AnyView(StatusWidget(model: sourceModel).frame(width: 328)), width: 328)
            let flowNormal = sourceLayout(AnyView(PowerFlowView(model: sourceModel, tracksVisibility: false).frame(width: 408)), width: 408)
            let flowNarrow = sourceLayout(AnyView(PowerFlowView(model: sourceModel, tracksVisibility: false).frame(width: 328)), width: 328)
            let barNormal = sourceLayout(AnyView(PowerFlowBar(model: sourceModel, tracksVisibility: false).frame(width: 408)), width: 408)
            let barNarrow = sourceLayout(AnyView(PowerFlowBar(model: sourceModel, tracksVisibility: false).frame(width: 328)), width: 328)
            let popoverNormal = sourceLayout(AnyView(PopoverRoot(model: sourceModel)), width: standardPopoverSize.width, height: standardPopoverSize.height)
            let popoverNarrow = sourceLayout(AnyView(PopoverRoot(model: sourceModel, size: narrowPopoverSize)), width: narrowPopoverSize.width, height: narrowPopoverSize.height)
            check(chargeNormal.image != nil && chargeNormal.hosted != nil && chargeNormal.size.width <= 408 && chargeNormal.size.height > 0, "The Charge Limit card renders at normal width while \(label)")
            check(chargeNarrow.image != nil && chargeNarrow.hosted != nil && chargeNarrow.size.width <= 328 && chargeNarrow.size.height > 0, "The Charge Limit card renders at narrow width while \(label)")
            check(statusNormal.image != nil && statusNormal.hosted != nil && statusNormal.size.width <= 408 && statusNormal.size.height > 0, "The Status card renders at normal width while \(label)")
            check(statusNarrow.image != nil && statusNarrow.hosted != nil && statusNarrow.size.width <= 328 && statusNarrow.size.height > 0, "The Status card renders at narrow width while \(label)")
            check(flowNormal.image != nil && flowNormal.hosted != nil && flowNormal.size.width <= 408 && flowNormal.size.height > 0, "Power Flow renders at normal width while \(label)")
            check(flowNarrow.image != nil && flowNarrow.hosted != nil && flowNarrow.size.width <= 328 && flowNarrow.size.height > 0, "Power Flow renders at narrow width while \(label)")
            check(barNormal.image != nil && barNormal.hosted != nil && barNormal.size.width <= 408 && barNormal.size.height > 0, "The Power Flow bar renders at normal width while \(label)")
            check(barNarrow.image != nil && barNarrow.hosted != nil && barNarrow.size.width <= 328 && barNarrow.size.height > 0, "The Power Flow bar renders at narrow width while \(label)")
            check(popoverNormal.image?.size == standardPopoverSize && popoverNarrow.image?.size == narrowPopoverSize, "The full popover renders at normal and narrow sizes while \(label)")
        }
        let chargingSource = PowerSourceReadout(available: true, charging: true, plugged: true, lastKnown: false)
        check(chargingSource.state == .charging && chargingSource.statusTitle == "Charging" && chargingSource.accessibilityTitle == "Plugged in · charging",
              "A charging sample keeps its existing status title and accessible description")
        let lastKnownBattery = PowerSourceReadout(available: true, charging: false, plugged: false, lastKnown: true)
        check(lastKnownBattery.state == .onBattery && lastKnownBattery.statusTitle == "Last known: On battery" && lastKnownBattery.accessibilityTitle == "Last known power source: on battery",
              "A retained unplugged sample is labelled last known")
        let absentSource = PowerSourceReadout(available: false, charging: true, plugged: true, lastKnown: true)
        check(absentSource.state == .notRead && !absentSource.lastKnown && absentSource.statusTitle == "Power source not yet read",
              "Availability wins over leftover charging flags and never becomes a power state")
        let unmeasuredFlow = PowerFlowModel.make(adapter: nil, battery: 0, system: 8, externalPower: true, sourceKnown: true, soc: nil)
        check(unmeasuredFlow.flowCase == .adapterUnmeasured && unmeasuredFlow.visibleBreakdown.isEmpty && unmeasuredFlow.displayCaption.contains("adapter power isn't reported") && !unmeasuredFlow.displayCaption.contains("On battery"),
              "A plugged sample without an adapter reading is distinct from On battery")
        let unknownSourceFlow = PowerFlowModel.make(adapter: 30, battery: 12, system: 8, externalPower: true, sourceKnown: false, soc: 2)
        check(unknownSourceFlow.flowCase == .sourceUnknown && unknownSourceFlow.isNeutral && unknownSourceFlow.adapterToMac == 0 && unknownSourceFlow.adapterToBattery == 0 && unknownSourceFlow.batteryToMac == 0 && unknownSourceFlow.batteryWatts == nil && !unknownSourceFlow.displayCaption.contains("On battery") && !unknownSourceFlow.displayCaption.contains("Charging") && unknownSourceFlow.displayCaption.contains("Power source not reported") && unknownSourceFlow.accessibilityCaption.contains("Power source not reported"),
              "A reading that did not report ExternalConnected stays source-unknown instead of becoming On battery")
        let unknownSourceUnplugged = PowerFlowModel.make(adapter: nil, battery: -7, system: 7, externalPower: false, sourceKnown: false, soc: 2)
        check(unknownSourceUnplugged.flowCase == .sourceUnknown && unknownSourceUnplugged.isNeutral && !unknownSourceUnplugged.displayCaption.contains("On battery"),
              "An unreported source is never inferred as unplugged")
        let waitingFlow = PowerFlowModel.make(adapter: 30, battery: 0, system: 8, externalPower: true, sourceKnown: true, soc: 2, freshness: .waiting(.wake, attemptFailed: false))
        check(waitingFlow.lastKnown && waitingFlow.displayCaption.contains("after wake") && waitingFlow.displayCaption.contains("waiting for a fresh reading") && waitingFlow.accessibilityCaption == waitingFlow.displayCaption && !waitingFlow.displayCaption.contains("At your limit"),
              "A pre-wake sample is labelled last known and waiting, with the same card and accessibility sentence")
        let failedWaitingFlow = PowerFlowModel.make(adapter: 30, battery: 0, system: 8, externalPower: true, sourceKnown: true, soc: 2, freshness: .waiting(.powerSource, attemptFailed: true))
        check(failedWaitingFlow.displayCaption.contains("after a power-source change") && failedWaitingFlow.displayCaption.contains("latest refresh failed") && failedWaitingFlow.accessibilityCaption.contains("latest refresh failed"),
              "A failed post-event read names both the transition and the failure")
        let failedFlowCopy = PowerFlowModel.make(adapter: 30, battery: 0, system: 8, externalPower: true, sourceKnown: true, soc: 2, freshness: .lastKnown(attemptFailed: true))
        check(failedFlowCopy.displayCaption.hasPrefix("Last known power flow") && failedFlowCopy.displayCaption.contains("latest refresh failed") && failedFlowCopy.accessibilityCaption.contains("latest refresh failed"),
              "A retained flow names the failed latest refresh on both captions")
        let unavailableFlow = PowerFlowModel.make(adapter: 30, battery: 0, system: 8, externalPower: true, sourceKnown: true, soc: 2, available: false, freshness: .lastKnown(attemptFailed: true))
        check(unavailableFlow.flowCase == .notRead && !unavailableFlow.lastKnown && unavailableFlow.displayCaption == "Power source not yet read." && unavailableFlow.accessibilityCaption == "Power flow. Power source not yet read.",
              "An unavailable sample is not labelled last known")
        let waitingUnknown = PowerFlowModel.make(adapter: 30, battery: 12, system: 8, externalPower: true, sourceKnown: false, soc: 2, freshness: .waiting(.powerSource, attemptFailed: false))
        check(waitingUnknown.flowCase == .sourceUnknown && waitingUnknown.isNeutral && waitingUnknown.lastKnown && waitingUnknown.displayCaption.contains("after a power-source change") && waitingUnknown.displayCaption.contains("Power source not reported"),
              "A pending source transition over an unreported source stays neutral and clearly waiting")
        let signedCharge = PowerFlowModel.make(adapter: 30, battery: 18, system: 12, externalPower: true, sourceKnown: true, soc: 3)
        let signedDrain = PowerFlowModel.make(adapter: 30, battery: -18, system: 48, externalPower: true, sourceKnown: true, soc: 3, adapterCapacity: 30)
        check(signedCharge.batteryWatts == 18 && signedCharge.batteryWattsText == "+18.0\u{00A0}W" && signedDrain.batteryWatts == -18 && signedDrain.batteryWattsText == "-18.0\u{00A0}W" && signedDrain.flowCase == .chargerTooWeak,
              "Signed battery power stays signed and only the explicit-capacity case is called weak")
        let invalidAdapter = PowerFlowModel.make(adapter: .nan, battery: 0, system: 8, externalPower: true, sourceKnown: true, soc: 2)
        check(invalidAdapter.flowCase == .adapterUnmeasured && invalidAdapter.macWatts.isFinite && invalidAdapter.adapterToMac.isFinite && invalidAdapter.adapterToBattery.isFinite && invalidAdapter.batteryToMac.isFinite,
              "A non-finite adapter reading is unmeasured, not an invented wattage")
        let invalidBattery = PowerFlowModel.make(adapter: 30, battery: .nan, system: 8, externalPower: true, sourceKnown: true, soc: 2)
        check(invalidBattery.flowCase == .pluggedIdle && invalidBattery.batteryWatts == nil && invalidBattery.batteryWattsText == "—" && invalidBattery.macWatts == 8 && !invalidBattery.displayCaption.contains("Charger too weak"),
              "A non-finite battery reading is unmeasured and cannot become a weak-charger claim")
        let negativeAdapter = PowerFlowModel.make(adapter: -10, battery: 0, system: 8, externalPower: true, sourceKnown: true, soc: 2)
        check(negativeAdapter.flowCase == .adapterUnmeasured && negativeAdapter.adapterToMac == 0 && negativeAdapter.adapterToBattery == 0,
              "A negative adapter reading is not a measured input")
        let invalidCapacity = PowerFlowModel.make(adapter: 20, battery: -10, system: 30, externalPower: true, sourceKnown: true, soc: 25, adapterCapacity: .infinity)
        check(invalidCapacity.flowCase == .batterySupplement && !invalidCapacity.displayCaption.contains("Charger too weak"),
              "A non-finite adapter capacity is not evidence of a weak charger")
        let noSystem = PowerFlowModel.make(adapter: 20, battery: -10, system: nil, externalPower: true, sourceKnown: true, soc: 2, adapterCapacity: 10)
        check(noSystem.flowCase == .batterySupplement && !noSystem.displayCaption.contains("Charger too weak") && noSystem.macWatts == 30,
              "Without a measured system load, measured flow alone is not weak-charger evidence")
        let missingBattery = PowerFlowModel.make(adapter: 20, battery: nil, system: nil, externalPower: true, sourceKnown: true, soc: 2)
        check(missingBattery.batteryWatts == nil && !missingBattery.macWattsAvailable,
              "Power flow: absent Amperage/Voltage is unmeasured, not a real idle zero or inferred Mac load")
        let missingBatteryPluggedCopy = PowerFlowModel.make(adapter: 20, battery: nil, system: 8, externalPower: true, sourceKnown: true, soc: 2)
        check(missingBatteryPluggedCopy.caption == AppText.PowerFlow.pluggedInBatteryPowerIsnTReported,
              "Power flow: plugged-in copy says battery power was not reported when operands are absent")
        check(PowerFlowCopy.expandLabel(expanded: false) == "Show Power Flow" && PowerFlowCopy.expandLabel(expanded: true) == "Hide Power Flow" && PowerFlowCopy.breakdownLabel(details: false) == "Show what is using the power" && PowerFlowCopy.breakdownLabel(details: true) == "Hide what is using the power",
              "Power Flow keyboard and accessibility labels stay explicit")
        sourceClock.advance(1)
        _ = await sourceModel.refreshBatteryReadout(allowReuse: false)
        let sourceColdCalls = await sourceReader.callCount()
        sourceBar.update()
        check(sourceColdCalls == 1 && sourceModel.readoutAttemptFailed && !sourceModel.battery.available && sourceModel.readoutAttempt == .failed,
              "The cold fixture fails its first read without inventing a sample")
        let coldSource = sourceModel.powerSourceReadout
        check(coldSource.state == .notRead && !coldSource.lastKnown && sourceModel.statusTitle == "Power source not yet read" && sourceModel.statusAccessibilityTitle == "Power source not yet read",
              "The cold snapshot presents the power source as not yet read")
        check(sourceModel.statusExplanation.contains("not been read yet") && !sourceModel.statusExplanation.contains("Running on battery"),
              "The Status card does not describe the cold snapshot as running on battery")
        let coldFlow = sourceModel.powerFlow
        check(coldFlow.flowCase == .notRead && coldFlow.adapterToMac == 0 && coldFlow.adapterToBattery == 0 && coldFlow.batteryToMac == 0 && coldFlow.macWatts == 0 && coldFlow.visibleBreakdown.isEmpty && coldFlow.mainStreams.isEmpty,
              "Power Flow invents no paths or watts for the cold snapshot")
        check(coldFlow.displayCaption.contains("Power source not yet read") && !coldFlow.displayCaption.contains("On battery") && !coldFlow.displayCaption.contains("W"),
              "The Power Flow caption says the power source has not been read")
        check((sourceBar.menuBarToolTip ?? "").contains("Power source not yet read") && !(sourceBar.menuBarToolTip ?? "").contains("On battery") && (sourceBar.menuBarDescription ?? "").contains("Power source not yet read") && !(sourceBar.menuBarDescription ?? "").contains("On battery"),
              "The menu tooltip and accessibility description do not claim On battery")
        check(sourceBar.menuBarTitle.contains(BatteryReadoutCopy.noReadingPercentage) && !sourceBar.menuBarTitle.contains("0%"),
              "The menu bar keeps the no-reading percentage placeholder")
        check(sourceModel.metric("power") == "—" && sourceModel.metric("voltage") == "—" && sourceModel.metric("current") == "—" && sourceModel.metric("cycles") == "—" && sourceModel.metric("health") == "—" && sourceModel.metric("capacity") == "—" && sourceModel.metric("condition") == "—",
              "Battery-derived menu values stay unknown before the first sample")
        let coldAdapter = SpecificationsWidget(model: sourceModel, type: "adapter")
        check(coldAdapter.note?.contains("Power source not yet read") == true && !(coldAdapter.note ?? "").contains("Unplugged"),
              "The adapter specifications do not claim Unplugged before the first sample")
        let neutralSymbols = StatusIcon.symbol(for: sourceModel.liveState, powerSource: coldSource)
        let neutralImage = StatusIcon.image(base: neutralSymbols.base, badge: neutralSymbols.badge, description: "Power source not yet read")
        let onBatteryImage = StatusIcon.image(base: "leaf", badge: nil, description: "On battery")
        check(neutralSymbols.base == "leaf" && neutralSymbols.badge == "questionmark" && neutralImage != nil && onBatteryImage != nil && neutralImage?.size != onBatteryImage?.size && StatusIcon.badge(heat: true, topUp: true, calibrating: true, freshness: .unavailable, attemptFailed: true, hasSample: false) == "questionmark",
              "The menu bar uses a neutral question-mark badge instead of a power-state glyph")
        sourceModel.state.preferences.iconStyle = "leaf"
        sourceBar.update()
        check((sourceBar.menuBarDescription ?? "").contains("Power source not yet read"), "The leaf menu style keeps the neutral unread description")
        sourceModel.state.preferences.iconStyle = "battery"
        sourceBar.update()
        check((sourceBar.menuBarDescription ?? "").contains("Power source not yet read") && sourceBar.menuBarTitle.contains(BatteryReadoutCopy.noReadingPercentage), "The battery menu style keeps the slashed placeholder and unread description")
        sourceModel.state.preferences.iconStyle = "status"
        sourceBar.update()
        let coldCallsBeforeRender = await sourceReader.callCount()
        sourceSurfaces("the power source has not been read")
        let coldCallsAfterRender = await sourceReader.callCount()
        check(coldCallsAfterRender == coldCallsBeforeRender, "Rendering the cold power-source surfaces adds no provider reads")
        sourceClock.advance(1)
        _ = await sourceModel.refreshBatteryReadout(allowReuse: false)
        let sourceBatteryCalls = await sourceReader.callCount()
        sourceBar.update()
        check(sourceBatteryCalls == 2 && sourceModel.battery == sourceBattery && sourceModel.battery.available && sourceModel.readoutAttempt == .succeeded,
              "The observed unplugged fixture becomes the successful sample")
        let batterySource = sourceModel.powerSourceReadout
        let batteryStatusTitle = sourceModel.statusTitle
        check(batterySource.state == .onBattery && !batterySource.lastKnown && batteryStatusTitle == "On battery" && sourceModel.statusAccessibilityTitle == "On battery",
              "An observed unplugged sample renders as On battery")
        check(sourceModel.statusExplanation.contains("Running on battery") && !sourceModel.statusExplanation.contains("Last known"),
              "The Status card explains the observed unplugged sample")
        let batteryFlow = sourceModel.powerFlow
        check(batteryFlow.flowCase == .onBattery && batteryFlow.batteryToMac == 12 && batteryFlow.adapterToMac == 0 && batteryFlow.visibleBreakdown.isEmpty,
              "Power Flow renders the observed unplugged sample as battery-only")
        check(batteryFlow.displayCaption.contains("On battery") && !batteryFlow.displayCaption.contains("Last known"),
              "The observed unplugged flow caption is live, not last known")
        check((sourceBar.menuBarToolTip ?? "").contains("On battery") && !(sourceBar.menuBarToolTip ?? "").contains("Power source not yet read") && (sourceBar.menuBarDescription ?? "").contains("On battery"),
              "The menu bar reports the observed unplugged power source")
        check(sourceBar.menuBarTitle.contains("64%") && sourceModel.metric("power") == "-12.0\u{00A0}W",
              "The menu bar shows the observed percentage and signed battery power")
        let batteryAdapter = SpecificationsWidget(model: sourceModel, type: "adapter")
        check(batteryAdapter.note?.contains("Unplugged") == true,
              "The adapter specifications report the observed unplugged sample")
        let batteryCallsBeforeRender = await sourceReader.callCount()
        sourceSurfaces("the Mac is observed on battery")
        let batteryCallsAfterRender = await sourceReader.callCount()
        check(batteryCallsAfterRender == batteryCallsBeforeRender, "Rendering the observed on-battery surfaces adds no provider reads")
        sourceClock.advance(1)
        _ = await sourceModel.refreshBatteryReadout(allowReuse: false)
        let sourceACCalls = await sourceReader.callCount()
        sourceBar.update()
        check(sourceACCalls == 3 && sourceModel.battery == sourceAC && sourceModel.battery.available && sourceModel.battery.plugged && !sourceModel.battery.charging && sourceModel.readoutAttempt == .succeeded,
              "The plugged-not-charging fixture becomes the successful sample")
        let acSource = sourceModel.powerSourceReadout
        let acStatusTitle = sourceModel.statusTitle
        check(acSource.state == .holding && !acSource.lastKnown && acStatusTitle == "Holding charge" && sourceModel.statusAccessibilityTitle == "Plugged in · holding charge",
              "A plugged-not-charging sample renders as Holding charge")
        check(acStatusTitle != batteryStatusTitle && batteryStatusTitle == "On battery",
              "Real unplugged and plugged-not-charging samples render distinctly")
        check(sourceModel.statusExplanation.contains("Plugged in, not charging") && sourceModel.statusExplanation.contains("80%") && !sourceModel.statusExplanation.contains("At your 80% limit") && !sourceModel.statusExplanation.contains("Running on battery"),
              "The Status card separates observed plugged/not charging from the configured 80% limit")
        let acFlow = sourceModel.powerFlow
        check(acFlow.flowCase == .pluggedIdle && acFlow.adapterToMac == 30 && acFlow.adapterToBattery == 0 && acFlow.batteryToMac == 0 && acFlow.macWatts == 8 && !sourceModel.powerFlowAtLimit && sourceModel.powerFlowAdapterCapacity == 35,
              "Power Flow renders the plugged-not-charging sample as adapter power, not On battery, without asserting the limit")
        check(acFlow.displayCaption.contains("battery is idle") && !acFlow.displayCaption.contains("At your limit") && !acFlow.displayCaption.contains("On battery") && !acFlow.displayCaption.contains("Last known"),
              "A plugged, resting battery below the limit gets the neutral idle caption")
        check((sourceBar.menuBarToolTip ?? "").contains("Holding charge") && !(sourceBar.menuBarToolTip ?? "").contains("On battery") && (sourceBar.menuBarDescription ?? "").contains("Plugged in · holding charge"),
              "The menu bar reports the plugged-not-charging power source distinctly")
        check(sourceBar.menuBarTitle.contains("76%") && sourceModel.metric("power") == "+0.0\u{00A0}W",
              "The menu bar shows the plugged-not-charging percentage and a real zero battery flow")
        let acAdapter = SpecificationsWidget(model: sourceModel, type: "adapter")
        check(acAdapter.note == nil,
              "The adapter specifications do not show an unplugged note while the charger is connected")
        let acCallsBeforeRender = await sourceReader.callCount()
        sourceSurfaces("the charger is connected and the battery is not charging")
        let acCallsAfterRender = await sourceReader.callCount()
        check(acCallsAfterRender == acCallsBeforeRender, "Rendering the plugged-not-charging surfaces adds no provider reads")
        sourceClock.advance(1)
        _ = await sourceModel.refreshBatteryReadout(allowReuse: false)
        let sourceFailedCalls = await sourceReader.callCount()
        sourceBar.update()
        check(sourceFailedCalls == 4 && sourceModel.readoutAttemptFailed && sourceModel.battery == sourceAC && sourceModel.battery.available && sourceModel.readout.snapshot == sourceAC,
              "The later unavailable read retains the last successful sample")
        let failedSource = sourceModel.powerSourceReadout
        check(failedSource.state == .holding && failedSource.lastKnown && sourceModel.statusTitle == "Last known: Holding charge" && sourceModel.statusAccessibilityTitle == "Last known power source: plugged in, holding charge",
              "The retained plugged sample is presented as last known, not live")
        check(sourceModel.statusExplanation.hasPrefix("Last known reading. ") && sourceModel.statusExplanation.contains("latest refresh failed") && sourceModel.statusExplanation.contains("Plugged in, not charging") && !sourceModel.statusExplanation.contains("At your 80% limit"),
              "The Status card labels the retained below-limit explanation as last known and failed")
        let failedFlow = sourceModel.powerFlow
        check(failedFlow.flowCase == .pluggedIdle && failedFlow.lastKnown && failedFlow.displayCaption.hasPrefix("Last known power flow") && failedFlow.displayCaption.contains("latest refresh failed") && failedFlow.displayCaption.contains("battery is idle") && !failedFlow.displayCaption.contains("At your limit") && failedFlow.adapterToMac == 30 && failedFlow.macWatts == 8,
              "Power Flow keeps the retained values but labels them last known and does not invent a limit")
        check((sourceBar.menuBarToolTip ?? "").contains("Last known: Holding charge") && (sourceBar.menuBarToolTip ?? "").contains("latest refresh failed") && (sourceBar.menuBarDescription ?? "").contains("Last known power source: plugged in, holding charge"),
              "The menu tooltip and accessibility description label the retained sample as last known")
        check(sourceBar.menuBarTitle.contains("76%") && !sourceBar.menuBarTitle.contains(BatteryReadoutCopy.noReadingPercentage) && sourceModel.metric("power") == "+0.0\u{00A0}W",
              "The menu bar keeps the retained values after the failed read")
        let failedAdapter = SpecificationsWidget(model: sourceModel, type: "adapter")
        check(failedAdapter.note?.contains("Last known adapter readings") == true,
              "The adapter specifications label retained readings as last known")
        let failedCallsBeforeRender = await sourceReader.callCount()
        sourceSurfaces("a failed read retains the last known plugged sample")
        let failedCallsAfterRender = await sourceReader.callCount()
        check(failedCallsAfterRender == failedCallsBeforeRender, "Rendering the last-known surfaces adds no provider reads")
        var modeCare = GardenStatus(); modeCare.status = "Top Up · hold at 100% until unplugged"; modeCare.topUp = true
        sourceModel.care = modeCare
        sourceBar.update()
        check((sourceBar.menuBarDescription ?? "").contains("Top Up · hold at 100% until unplugged") && (sourceBar.menuBarDescription ?? "").contains("Last known 76 percent") && (sourceBar.menuBarToolTip ?? "").contains("latest refresh failed"),
              "A helper mode owning the status title still labels retained values as last known")
        sourceModel.care = nil
        sourceBar.update()
        check(sourceFake.calls.isEmpty, "The power-source presentation checks perform no helper or CLI calls")
    }
}
#endif
