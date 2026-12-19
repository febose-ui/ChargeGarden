#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runHealthCardChecks() async throws {
        // Battery Health card: a cold/partial snapshot must not turn omitted IOKit health keys into
        // 0 mAh, Unknown condition, 0 cycles or 0% health. A valid level-only sample is available
        // but has no health fields; a real 0 CycleCount stays 0; a failed later read keeps the last
        // measured values and labels them last known. The real card is hosted offscreen at both
        // widths and rendering must not add provider or helper calls.
        let healthClock = FakeClock(readoutStart)
        let healthPartial = BatterySnapshot.parse(["CurrentCapacity": 64, "ExternalConnected": false, "AppleRawExternalConnected": false, "IsCharging": false, "Amperage": NSNumber(value: Int64(-1000)), "Voltage": 12000])
        let healthMeasured = BatterySnapshot.parse(["CurrentCapacity": 64, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "CycleCount": 0,
                                                    "NominalChargeCapacity": 4600, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4700, "BatteryHealth": "Good",
                                                    "Amperage": 0, "Voltage": 12000])
        let healthReader = FixtureBatteryReader([BatterySnapshot(), healthPartial, healthMeasured, BatterySnapshot()])
        let healthFake = FakeBackend()
        let healthModel = BatteryModel(backend: healthFake, store: StateStore(url: temp.appendingPathComponent("readout-health-card.json")), startPolling: false, batteryReader: { await healthReader.next() }, now: { healthClock.now })
        healthModel.showReadoutForChecks()
        healthModel.state.preferences.popoverWidgets = ["health"]
        @MainActor func healthLayout(width: CGFloat) -> (size: NSSize, image: NSImage?, hosted: NSImage?) {
            let view = SpecificationsWidget(model: healthModel, type: "health").frame(width: width)
            let (window, hosting) = hostedWindow(view, size: NSSize(width: width, height: 900))
            hosting.layoutSubtreeIfNeeded()
            let size = hosting.fittingSize
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let image = renderer.nsImage
            let hosted = hostedImage(hosting)
            window.orderOut(nil)
            return (size, image, hosted)
        }
        @MainActor func recordHealth(_ label: String) -> (readout: BatteryHealthReadout, normal: NSSize, narrow: NSSize) {
            let readout = healthModel.healthReadout
            let normal = healthLayout(width: 408)
            let narrow = healthLayout(width: 328)
            check(normal.image != nil && normal.size.width <= 408 && normal.size.height > 100,
                  "The real Battery Health card renders at normal width while \(label)")
            check(narrow.image != nil && narrow.size.width <= 328 && narrow.size.height > 100,
                  "The real Battery Health card renders at narrow width while \(label)")
            check(normal.hosted != nil && narrow.hosted != nil,
                  "The real hosted Battery Health card draws at both widths while \(label)")
            print("Battery Health card \(label): normal=\(normal.size.width)x\(normal.size.height) narrow=\(narrow.size.width)x\(narrow.size.height) fields=\(readout.fields.map { $0.1 }) health=\(readout.healthPercent) note=\(readout.note ?? "none")")
            return (readout, normal.size, narrow.size)
        }
        let coldHealth = recordHealth("no reading")
        let coldHealthCalls = await healthReader.callCount()
        check(coldHealthCalls == 0 && !healthModel.battery.available && healthModel.readoutAttempt == .none,
              "The cold Battery Health card starts with no successful sample and no fabricated failure")
        check(coldHealth.readout.fields.map { $0.1 } == ["—", "—", "—", "—", "—", coldHealth.readout.lastFullCharge],
              "The cold Battery Health card shows unavailable mAh, condition and cycles instead of zeros")
        check(coldHealth.readout.healthPercent == "—" && coldHealth.readout.note == "Battery health not yet read — values will appear after the first successful battery reading.",
              "The cold Battery Health card has no health percentage and says the values have not been read")
        _ = await healthModel.refreshBatteryReadout(allowReuse: false)
        let unknownHealthCalls = await healthReader.callCount()
        let unknownHealth = recordHealth("an unavailable first read")
        check(unknownHealthCalls == 1 && !healthModel.battery.available && healthModel.readoutAttemptFailed,
              "An unavailable first read leaves the Battery Health card without a sample")
        check(unknownHealth.readout.fields.map { $0.1 } == coldHealth.readout.fields.map { $0.1 } && unknownHealth.readout.note == coldHealth.readout.note,
              "An unavailable first read does not become a last-known sample or invent health values")
        _ = await healthModel.refreshBatteryReadout(allowReuse: false)
        let partialHealthCalls = await healthReader.callCount()
        let partialHealth = recordHealth("a valid level-only sample")
        check(partialHealthCalls == 2 && healthModel.battery.available && healthModel.battery.percent == 64 && healthModel.battery.design == 0 && healthModel.battery.rawMaximumCapacity == 0,
              "A level-only snapshot is available but carries no health fields")
        check(healthPartial.available && !healthPartial.designCapacityAvailable && !healthPartial.maximumCapacityAvailable && !healthPartial.nominalCapacityAvailable && !healthPartial.conditionReported && !healthPartial.cycleCountReported && !healthPartial.healthAvailable,
              "A valid level-only snapshot reports no health fields at the model level")
        check(healthMeasured.available && healthMeasured.designCapacityAvailable && healthMeasured.maximumCapacityAvailable && healthMeasured.nominalCapacityAvailable && healthMeasured.conditionReported && healthMeasured.cycleCountReported && healthMeasured.healthAvailable && healthMeasured.cycles == 0 && healthMeasured.maximumHealth == 94,
              "The measured snapshot reports all health fields, including a real zero CycleCount")
        check(partialHealth.readout.fields.map { $0.1 } == ["—", "—", "—", "—", "—", partialHealth.readout.lastFullCharge] && partialHealth.readout.healthPercent == "—",
              "A valid level-only sample still shows every missing health field as unavailable")
        check(partialHealth.readout.note == "Some battery-health fields were not reported by this Mac.",
              "A partial Battery Health sample says which fields were not reported instead of showing zeros")
        _ = await healthModel.refreshBatteryReadout(allowReuse: false)
        let measuredHealthCalls = await healthReader.callCount()
        measuredHealth = recordHealth("measured data and a real 0 cycles")
        check(measuredHealthCalls == 3 && healthModel.battery.available && healthModel.battery.cycles == 0 && healthModel.battery.cycleCountAvailable,
              "The measured snapshot reports a real zero CycleCount")
        check(measuredHealth.readout.designCapacity == DisplayFormat.milliampHours(5000) && measuredHealth.readout.maximumCapacity == DisplayFormat.milliampHours(4700) && measuredHealth.readout.macOSCapacity == DisplayFormat.milliampHours(4600) && measuredHealth.readout.condition == "Good",
              "The measured Battery Health card shows the reported capacities and condition")
        check(measuredHealth.readout.cycleCount == "0" && measuredHealth.readout.healthPercent == DisplayFormat.percent(94) && measuredHealth.readout.note == nil,
              "A real 0 cycles stays 0, health is calculated only from the reported operands, and no note is shown")
        check(healthModel.metric("cycles") == "0" && healthModel.metric("health") == DisplayFormat.percent(94) && healthModel.metric("capacity") == DisplayFormat.milliampHours(4600) && healthModel.metric("condition") == "Good",
              "The existing menu-metric conventions agree with the measured health card")
        _ = await healthModel.refreshBatteryReadout(allowReuse: false)
        let failedHealthCalls = await healthReader.callCount()
        let failedHealth = recordHealth("a failed read retaining measured health data")
        check(failedHealthCalls == 4 && healthModel.readoutAttemptFailed && healthModel.battery == healthMeasured && healthModel.readout.snapshot == healthMeasured,
              "A failed later read retains the last successful measured health sample")
        check(failedHealth.readout.fields.map { $0.1 } == measuredHealth.readout.fields.map { $0.1 } && failedHealth.readout.healthPercent == measuredHealth.readout.healthPercent && failedHealth.readout.cycleCount == "0",
              "The failed-read Battery Health card keeps every measured value, including real 0 cycles")
        check(failedHealth.readout.note == "Last known battery health — the latest refresh failed.",
              "The failed-read Battery Health card labels the retained values as last known")
        let healthCallsBeforePopover = await healthReader.callCount()
        let (healthPopoverWindow, healthPopoverHosting) = hostedWindow(PopoverRoot(model: healthModel), size: standardPopoverSize)
        healthPopoverHosting.layoutSubtreeIfNeeded()
        let healthPopoverFit = healthPopoverHosting.fittingSize
        let healthPopoverRenderer = ImageRenderer(content: PopoverRoot(model: healthModel))
        healthPopoverRenderer.scale = 1
        let healthPopoverImage = healthPopoverRenderer.nsImage
        let healthPopoverHosted = hostedImage(healthPopoverHosting)
        healthPopoverWindow.orderOut(nil)
        check(healthPopoverImage?.size == standardPopoverSize && healthPopoverFit == standardPopoverSize && healthPopoverHosted != nil,
              "The full offscreen popover hosts the real Battery Health card at its default size")
        let healthNarrowView = PopoverRoot(model: healthModel, size: narrowPopoverSize)
        let (healthNarrowWindow, healthNarrowHosting) = hostedWindow(healthNarrowView, size: narrowPopoverSize)
        healthNarrowHosting.layoutSubtreeIfNeeded()
        let healthNarrowRenderer = ImageRenderer(content: healthNarrowView)
        healthNarrowRenderer.scale = 1
        let healthNarrowImage = healthNarrowRenderer.nsImage
        let healthNarrowHosted = hostedImage(healthNarrowHosting)
        healthNarrowWindow.orderOut(nil)
        check(healthNarrowImage?.size == narrowPopoverSize && healthNarrowHosting.frame.size == narrowPopoverSize && healthNarrowHosted != nil,
              "The narrow offscreen popover hosts the real Battery Health card")
        let finalHealthCalls = await healthReader.callCount()
        check(finalHealthCalls == healthCallsBeforePopover && finalHealthCalls == 4,
              "Rendering the Battery Health card and full popover adds no battery-provider calls")
        check(healthFake.calls.isEmpty, "The Battery Health card checks perform no helper or CLI calls")
        print("Battery Health card provider calls: cold=\(coldHealthCalls) unknown=\(unknownHealthCalls) partial=\(partialHealthCalls) measured=\(measuredHealthCalls) failed=\(failedHealthCalls) total=\(finalHealthCalls)")
    }
}
#endif
