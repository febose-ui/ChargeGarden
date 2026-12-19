#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runSystemTimeEstimateChecks() async throws {
        // System time estimate: the OS's AvgTimeToFull/AvgTimeToEmpty is directional and is only
        // valid for the condition it describes. Missing keys are not "unplugged"/"not charging",
        // a 65535 sentinel is not a time, and a plugged/paused reading must not borrow a
        // time-to-empty. A confirmed signed discharge while plugged in may legitimately have a
        // time-to-empty, but its copy must not imply the Mac is on battery.
        func eta(_ extra: [String: Any]) -> BatterySnapshot {
            BatterySnapshot.parse(["CurrentCapacity": 72, "Voltage": 12000, "NominalChargeCapacity": 5000].merging(extra) { _, new in new })
        }
        func hasEstimate(_ snapshot: BatterySnapshot, _ direction: BatterySystemTimeEstimate.Direction,
                         _ minutes: Int, _ basis: BatterySystemTimeEstimate.Basis) -> Bool {
            snapshot.systemTimeEstimate == BatterySystemTimeEstimate(direction: direction, minutes: minutes, basis: basis)
        }
        let etaCharging = eta(["ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": true,
                               "Amperage": NSNumber(value: Int64(1000)), "AvgTimeToFull": 95, "AvgTimeToEmpty": 240])
        check(hasEstimate(etaCharging, .toFull, 95, .charging),
              "Charging uses AvgTimeToFull even when AvgTimeToEmpty is also present")
        let etaUnplugged = eta(["ExternalConnected": false, "AppleRawExternalConnected": false, "IsCharging": false,
                                "Amperage": NSNumber(value: Int64(-1000)), "AvgTimeToEmpty": 125, "AvgTimeToFull": 30])
        check(hasEstimate(etaUnplugged, .toEmpty, 125, .unplugged),
              "An explicitly unplugged reading uses AvgTimeToEmpty and keeps its direction")
        let etaSentinelEmpty = eta(["ExternalConnected": false, "IsCharging": false,
                                    "Amperage": NSNumber(value: Int64(-1000)), "AvgTimeToEmpty": 65535])
        let etaSentinelFull = eta(["ExternalConnected": true, "IsCharging": true,
                                   "Amperage": NSNumber(value: Int64(1000)), "AvgTimeToFull": 65535, "AvgTimeToEmpty": 240])
        check(etaSentinelEmpty.systemTimeEstimate == nil && etaSentinelFull.systemTimeEstimate == nil,
              "The 65535 OS sentinel is not shown as a time in either direction")
        let etaZero = eta(["ExternalConnected": false, "AvgTimeToEmpty": 0])
        let etaNaN = eta(["ExternalConnected": false, "AvgTimeToEmpty": Double.nan])
        let etaInfinite = eta(["ExternalConnected": false, "AvgTimeToEmpty": Double.infinity])
        check(etaZero.systemTimeEstimate == nil && etaNaN.systemTimeEstimate == nil && etaInfinite.systemTimeEstimate == nil,
              "Zero and non-finite OS time values are rejected instead of becoming estimates")
        let etaPluggedIdle = eta(["ExternalConnected": true, "IsCharging": false, "Amperage": 0, "AvgTimeToEmpty": 240])
        check(etaPluggedIdle.systemTimeEstimate == nil,
              "A plugged, not-charging reading does not borrow AvgTimeToEmpty")
        let etaMissingFacts = BatterySnapshot.parse(["CurrentCapacity": 72, "AvgTimeToEmpty": 240, "AvgTimeToFull": 95])
        check(etaMissingFacts.systemTimeEstimate == nil && !etaMissingFacts.sourceKnown && !etaMissingFacts.chargingKnown,
              "Missing source and charging keys are not inferred as unplugged or discharging")
        let etaUnpluggedNoCharging = BatterySnapshot.parse(["ExternalConnected": false, "AvgTimeToEmpty": 240])
        check(hasEstimate(etaUnpluggedNoCharging, .toEmpty, 240, .unplugged),
              "An explicit unplugged source is enough for time-to-empty when IsCharging is missing")
        let etaSignedOnly = BatterySnapshot.parse(["Amperage": NSNumber(value: Int64(-1000)), "Voltage": 12000, "AvgTimeToEmpty": 240])
        check(hasEstimate(etaSignedOnly, .toEmpty, 240, .signedDischarge),
              "A confirmed signed discharge is enough for time-to-empty when source and charging keys are missing")
        let etaPluggedDischarge = eta(["ExternalConnected": true, "IsCharging": false,
                                       "Amperage": NSNumber(value: Int64(-1000)), "AvgTimeToEmpty": 240])
        check(hasEstimate(etaPluggedDischarge, .toEmpty, 240, .signedDischarge),
              "A confirmed discharge while plugged in keeps a valid time-to-empty")
        let etaContradictory = eta(["ExternalConnected": false, "IsCharging": true,
                                    "Amperage": NSNumber(value: Int64(1000)), "AvgTimeToFull": 95])
        check(etaContradictory.systemTimeEstimate == nil,
              "Charging plus an explicitly unplugged source is contradictory and gets no estimate")
        let etaChargingNoSource = BatterySnapshot.parse(["IsCharging": true, "Amperage": NSNumber(value: Int64(1000)), "AvgTimeToFull": 95])
        check(hasEstimate(etaChargingNoSource, .toFull, 95, .charging),
              "Explicit charging is enough for time-to-full when the source key is missing")
        let etaFullWhileIdle = eta(["ExternalConnected": true, "IsCharging": false, "AvgTimeToFull": 95])
        let etaEmptyWhileCharging = eta(["ExternalConnected": true, "IsCharging": true, "AvgTimeToEmpty": 240])
        check(etaFullWhileIdle.systemTimeEstimate == nil && etaEmptyWhileCharging.systemTimeEstimate == nil,
              "Each OS direction is ignored when its matching condition is not observed")
        check(BatterySystemTimeEstimateCopy.liveText(etaCharging.systemTimeEstimate!, pluggedIn: true) == "Time to Full: 1h\u{00A0}35m"
              && BatterySystemTimeEstimateCopy.liveText(etaUnplugged.systemTimeEstimate!) == "Time Remaining: 2h\u{00A0}05m"
              && BatterySystemTimeEstimateCopy.liveText(etaPluggedDischarge.systemTimeEstimate!, pluggedIn: true) == "Time to Empty: 4h\u{00A0}00m (discharging while plugged in)"
              && BatterySystemTimeEstimateCopy.liveText(etaSignedOnly.systemTimeEstimate!) == "Time to Empty: 4h\u{00A0}00m"
              && BatterySystemTimeEstimateCopy.menuText(etaCharging.systemTimeEstimate!) == "↑1h35"
              && BatterySystemTimeEstimateCopy.menuText(etaUnplugged.systemTimeEstimate!) == "↓2h05"
              && BatterySystemTimeEstimateCopy.menuText(etaPluggedDischarge.systemTimeEstimate!) == "↓4h00",
              "The live copy names the direction and does not claim a plugged discharge is on battery")
        func etaText(_ snapshot: BatterySnapshot) -> String {
            var readout = BatteryReadout(); readout.record(snapshot, at: readoutStart)
            return BatterySystemTimeEstimateReadout(readout: readout, status: readout.status(now: readoutStart, expectedInterval: 10)).text
        }
        let etaEmptyReadout = BatteryReadout()
        let etaEmptyState = BatterySystemTimeEstimateReadout(readout: etaEmptyReadout, status: etaEmptyReadout.status(now: readoutStart, expectedInterval: 10))
        check(etaEmptyState.text == "Time estimate unavailable — no successful battery reading yet" && etaEmptyState.menuText == "—",
              "No successful reading withholds the estimate from both copy surfaces")
        check(etaText(etaPluggedIdle) == "Plugged in, not charging — no time estimate"
              && etaText(etaMissingFacts) == "Power source and charging status not reported — no time estimate"
              && etaText(etaSentinelEmpty) == "Time estimate unavailable — macOS did not report one"
              && etaText(etaSentinelFull) == "Time to full unavailable — macOS did not report one"
              && etaText(etaContradictory) == "Time estimate unavailable — charging and power-source readings disagree",
              "Unavailable and paused conditions get honest, condition-specific copy")
        let etaSourcePluggedNoCharging = eta(["ExternalConnected": true, "AvgTimeToEmpty": 240])
        let etaSourceMissingNotCharging = BatterySnapshot.parse(["IsCharging": false, "AvgTimeToEmpty": 240])
        check(etaText(etaSourcePluggedNoCharging) == "Plugged in, charging status not reported — no time estimate"
              && etaText(etaSourceMissingNotCharging) == "Power source not reported — no time estimate",
              "A single missing fact is named instead of being turned into the other state")
        var etaAgedReadout = BatteryReadout(); etaAgedReadout.record(etaPluggedIdle, at: readoutStart)
        let etaAgedState = BatterySystemTimeEstimateReadout(readout: etaAgedReadout,
                                                           status: etaAgedReadout.status(now: readoutStart.addingTimeInterval(200), expectedInterval: 10))
        check(etaAgedState.freshness == .lastKnown(readoutStart, attemptFailed: false)
              && etaAgedState.text == "Time estimate unavailable — battery reading is out of date",
              "An aged sample with no estimate says it is out of date, not that the latest refresh failed")
        // Deterministic provider sequence: live charging, a power-source transition, a fresh
        // unplugged read, a failed refresh, wake, recovery, then charging again. Rendering the
        // real Level card must not add a provider call. The OS readout keeps its directional
        // copy for diagnostics, while the menu and Level card show the shared measured estimate.
        let etaClock = FakeClock(readoutStart)
        let etaReader = FixtureBatteryReader([etaCharging, etaUnplugged, BatterySnapshot(), etaUnplugged, etaCharging])
        let etaFake = FakeBackend()
        let etaModel = BatteryModel(backend: etaFake, store: StateStore(url: temp.appendingPathComponent("eta-model.json")),
                                    startPolling: false, batteryReader: { await etaReader.next() }, now: { etaClock.now }, monotonicNow: { etaClock.now.timeIntervalSinceReferenceDate })
        check(etaModel.systemTimeEstimateReadout(now: etaClock.now).text == "Time estimate unavailable — no successful battery reading yet"
              && etaModel.metric("remaining") == "—",
              "The cold model withholds the system time estimate")
        await etaModel.refreshBatteryReadout(background: false, allowReuse: false)
        let etaFirstCalls = await etaReader.callCount()
        check(etaFirstCalls == 1 && etaModel.systemTimeEstimateReadout(now: etaClock.now).text == "Time to Full: 1h\u{00A0}35m"
              && etaModel.metric("remaining") == "~↑24m",
              "A successful charging read keeps OS diagnostics while the menu uses the measured charge estimate")
        etaModel.noteReadoutEvent(.powerSource)
        let etaPowerPause = etaModel.systemTimeEstimateReadout(now: etaClock.now)
        check(etaPowerPause.freshness == .waiting(.powerSource)
              && etaPowerPause.text == "Time estimate paused after a power-source change — waiting for a fresh battery reading"
              && etaModel.metric("remaining") == "—",
              "A power-source change withholds the old time-to-full instead of showing it as live")
        etaClock.advance(1)
        await etaModel.refreshBatteryReadout(background: false, allowReuse: false)
        check(etaModel.systemTimeEstimateReadout(now: etaClock.now).text == "Time Remaining: 2h\u{00A0}05m"
              && etaModel.metric("remaining") == "~↓3h36",
              "The post-event unplugged read switches the menu to measured time remaining")
        etaClock.advance(1)
        await etaModel.refreshBatteryReadout(background: false, allowReuse: false)
        let etaLastKnownTime = DisplayFormat.time(readoutStart.addingTimeInterval(1))
        let etaFailed = etaModel.systemTimeEstimateReadout(now: etaClock.now)
        check(etaModel.readoutAttemptFailed && etaFailed.freshness == .lastKnown(readoutStart.addingTimeInterval(1), attemptFailed: true)
              && etaFailed.text == "Last known time remaining: 2h\u{00A0}05m · " + etaLastKnownTime
              && etaModel.metric("remaining") == "—",
              "A failed refresh keeps the estimate only as dated last-known copy and withholds it from the menu")
        etaClock.advance(1)
        etaModel.noteReadoutEvent(.wake)
        let etaWakePause = etaModel.systemTimeEstimateReadout(now: etaClock.now)
        check(etaWakePause.freshness == .waiting(.wake)
              && etaWakePause.text == "Time estimate paused after wake — waiting for a fresh battery reading"
              && etaModel.metric("remaining") == "—",
              "Wake withholds the pre-wake estimate until a post-wake read lands")
        @MainActor func etaHostedImage(_ hosting: NSView) -> NSImage? {
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let image = NSImage(size: hosting.bounds.size)
            image.addRepresentation(rep)
            return image
        }
        @MainActor func etaLayout(_ graph: TelemetryGraph, width: CGFloat) -> (size: NSSize, image: NSImage?, hosted: NSImage?) {
            let view = graph.frame(width: width)
            let (window, hosting) = hostedWindow(view, size: NSSize(width: width, height: 900))
            hosting.layoutSubtreeIfNeeded()
            let size = hosting.fittingSize
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let image = renderer.nsImage
            let hosted = etaHostedImage(hosting)
            window.orderOut(nil)
            return (size, image, hosted)
        }
        etaModel.state.preferences.graphMinutes = 60
        let etaHistoryURL = temp.appendingPathComponent("eta-history.json")
        let etaHistory = TelemetryHistory(file: etaHistoryURL)
        etaHistory.points = (0..<10).map { index in
            TelemetryPoint(time: etaClock.now.addingTimeInterval(Double(index - 10) * 60), percent: 70 + Double(index),
                           temperature: nil, batteryWatts: -10, systemWatts: nil)
        }
        let etaPausedGraph = TelemetryGraph(model: etaModel, history: etaHistory, kind: "levelGraph", endTime: etaClock.now)
        let etaPausedNarrow = etaLayout(etaPausedGraph, width: 328)
        check(etaPausedGraph.systemTimeEstimateText == "Time estimate paused after wake — waiting for a fresh battery reading"
              && etaPausedNarrow.image != nil && etaPausedNarrow.hosted != nil && etaPausedNarrow.size.width <= 328 && etaPausedNarrow.size.height > 100,
              "The real Level card hosts the paused-after-wake copy at narrow width")
        etaClock.advance(1)
        await etaModel.refreshBatteryReadout(background: false, allowReuse: false)
        check(!etaModel.readoutAttemptFailed && etaModel.systemTimeEstimateReadout(now: etaClock.now).text == "Time Remaining: 2h\u{00A0}05m"
              && etaModel.metric("remaining") == "~↓3h36",
              "A post-wake read clears the pause and restores the measured menu estimate")
        etaClock.advance(1)
        await etaModel.refreshBatteryReadout(background: false, allowReuse: false)
        check(etaModel.systemTimeEstimateReadout(now: etaClock.now).text == "Time to Full: 1h\u{00A0}35m"
              && etaModel.metric("remaining") == "~↑24m",
              "A later charging read switches the menu back to the measured time-to-limit estimate")
        let etaGraph = TelemetryGraph(model: etaModel, history: etaHistory, kind: "levelGraph", endTime: etaClock.now)
        let etaNormal = etaLayout(etaGraph, width: 408)
        let etaNarrow = etaLayout(etaGraph, width: 328)
        check(etaGraph.systemTimeEstimateText == "Time to 80% limit: roughly 0h\u{00A0}24m"
              && etaNormal.image != nil && etaNormal.hosted != nil && etaNormal.size.width <= 408 && etaNormal.size.height > 100
              && etaNarrow.image != nil && etaNarrow.hosted != nil && etaNarrow.size.width <= 328 && etaNarrow.size.height > 100,
              "The real Level card hosts the low-confidence measured estimate at normal and narrow widths")
        let etaFinalCalls = await etaReader.callCount()
        check(etaFinalCalls == 5, "The ETA state changes and hosted cards used exactly five scripted provider reads")
        check(etaHistory.points.count == 10 && !FileManager.default.fileExists(atPath: etaHistoryURL.path) && etaFake.calls.isEmpty,
              "The ETA fixtures append no history, write no history file and perform no helper or CLI calls")
        print("System ETA: parse sentinel=\(etaSentinelEmpty.systemTimeEstimate == nil)/\(etaSentinelFull.systemTimeEstimate == nil) "
              + "charging=[\(etaCharging.systemTimeEstimate.map { BatterySystemTimeEstimateCopy.liveText($0) } ?? "nil")] "
              + "unplugged=[\(etaUnplugged.systemTimeEstimate.map { BatterySystemTimeEstimateCopy.liveText($0) } ?? "nil")] "
              + "pluggedIdle=[\(etaText(etaPluggedIdle))] failed=[\(etaFailed.text)] wake=[\(etaWakePause.text)] "
              + "live=[\(etaModel.systemTimeEstimateText)] menu=[\(etaModel.metric("remaining"))] "
              + "providerCalls=\(etaFinalCalls) helperCalls=\(etaFake.calls.count) historyPoints=\(etaHistory.points.count) "
              + "hosted=\(etaNormal.size.width)x\(etaNormal.size.height)/\(etaNarrow.size.width)x\(etaNarrow.size.height)")
    }
}
#endif
