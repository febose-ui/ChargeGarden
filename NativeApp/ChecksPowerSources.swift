#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runPowerSourceChecks() async throws {
        // Power-source presentation: availability, not the zeroed snapshot, decides whether the
        // power source is known; real unplugged and plugged-not-charging samples stay distinct,
        // and a failed refresh labels the retained sample as last known.
        let sourceClock = FakeClock(readoutStart)
        let sourceBattery = BatterySnapshot.parse(["CurrentCapacity": 64, "ExternalConnected": false, "AppleRawExternalConnected": false, "IsCharging": false, "Amperage": NSNumber(value: Int64(-1000)), "Voltage": 12000])
        let sourceAC = BatterySnapshot.parse(["CurrentCapacity": 76, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "Amperage": 0, "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 8000], "AdapterDetails": ["Watts": 35]])
        let sourceReader = FixtureBatteryReader([BatterySnapshot(), sourceBattery, sourceAC, BatterySnapshot()])
        let sourceFake = FakeBackend()
        let sourceModel = BatteryModel(backend: sourceFake, store: StateStore(url: temp.appendingPathComponent("readout-power-source.json")), startPolling: false, batteryReader: { await sourceReader.next() }, now: { sourceClock.now })
        sourceModel.showReadoutForChecks()
        sourceModel.ready = true; sourceModel.gardenReady = true
        sourceModel.state.preferences.menuItems = ["percentage"]
        sourceModel.state.preferences.popoverWidgets = ["status"]
        let sourceBar = StatusBarController(model: sourceModel)
        sourceBar.update()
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
        check(signedCharge.batteryWatts == 18 && signedCharge.batteryWattsText == "+18.0 W" && signedDrain.batteryWatts == -18 && signedDrain.batteryWattsText == "-18.0 W" && signedDrain.flowCase == .chargerTooWeak,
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
        check(PowerFlowCopy.expandLabel(expanded: false) == "Show Power Flow" && PowerFlowCopy.expandLabel(expanded: true) == "Hide Power Flow" && PowerFlowCopy.breakdownLabel(details: false) == "Show what is using the power" && PowerFlowCopy.breakdownLabel(details: true) == "Hide what is using the power",
              "Power Flow keyboard and accessibility labels stay explicit")
        sourceClock.advance(1)
        _ = await sourceModel.refreshBatteryReadout()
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
        check(coldAdapter.adapterNote?.contains("Power source not yet read") == true && !(coldAdapter.adapterNote ?? "").contains("Unplugged"),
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
        _ = await sourceModel.refreshBatteryReadout()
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
        check(sourceBar.menuBarTitle.contains("64%") && sourceModel.metric("power") == "-12.0 W",
              "The menu bar shows the observed percentage and signed battery power")
        let batteryAdapter = SpecificationsWidget(model: sourceModel, type: "adapter")
        check(batteryAdapter.adapterNote?.contains("Unplugged") == true,
              "The adapter specifications report the observed unplugged sample")
        let batteryCallsBeforeRender = await sourceReader.callCount()
        sourceSurfaces("the Mac is observed on battery")
        let batteryCallsAfterRender = await sourceReader.callCount()
        check(batteryCallsAfterRender == batteryCallsBeforeRender, "Rendering the observed on-battery surfaces adds no provider reads")
        sourceClock.advance(1)
        _ = await sourceModel.refreshBatteryReadout()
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
        check(sourceBar.menuBarTitle.contains("76%") && sourceModel.metric("power") == "+0.0 W",
              "The menu bar shows the plugged-not-charging percentage and a real zero battery flow")
        let acAdapter = SpecificationsWidget(model: sourceModel, type: "adapter")
        check(acAdapter.adapterNote == nil,
              "The adapter specifications do not show an unplugged note while the charger is connected")
        let acCallsBeforeRender = await sourceReader.callCount()
        sourceSurfaces("the charger is connected and the battery is not charging")
        let acCallsAfterRender = await sourceReader.callCount()
        check(acCallsAfterRender == acCallsBeforeRender, "Rendering the plugged-not-charging surfaces adds no provider reads")
        sourceClock.advance(1)
        _ = await sourceModel.refreshBatteryReadout()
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
        check(sourceBar.menuBarTitle.contains("76%") && !sourceBar.menuBarTitle.contains(BatteryReadoutCopy.noReadingPercentage) && sourceModel.metric("power") == "+0.0 W",
              "The menu bar keeps the retained values after the failed read")
        let failedAdapter = SpecificationsWidget(model: sourceModel, type: "adapter")
        check(failedAdapter.adapterNote?.contains("Last known adapter readings") == true,
              "The adapter specifications label retained readings as last known")
        let failedCallsBeforeRender = await sourceReader.callCount()
        sourceSurfaces("a failed read retains the last known plugged sample")
        let failedCallsAfterRender = await sourceReader.callCount()
        check(failedCallsAfterRender == failedCallsBeforeRender, "Rendering the last-known surfaces adds no provider reads")
        var modeCare = GardenStatus(); modeCare.status = "Topping up"; modeCare.topUp = true
        sourceModel.care = modeCare
        sourceBar.update()
        check((sourceBar.menuBarDescription ?? "").contains("Topping up") && (sourceBar.menuBarDescription ?? "").contains("Last known 76 percent") && (sourceBar.menuBarToolTip ?? "").contains("latest refresh failed"),
              "A helper mode owning the status title still labels retained values as last known")
        sourceModel.care = nil
        sourceBar.update()
        check(sourceFake.calls.isEmpty, "The power-source presentation checks perform no helper or CLI calls")
        // Power Flow through the shared readout: a partial read never becomes a power source,
        // a wake/source transition labels the retained flow as waiting, and a successful read
        // begun after the event recovers it. The provider is a fixture; the backend is untouched.
        let transitionClock = FakeClock(readoutStart)
        let sourcePartial = BatterySnapshot.parse(["CurrentCapacity": 70, "AppleRawExternalConnected": true, "IsCharging": true, "Amperage": NSNumber(value: Int64(1000)), "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 8000], "AdapterDetails": ["Watts": 35]])
        let sourceAtLimit = BatterySnapshot.parse(["CurrentCapacity": 80, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "Amperage": 0, "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 8000], "AdapterDetails": ["Watts": 35]])
        let sourceAboveLimit = BatterySnapshot.parse(["CurrentCapacity": 81, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "Amperage": 0, "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 8000], "AdapterDetails": ["Watts": 35]])
        let sourceCharging = BatterySnapshot.parse(["CurrentCapacity": 70, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": true, "Amperage": NSNumber(value: Int64(1500)), "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 12000], "AdapterDetails": ["Watts": 35]])
        let sourceSupplement = BatterySnapshot.parse(["CurrentCapacity": 70, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "Amperage": NSNumber(value: Int64(-417)), "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 35000], "AdapterDetails": ["Watts": 96]])
        let sourceWeak = BatterySnapshot.parse(["CurrentCapacity": 70, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "Amperage": NSNumber(value: Int64(-417)), "Voltage": 12000, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 35000], "AdapterDetails": ["Watts": 30]])
        let transitionReader = FixtureBatteryReader([sourceAtLimit, sourceBattery, sourceAtLimit, sourcePartial, sourceCharging, sourceAboveLimit, sourceSupplement, sourceWeak, sourceAC])
        let transitionFake = FakeBackend()
        let transitionModel = BatteryModel(backend: transitionFake, store: StateStore(url: temp.appendingPathComponent("readout-flow-transitions.json")), startPolling: false, batteryReader: { await transitionReader.next() }, now: { transitionClock.now })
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
        _ = await transitionModel.refreshBatteryReadout()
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
        _ = await transitionModel.refreshBatteryReadout()
        let sourceRecovered = transitionModel.powerFlow
        check(sourceRecovered.flowCase == .onBattery && sourceRecovered.freshness == .current && !sourceRecovered.lastKnown && sourceRecovered.displayCaption == "On battery: the battery is the only source." && transitionModel.readout.eventAwaitingRefresh == nil,
              "A read begun after the source transition recovers the unplugged flow")
        transitionModel.recordBatterySnapshot(BatterySnapshot(), at: transitionClock.now)
        let transitionFailedFlow = transitionModel.powerFlow
        check(transitionFailedFlow.flowCase == .onBattery && transitionFailedFlow.freshness == .lastKnown(attemptFailed: true) && transitionFailedFlow.lastKnown && transitionFailedFlow.displayCaption.contains("latest refresh failed") && transitionFailedFlow.accessibilityCaption.contains("latest refresh failed"),
              "A failed refresh keeps the retained unplugged flow and names the failure on both captions")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout()
        let failureRecovered = transitionModel.powerFlow
        check(failureRecovered.flowCase == .atLimit && failureRecovered.freshness == .current && !failureRecovered.lastKnown && !failureRecovered.displayCaption.contains("latest refresh failed"),
              "A successful retry clears the failed-flow wording")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout()
        let partialFlow = transitionModel.powerFlow
        check(partialFlow.flowCase == .sourceUnknown && partialFlow.isNeutral && !partialFlow.lastKnown && partialFlow.adapterToMac == 0 && partialFlow.adapterToBattery == 0 && partialFlow.batteryToMac == 0 && partialFlow.displayCaption.contains("Power source not reported") && partialFlow.accessibilityCaption.contains("Power source not reported") && !partialFlow.displayCaption.contains("On battery"),
              "A fresh partial read without ExternalConnected is neutral and never becomes On battery")
        let partialCallsBefore = await transitionReader.callCount()
        flowSurfaces("while the source is unreported")
        let partialCallsAfter = await transitionReader.callCount()
        check(partialCallsAfter == partialCallsBefore, "Rendering the source-unknown flow surfaces adds no provider reads")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout()
        let chargingFlow = transitionModel.powerFlow
        check(chargingFlow.flowCase == .charging && chargingFlow.freshness == .current && chargingFlow.batteryWatts == 18 && chargingFlow.displayCaption.contains("Charging") && !chargingFlow.displayCaption.contains("Power source not reported"),
              "A complete charging read recovers the flow after the partial read")
        flowSurfaces("while charging")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout()
        let aboveFlow = transitionModel.powerFlow
        check(aboveFlow.flowCase == .pluggedIdle && !aboveFlow.displayCaption.contains("At your limit") && aboveFlow.displayCaption.contains("battery is idle"),
              "A level above the configured limit is not called at the limit")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout()
        let supplementFlow = transitionModel.powerFlow
        check(supplementFlow.flowCase == .batterySupplement && supplementFlow.batteryToMac == 5.004 && supplementFlow.displayCaption.contains("supplying some of the power") && !supplementFlow.displayCaption.contains("Charger too weak"),
              "Supplemental battery power without capacity evidence is neutral")
        flowSurfaces("with supplemental battery power")
        transitionClock.advance(1)
        _ = await transitionModel.refreshBatteryReadout()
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
        _ = await transitionModel.refreshBatteryReadout()
        let invalidRecovered = transitionModel.powerFlow
        check(invalidRecovered.flowCase == .pluggedIdle && invalidRecovered.batteryWatts == 0 && invalidRecovered.displayCaption.contains("battery is idle"),
              "A valid read after invalid values recovers the flow")
        check(acFlow.accessibilityCaption == "Power flow. " + acFlow.displayCaption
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
        print("Power Flow captions: idle=[\(acFlow.displayCaption)] atLimit=[\(wakeRecovered.displayCaption)] charging=[\(chargingFlow.displayCaption)] supplement=[\(supplementFlow.displayCaption)] weak=[\(weakFlow.displayCaption)] partial=[\(partialFlow.displayCaption)] failed=[\(transitionFailedFlow.displayCaption)] invalid=[\(invalidFlow.displayCaption)]")
        // Status card and tooltip: observed plugged/not-charging is separate from the configured
        // limit; "at the limit" needs measured level plus known source/charging; explicit helper
        // modes are reported from their own flags; unknown source is never On battery; and the
        // shared readout's transition/failure freshness is prefixed as last known. Every surface
        // is hosted at normal and narrow widths; the tooltip is the real menu-bar tooltip.
        let statusClock = FakeClock(readoutStart)
        let statusReader = FixtureBatteryReader([sourceAC])
        let statusFake = FakeBackend()
        let statusModel = BatteryModel(backend: statusFake, store: StateStore(url: temp.appendingPathComponent("status-readout.json")), startPolling: false, batteryReader: { await statusReader.next() }, now: { statusClock.now })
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
        func oneLine(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: " | ") }
        print("Status tooltips: below=[\(oneLine(belowTooltip))] atLimit=[\(oneLine(atLimitTooltip))] above=[\(oneLine(aboveTooltip))] unknown=[\(oneLine(unknownTooltip))] failed=[\(oneLine(failedTooltip))]")
    }
}
#endif
