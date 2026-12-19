#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runChargeLimitCardChecks() async throws {
        // Charge Limit card: the real widget inside the full popover must not turn the zeroed
        // cold-start snapshot into "0%" or an empty real LevelBar. Availability is the same
        // snapshot state the header/menu bar use; a true 0% is available, and a failed read
        // retains the last successful 72% while the configured target and slider stay untouched.
        let cardClock = FakeClock(readoutStart)
        let cardZero = BatterySnapshot.parse(["CurrentCapacity": 0, "ExternalConnected": false, "AppleRawExternalConnected": false, "IsCharging": false, "Amperage": NSNumber(value: Int64(-500)), "Voltage": 12000])
        let card72 = BatterySnapshot.parse(["CurrentCapacity": 72, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": true, "Amperage": NSNumber(value: Int64(1000)), "Voltage": 12000])
        let cardReader = FixtureBatteryReader([cardZero, card72, BatterySnapshot()])
        let cardFake = FakeBackend()
        let cardModel = BatteryModel(backend: cardFake, store: StateStore(url: temp.appendingPathComponent("readout-charge-limit-card.json")), startPolling: false, batteryReader: { await cardReader.next() }, now: { cardClock.now })
        cardModel.showReadoutForChecks()
        cardModel.state.preferences.popoverWidgets = []
        cardModel.state.preferences.allowBelow80 = true
        cardModel.config["limit"] = 80
        cardModel.config["lowerLimitDelta"] = 5
        let cardTarget = cardModel.chargeLimitTarget
        let cardSliderRange = cardModel.chargeLimitRange
        @MainActor func cardLayout(width: CGFloat) -> (size: NSSize, image: NSImage?, hosted: NSImage?) {
            let view = ChargeWidget(model: cardModel).frame(width: width)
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
        @MainActor func fullPopoverLayout() -> (normal: NSSize, normalImage: NSImage?, normalHosted: NSImage?, narrow: NSSize, narrowImage: NSImage?, narrowHosted: NSImage?) {
            let (normalWindow, normalHosting) = hostedWindow(PopoverRoot(model: cardModel), size: standardPopoverSize)
            normalHosting.layoutSubtreeIfNeeded()
            let normalFit = normalHosting.fittingSize
            let normalRenderer = ImageRenderer(content: PopoverRoot(model: cardModel))
            normalRenderer.scale = 1
            let normalImage = normalRenderer.nsImage
            let normalHosted = hostedImage(normalHosting)
            normalWindow.orderOut(nil)
            let narrowView = PopoverRoot(model: cardModel, size: narrowPopoverSize)
            let (narrowWindow, narrowHosting) = hostedWindow(narrowView, size: narrowPopoverSize)
            narrowHosting.layoutSubtreeIfNeeded()
            // The fixed frame is the actual narrow size; `fittingSize` of the unconstrained view
            // would report the ideal width instead. The card's fixed-width renders prove content.
            let narrowFit = narrowHosting.frame.size
            let narrowRenderer = ImageRenderer(content: narrowView)
            narrowRenderer.scale = 1
            let narrowImage = narrowRenderer.nsImage
            let narrowHosted = hostedImage(narrowHosting)
            narrowWindow.orderOut(nil)
            return (normalFit, normalImage, normalHosted, narrowFit, narrowImage, narrowHosted)
        }
        @MainActor func recordCard(_ label: String) -> (readout: ChargeLevelReadout, normal: NSSize, narrow: NSSize) {
            let readout = ChargeWidget(model: cardModel).levelReadout
            let ringReadout = ChargeRing(model: cardModel).readout
            let normal = cardLayout(width: 408)
            let narrow = cardLayout(width: 328)
            let popover = fullPopoverLayout()
            check(ringReadout == readout, "The ring and card share the same availability/target readout while \(label)")
            check(normal.image != nil && normal.size.width <= 408 && normal.size.height > 0,
                  "The real Charge Limit card renders at normal width while \(label)")
            check(narrow.image != nil && narrow.size.width <= 328 && narrow.size.height > 0,
                  "The real Charge Limit card renders at narrow width while \(label)")
            check(normal.hosted != nil && narrow.hosted != nil,
                  "The real hosted Charge Limit card draws at both widths while \(label)")
            check(popover.normalImage?.size == standardPopoverSize && popover.normal == standardPopoverSize,
                  "The full offscreen popover renders at its default size while \(label)")
            check(popover.narrowImage?.size == narrowPopoverSize && popover.narrow == narrowPopoverSize,
                  "The full offscreen popover renders at its narrow size while \(label)")
            check(popover.normalHosted != nil && popover.narrowHosted != nil,
                  "The hosted full popover draws the real Charge Limit card while \(label)")
            check(cardModel.chargeLimitTarget == cardTarget && cardModel.chargeLimitRange == cardSliderRange,
                  "The configured target and slider range stay unchanged while \(label)")
            print("Charge Limit card \(label): normal=\(normal.size.width)x\(normal.size.height) narrow=\(narrow.size.width)x\(narrow.size.height) popover=\(popover.normal.width)x\(popover.normal.height)/\(popover.narrow.width)x\(popover.narrow.height) percent=\(readout.percentageText) level=\(readout.levelText) levelAX=\(readout.levelAccessibility) ringAX=\(readout.ringAccessibility)")
            return (readout, normal.size, narrow.size)
        }
        let coldCard = recordCard("no reading")
        check(coldCard.readout == ChargeLevelReadout(percent: 0, target: 80, available: false, sailingLower: 75),
              "The cold Charge Limit card keeps the configured target but has no available level")
        check(coldCard.readout.percentageText == BatteryReadoutCopy.noReadingPercentage && coldCard.readout.levelText == "—% / 80%" && coldCard.readout.ringTargetText == "of 80%",
              "The cold Charge Limit card shows explicit unknown percentage text and the target")
        check(coldCard.readout.levelAccessibility == "Battery percentage not read yet; target 80 percent" && coldCard.readout.ringAccessibility == "Battery percentage not read yet, charge limit 80 percent, sailing from 75 percent",
              "The cold Charge Limit card has explicit unknown accessible wording and retains the target")
        check(!cardModel.battery.available && !cardModel.readout.hasSuccessfulSample && cardModel.readoutAttempt == .none,
              "The cold Charge Limit card starts with no successful sample and no fabricated failure")
        let coldCardCalls = await cardReader.callCount()
        check(coldCardCalls == 0, "Rendering the cold Charge Limit card does not call the battery provider")
        _ = await cardModel.refreshBatteryReadout(allowReuse: false)
        let zeroCardCalls = await cardReader.callCount()
        let zeroCard = recordCard("a real 0%")
        check(zeroCardCalls == 1 && cardModel.battery.available && cardModel.battery.percent == 0,
              "A real 0% read is available rather than a placeholder")
        check(zeroCard.readout.percentageText == "0%" && zeroCard.readout.levelText == "0% / 80%" && zeroCard.readout.levelAccessibility == "Battery 0 percent of 80 percent target" && zeroCard.readout.ringAccessibility == "Battery 0 percent, charge limit 80 percent, sailing from 75 percent",
              "The Charge Limit card renders a real 0% as 0% with known-level accessible wording")
        check(abs(zeroCard.normal.height - coldCard.normal.height) < 0.5 && abs(zeroCard.narrow.height - coldCard.narrow.height) < 0.5,
              "The Charge Limit card keeps its height when the first real 0% arrives")
        _ = await cardModel.refreshBatteryReadout(allowReuse: false)
        let seventyTwoCardCalls = await cardReader.callCount()
        let seventyTwoCard = recordCard("72%")
        check(seventyTwoCardCalls == 2 && cardModel.battery.available && cardModel.battery.percent == 72,
              "The next successful Charge Limit read is 72%")
        check(seventyTwoCard.readout.percentageText == "72%" && seventyTwoCard.readout.levelText == "72% / 80%" && seventyTwoCard.readout.levelAccessibility == "Battery 72 percent of 80 percent target" && seventyTwoCard.readout.ringAccessibility == "Battery 72 percent, charge limit 80 percent, sailing from 75 percent",
              "The Charge Limit card renders 72% with known-level accessible wording")
        check(abs(seventyTwoCard.normal.height - coldCard.normal.height) < 0.5 && abs(seventyTwoCard.narrow.height - coldCard.narrow.height) < 0.5,
              "The Charge Limit card keeps its height at 72%")
        _ = await cardModel.refreshBatteryReadout(allowReuse: false)
        let failedCardCalls = await cardReader.callCount()
        let failedCard = recordCard("a failed read retaining 72%")
        check(failedCardCalls == 3 && cardModel.readoutAttemptFailed && cardModel.battery.available && cardModel.battery.percent == 72 && cardModel.readout.snapshot.percent == 72,
              "A failed Charge Limit read retains the last successful 72% sample")
        check(failedCard.readout == seventyTwoCard.readout && failedCard.readout.percentageText == "72%" && failedCard.readout.levelAccessibility == "Battery 72 percent of 80 percent target",
              "A failed read leaves the Charge Limit card's known level and target presentation unchanged")
        check(cardModel.readoutLine(now: cardClock.now).contains("latest refresh failed") && cardModel.readout.snapshot.percent == 72,
              "The shared readout line reports the failed latest refresh while the card retains 72%")
        check(abs(failedCard.normal.height - coldCard.normal.height) < 0.5 && abs(failedCard.narrow.height - coldCard.narrow.height) < 0.5,
              "The Charge Limit card keeps its height when a failed read retains 72%")
        let finalCardCalls = await cardReader.callCount()
        check(finalCardCalls == 3, "Rendering the full popover at every Charge Limit state adds no battery-provider calls")
        check(cardFake.calls.isEmpty, "The Charge Limit card checks perform no helper or CLI calls")
        print("Charge Limit card provider calls: cold=\(coldCardCalls) zero=\(zeroCardCalls) seventyTwo=\(seventyTwoCardCalls) failed=\(failedCardCalls) total=\(finalCardCalls)")
    }
}
#endif
