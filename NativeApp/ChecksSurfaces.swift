#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runSurfaceChecks() async throws {
        // Fresh failure inside the Current window, driven through the real offscreen SwiftUI
        // control and the AppKit menu item. The held fake reader makes the failure deterministic;
        // the fake clock keeps the retained sample inside its current window throughout.
        let freshClock = FakeClock(readoutStart)
        let freshReader = HeldBatteryReader([BatterySnapshot(), unpluggedReading])
        let freshFake = FakeBackend()
        let freshModel = BatteryModel(backend: freshFake, store: StateStore(url: temp.appendingPathComponent("readout-fresh-failure.json")), startPolling: false, batteryReader: { await freshReader.next() }, now: { freshClock.now }, monotonicNow: { freshClock.now.timeIntervalSinceReferenceDate })
        freshModel.showReadoutForChecks()
        freshModel.recordBatterySnapshot(pluggedReading, at: readoutStart)
        let liveStateBeforeFailure = freshModel.liveState
        let freshBar = StatusBarController(model: freshModel)
        freshBar.update()
        check(freshModel.readoutAttempt == .succeeded && freshModel.readoutStatus(now: freshClock.now) == .current && !freshModel.readoutNeedsRetry(now: freshClock.now) && (freshBar.menuBarToolTip ?? "").contains("Battery reading current") && !(freshBar.menuBarToolTip ?? "").contains("latest refresh failed") && freshBar.menuBarTitle.contains("72"),
              "The fresh fixture starts with a successful current seed and no Retry")
        let (freshWindow, freshHosting) = hostedWindow(BatteryReadoutLine(model: freshModel).frame(width: 1000, height: 60), size: NSSize(width: 1000, height: 60))
        check(hostedControl(in: freshHosting) == nil, "The popover has no Retry control while the successful seed is current")
        freshClock.advance(2)
        let freshFailure = Task { await freshModel.retryBatteryRead() }
        var freshFailureWaits = 0
        while await freshReader.callCount() < 1 && freshFailureWaits < 200 { freshFailureWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        let freshFailureCalls = await freshReader.callCount()
        check(freshFailureCalls == 1 && freshModel.readoutRefreshing, "The held failure read started exactly once")
        await freshReader.release()
        _ = await freshFailure.value
        check(!freshModel.readoutRefreshing && freshModel.readoutAttempt == .failed && freshModel.readoutAttemptFailed,
              "The held read completed as an explicit failed attempt")
        check(freshModel.readoutStatus(now: freshClock.now) == .current && freshModel.readoutNeedsRetry(now: freshClock.now) && freshModel.readout.snapshot == pluggedReading && freshModel.readout.lastSuccessfulAt == readoutStart && freshModel.liveState == liveStateBeforeFailure,
              "A failed refresh inside the current window keeps the sample/time and does not invent a charge state")
        let freshFailureLine = freshModel.readoutLine(now: freshClock.now)
        check(freshFailureLine.contains("Battery reading current") && freshFailureLine.contains("latest refresh failed") && freshFailureLine.contains("last successful refresh"),
              "The shared sentence states the failed latest refresh while the sample is current")
        print("Fresh failure line: \(freshFailureLine)")
        freshBar.update()
        check((freshBar.menuBarToolTip ?? "").contains("latest refresh failed") && (freshBar.menuBarDescription ?? "").contains("latest refresh failed") && freshBar.menuBarTitle.contains("72"),
              "The menu bar tooltip and accessibility description state the failure without changing the sample")
        let freshFailureMenu = freshBar.makeContextMenu()
        check(freshFailureMenu.items.contains { $0.action == #selector(StatusBarController.showSettings) },
              "Settings remains reachable from the status menu")
        check(freshFailureMenu.items.first { $0.action == #selector(StatusBarController.topUp) }?.isEnabled == (freshModel.menuTopUpBlocker == .none),
              "Top Up respects the shared menu policy")
        check(freshFailureMenu.items.first { $0.action == #selector(StatusBarController.toggleChargingAction) }?.isEnabled == (freshModel.menuChargingBlocker == .none),
              "Pause and resume respect the shared menu policy")
        let freshFailureItem = freshFailureMenu.items.first { $0.action == #selector(StatusBarController.retryBatteryReading) }
        check(freshFailureItem?.isEnabled == true && freshFailureItem?.title == "Retry Battery Reading",
              "The menu bar exposes Retry even though the retained sample is recent")
        // The Retry control is inserted after the hosting view was created; rebuild the key-view
        // loop so AppKit creates the focus proxy that represents the real SwiftUI button.
        freshWindow.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        freshWindow.recalculateKeyViewLoop()
        freshWindow.makeFirstResponder(freshHosting)
        spinMainRunLoop(0.3)
        guard let freshControl = hostedControl(in: freshHosting) else { preconditionFailure("the failure-state Retry control was not created") }
        let freshFailureImage = ImageRenderer(content: BatteryReadoutLine(model: freshModel).frame(width: 360)).nsImage
        check(freshFailureImage != nil, "The real offscreen popover renders the failure sentence and Retry")
        await freshReader.hold()
        clickHostedControl(freshControl, in: freshWindow)
        var freshRetryWaits = 0
        while await freshReader.callCount() < 2 && freshRetryWaits < 200 { freshRetryWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        spinMainRunLoop(0.2)
        let freshRetryCalls = await freshReader.callCount()
        check(freshRetryCalls == 2 && freshModel.manualRetryRequests == 1 && freshModel.readoutRefreshing,
              "One click on the failure-state Retry starts exactly one pending read")
        check(freshModel.readoutLine(now: freshClock.now).contains("latest refresh failed") && freshModel.readoutLine(now: freshClock.now).contains("refreshing now") && freshModel.readoutLine(now: freshClock.now).contains("last successful refresh"),
              "A pending retry keeps the failure and last successful time visible")
        freshBar.update()
        check((freshBar.menuBarToolTip ?? "").contains("latest refresh failed") && (freshBar.menuBarToolTip ?? "").contains("refreshing now"),
              "The menu bar describes the same pending retry")
        let freshHeldMenu = freshBar.makeContextMenu()
        let freshHeldItem = freshHeldMenu.items.first { $0.action == #selector(StatusBarController.retryBatteryReading) }
        check(freshHeldItem?.title == "Refreshing Battery Reading…" && freshHeldItem?.isEnabled == false,
              "The menu Retry item is disabled while the retry is pending")
        clickHostedControl(freshControl, in: freshWindow)
        let freshDuplicateCalls = await freshReader.callCount()
        check(freshModel.manualRetryRequests == 1 && freshDuplicateCalls == 2,
              "A duplicate click on the disabled Retry control starts no second read")
        await freshReader.release()
        var freshSuccessWaits = 0
        while freshModel.readoutRefreshing && freshSuccessWaits < 200 { freshSuccessWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        spinMainRunLoop(0.3)
        let freshSuccessCalls = await freshReader.callCount()
        check(freshSuccessCalls == 2 && !freshModel.readoutRefreshing && freshModel.readoutAttempt == .succeeded && !freshModel.readoutAttemptFailed,
              "The successful retry clears the failed attempt")
        check(freshModel.readout.snapshot == unpluggedReading && freshModel.readout.lastSuccessfulAt == readoutStart.addingTimeInterval(2) && freshModel.readoutStatus(now: freshClock.now) == .current && !freshModel.readoutNeedsRetry(now: freshClock.now),
              "The successful retry replaces the sample and restores current freshness")
        let freshSuccessLine = freshModel.readoutLine(now: freshClock.now)
        check(freshSuccessLine.contains("Battery reading current") && !freshSuccessLine.contains("latest refresh failed") && freshSuccessLine.contains("last successful refresh"),
              "The shared sentence clears the failure only after the successful retry")
        print("Fresh success line: \(freshSuccessLine)")
        freshBar.update()
        check((freshBar.menuBarToolTip ?? "").contains("Battery reading current") && !(freshBar.menuBarToolTip ?? "").contains("latest refresh failed") && freshBar.menuBarTitle.contains("71") && !freshBar.makeContextMenu().items.contains { $0.action == #selector(StatusBarController.retryBatteryReading) },
              "The menu bar converges on the successful retry and hides Retry")
        let (freshSuccessWindow, freshSuccessHosting) = hostedWindow(BatteryReadoutLine(model: freshModel).frame(width: 1000, height: 60), size: NSSize(width: 1000, height: 60))
        check(hostedControl(in: freshSuccessHosting) == nil, "The popover removes Retry after the success makes the readout current again")
        freshSuccessWindow.orderOut(nil)
        freshWindow.orderOut(nil)
        check(freshFake.calls.isEmpty, "The fresh failure checks perform no helper or CLI calls")
        print("Fresh failure provider calls: seed=0 failure=\(freshFailureCalls) retry=\(freshRetryCalls) duplicate=\(freshDuplicateCalls) success=\(freshSuccessCalls)")
        // Initial no-sample: both surfaces must say there is no successful refresh yet, without
        // claiming a failure that never happened, and still offer the read-only Retry.
        let emptyClock = FakeClock(readoutStart)
        let emptyReader = FixtureBatteryReader([pluggedReading])
        let emptyModel = BatteryModel(backend: FakeBackend(), store: StateStore(url: temp.appendingPathComponent("readout-empty.json")), startPolling: false, batteryReader: { await emptyReader.next() }, now: { emptyClock.now }, monotonicNow: { emptyClock.now.timeIntervalSinceReferenceDate })
        emptyModel.showReadoutForChecks()
        let emptyBar = StatusBarController(model: emptyModel)
        emptyBar.update()
        check(emptyModel.readoutAttempt == .none && emptyModel.readoutStatus(now: emptyClock.now) == .unavailable && emptyModel.readoutNeedsRetry(now: emptyClock.now),
              "An initial no-sample readout needs a retry and has no attempt outcome")
        let emptyLine = emptyModel.readoutLine(now: emptyClock.now)
        check(emptyLine.contains("Battery reading unavailable") && emptyLine.contains("no successful refresh yet") && !emptyLine.contains("latest refresh failed"),
              "The initial sentence says no successful refresh without inventing a failure")
        check((emptyBar.menuBarToolTip ?? "").contains("Battery reading unavailable") && (emptyBar.menuBarToolTip ?? "").contains("no successful refresh yet") && !(emptyBar.menuBarToolTip ?? "").contains("latest refresh failed"),
              "The menu bar starts honestly with no sample and no fabricated failure")
        let emptyMenu = emptyBar.makeContextMenu()
        check(emptyMenu.items.first { $0.action == #selector(StatusBarController.retryBatteryReading) }?.isEnabled == true,
              "The menu bar offers Retry when there is no sample yet")
        let (emptyWindow, emptyHosting) = hostedWindow(BatteryReadoutLine(model: emptyModel).frame(width: 1000, height: 60), size: NSSize(width: 1000, height: 60))
        check(hostedControl(in: emptyHosting) != nil && ImageRenderer(content: BatteryReadoutLine(model: emptyModel).frame(width: 360)).nsImage != nil,
              "The real offscreen popover shows Retry when there is no sample yet")
        emptyWindow.orderOut(nil)
        // Initial unavailable read, then a real 0% and 72%: the visible percentage is driven
        // by the existing availability/last-success state, never by `percent == 0`. The Retry
        // click goes through the real offscreen SwiftUI control, and the menu status item is
        // the same controller the user sees. A later failed read must retain 72%.
        let percentClock = FakeClock(readoutStart)
        let zeroReading = BatterySnapshot.parse(["CurrentCapacity": 0, "ExternalConnected": false, "AppleRawExternalConnected": false, "IsCharging": false, "Amperage": NSNumber(value: Int64(-500)), "Voltage": 12000])
        let seventyTwoReading = BatterySnapshot.parse(["CurrentCapacity": 72, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": true, "Amperage": NSNumber(value: Int64(1000)), "Voltage": 12000])
        let percentReader = FixtureBatteryReader([BatterySnapshot(), zeroReading, seventyTwoReading, BatterySnapshot()])
        let percentFake = FakeBackend()
        let percentModel = BatteryModel(backend: percentFake, store: StateStore(url: temp.appendingPathComponent("readout-percent-placeholder.json")), startPolling: false, batteryReader: { await percentReader.next() }, now: { percentClock.now }, monotonicNow: { percentClock.now.timeIntervalSinceReferenceDate })
        percentModel.showReadoutForChecks()
        percentModel.state.preferences.iconStyle = "battery"
        // The percentage always stays beside the main icon with separate items on; exercise that layout.
        percentModel.state.preferences.separateMenuItems = true
        // Keep the full-popover layout render free of the flow/activity widgets, whose existing
        // onAppear refresh would add helper traffic unrelated to this presentation change.
        percentModel.state.preferences.popoverWidgets = ["status"]
        let percentBar = StatusBarController(model: percentModel)
        percentBar.update()
        standardPopoverSize = PopoverLayout.preferredSize
        narrowPopoverSize = PopoverLayout.size(on: CGSize(width: 344, height: 500))
        @MainActor func headerLayout() -> (size: NSSize, image: NSImage?) {
            let (window, hosting) = hostedWindow(PopoverHeader(model: percentModel, showMain: {}), size: NSSize(width: standardPopoverSize.width, height: 60))
            hosting.layoutSubtreeIfNeeded()
            let size = hosting.fittingSize
            let renderer = ImageRenderer(content: PopoverHeader(model: percentModel, showMain: {}).frame(width: standardPopoverSize.width))
            renderer.scale = 1
            let image = renderer.nsImage
            window.orderOut(nil)
            return (size, image)
        }
        let coldHeader = PopoverHeader(model: percentModel, showMain: {})
        let coldHeaderLayout = headerLayout()
        check(!percentModel.readout.hasSuccessfulSample && percentModel.readoutAttempt == .none && percentModel.readoutStatus(now: percentClock.now) == .unavailable,
              "The percentage fixture starts with no successful sample and no attempt")
        check(coldHeader.percentageText == BatteryReadoutCopy.noReadingPercentage && coldHeader.percentageAccessibility == "Battery percentage not read yet",
              "The popover header shows an explicit no-reading placeholder before any sample")
        check(percentBar.menuBarTitle.contains(BatteryReadoutCopy.noReadingPercentage) && !percentBar.menuBarTitle.contains("0%") && (percentBar.menuBarDescription ?? "").contains("Battery percentage not read yet"),
              "The menu bar percentage text and accessibility description are honest before any sample")
        let unavailableGlyph = StatusIcon.batteryImage(percent: 0, charging: false, available: false, description: "no reading", template: true)
        let realZeroGlyph = StatusIcon.batteryImage(percent: 0, charging: false, available: true, description: "0%", template: true)
        check(StatusIcon.batterySymbol(percent: 0, charging: false) == "battery.0percent" && unavailableGlyph != nil && unavailableGlyph?.size == realZeroGlyph?.size,
              "The unavailable battery glyph has the same canvas as a real 0% battery glyph")
        let coldHeaderHeight = coldHeaderLayout.size.height
        check(coldHeaderLayout.image?.size.width == standardPopoverSize.width && coldHeaderLayout.size.width <= standardPopoverSize.width,
              "The real offscreen popover header renders the placeholder without clipping")
        let coldCallCount = await percentReader.callCount()
        check(coldCallCount == 0, "Rendering the placeholder does not call the battery provider")
        // The first cold read itself is unavailable: the placeholder stays and the existing
        // failure wording appears; no successful 0% is invented.
        _ = await percentModel.refreshBatteryReadout(allowReuse: false)
        let coldFailureCalls = await percentReader.callCount()
        percentBar.update()
        check(coldFailureCalls == 1 && percentModel.readoutAttemptFailed && !percentModel.readout.hasSuccessfulSample && percentModel.readoutStatus(now: percentClock.now) == .unavailable,
              "A cold unavailable read records a failure without inventing a successful 0%")
        check(PopoverHeader(model: percentModel, showMain: {}).percentageText == BatteryReadoutCopy.noReadingPercentage && percentBar.menuBarTitle.contains(BatteryReadoutCopy.noReadingPercentage) && percentModel.readoutLine(now: percentClock.now).contains("no successful refresh yet"),
              "The placeholder survives an unavailable cold read on both surfaces")
        // The actual popover Retry control returns an available 0%.
        let (percentWindow, percentHosting) = hostedWindow(BatteryReadoutLine(model: percentModel).frame(width: 1000, height: 60), size: NSSize(width: 1000, height: 60))
        guard let percentRetry = hostedControl(in: percentHosting) else { preconditionFailure("The popover Retry control must exist after the cold failure") }
        clickHostedControl(percentRetry, in: percentWindow)
        for _ in 0..<200 where percentModel.readoutRefreshing || !percentModel.readout.hasSuccessfulSample { try? await Task.sleep(nanoseconds: 5_000_000) }
        let zeroCalls = await percentReader.callCount()
        percentBar.update()
        let zeroHeader = PopoverHeader(model: percentModel, showMain: {})
        check(zeroCalls == 2 && percentModel.readout.hasSuccessfulSample && percentModel.readout.snapshot.percent == 0 && percentModel.readoutStatus(now: percentClock.now) == .current,
              "The real popover Retry yields an available 0% reading")
        check(zeroHeader.percentageText == "0%" && zeroHeader.percentageAccessibility == "0 percent" && percentBar.menuBarTitle.contains("0%") && !percentBar.menuBarTitle.contains(BatteryReadoutCopy.noReadingPercentage),
              "A real 0% is rendered as 0% on both surfaces, not as the no-reading placeholder")
        let zeroHeaderLayout = headerLayout()
        check(zeroHeaderLayout.image != nil && abs(zeroHeaderLayout.size.height - coldHeaderHeight) < 0.5,
              "The header does not jump in height when the first real 0% arrives")
        percentWindow.orderOut(nil)
        // The next successful read is 72%; both surfaces follow it.
        _ = await percentModel.refreshBatteryReadout(allowReuse: false)
        let seventyTwoCalls = await percentReader.callCount()
        percentBar.update()
        let seventyTwoHeader = PopoverHeader(model: percentModel, showMain: {})
        let seventyTwoLayout = headerLayout()
        check(seventyTwoCalls == 3 && percentModel.readout.snapshot.percent == 72 && percentModel.readoutStatus(now: percentClock.now) == .current,
              "The next successful read is 72%")
        check(seventyTwoHeader.percentageText == "72%" && percentBar.menuBarTitle.contains("72%") && (percentBar.menuBarDescription ?? "").contains("72 percent"),
              "Both surfaces show 72% after the next successful read")
        check(seventyTwoLayout.image != nil && abs(seventyTwoLayout.size.height - coldHeaderHeight) < 0.5,
              "The header keeps its height at 72%")
        // A wake event must keep the last known 72% and use the existing delayed wording.
        percentModel.noteReadoutEvent(.wake, at: percentClock.now)
        percentClock.advance(2)
        percentBar.update()
        let wakeHeader = PopoverHeader(model: percentModel, showMain: {})
        let wakePercentLine = percentModel.readoutLine(now: percentClock.now)
        check(wakeHeader.percentageText == "72%" && percentBar.menuBarTitle.contains("72%") && wakePercentLine.contains("after wake") && !wakePercentLine.contains("no successful refresh yet"),
              "A wake event keeps the last known 72% with the existing delayed label")
        // A later failed read retains the last known 72% and adds the existing failure label.
        percentClock.advance(60)
        _ = await percentModel.refreshBatteryReadout(allowReuse: false)
        let failedPercentCalls = await percentReader.callCount()
        percentBar.update()
        let failedHeader = PopoverHeader(model: percentModel, showMain: {})
        let failedHeaderLayout = headerLayout()
        let failedPercentLine = percentModel.readoutLine(now: percentClock.now)
        check(failedPercentCalls == 4 && percentModel.readoutAttemptFailed && percentModel.readout.snapshot.percent == 72 && percentModel.readout.hasSuccessfulSample,
              "A later unavailable read retains the last successful 72%")
        check(failedHeader.percentageText == "72%" && percentBar.menuBarTitle.contains("72%") && !percentBar.menuBarTitle.contains(BatteryReadoutCopy.noReadingPercentage),
              "Both surfaces keep the last known 72% after the failed read")
        check(failedPercentLine.contains("latest refresh failed") && (percentBar.menuBarToolTip ?? "").contains("latest refresh failed") && (percentBar.menuBarDescription ?? "").contains("latest refresh failed"),
              "The retained 72% carries the existing stale/failure label on both surfaces")
        check(failedHeaderLayout.image != nil && abs(failedHeaderLayout.size.height - coldHeaderHeight) < 0.5,
              "The header does not jump or clip when the failed read retains 72%")
        let (percentPopoverWindow, percentPopoverHosting) = hostedWindow(PopoverRoot(model: percentModel), size: standardPopoverSize)
        percentPopoverHosting.layoutSubtreeIfNeeded()
        let percentPopoverFit = percentPopoverHosting.fittingSize
        let percentPopoverRenderer = ImageRenderer(content: PopoverRoot(model: percentModel))
        percentPopoverRenderer.scale = 1
        let percentPopoverImage = percentPopoverRenderer.nsImage
        check(percentPopoverImage?.size == standardPopoverSize && percentPopoverFit == standardPopoverSize,
              "The full offscreen popover renders at its default size")
        percentPopoverWindow.orderOut(nil)
        let finalPercentCalls = await percentReader.callCount()
        check(finalPercentCalls == failedPercentCalls && finalPercentCalls == 4,
              "Rendering the full popover adds no battery-provider calls")
        check(percentFake.calls.isEmpty, "The percentage placeholder checks perform no helper or CLI calls")
        print("Percentage placeholder provider calls: cold=\(coldCallCount) failure=\(coldFailureCalls) zero=\(zeroCalls) seventyTwo=\(seventyTwoCalls) failed=\(failedPercentCalls)")
    }
}
#endif
