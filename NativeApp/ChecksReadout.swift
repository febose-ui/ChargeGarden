#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runReadoutFreshnessChecks() async throws {
        // Battery-readout freshness fixtures: current, delayed/stale, unavailable and recovered
        // readings are evaluated entirely from deterministic snapshots and timestamps.
        readoutStart = date("2026-12-01T12:00:00Z")
        pluggedReading = BatterySnapshot.parse(["CurrentCapacity": 72, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": true, "Amperage": NSNumber(value: Int64(1000)), "Voltage": 12000, "AdapterDetails": ["Watts": 35]])
        unpluggedReading = BatterySnapshot.parse(["CurrentCapacity": 71, "ExternalConnected": false, "AppleRawExternalConnected": false, "IsCharging": false, "Amperage": NSNumber(value: Int64(-1000)), "Voltage": 12000])
        freshness = BatteryReadout()
        check(freshness.status(now: readoutStart, expectedInterval: 10) == .unavailable, "A readout with no successful refresh is unavailable")
        freshness.record(pluggedReading, at: readoutStart)
        check(freshness.status(now: readoutStart.addingTimeInterval(14), expectedInterval: 10) == .current && freshness.snapshot == pluggedReading && freshness.lastSuccessfulAt == readoutStart,
              "A fresh fixture reading is current and keeps its success time")
        check(freshness.status(now: readoutStart.addingTimeInterval(16), expectedInterval: 10) == .delayed, "An aging fixture reading becomes delayed")
        check(freshness.status(now: readoutStart.addingTimeInterval(120), expectedInterval: 10) == .delayed && freshness.status(now: readoutStart.addingTimeInterval(121), expectedInterval: 10) == .unavailable,
              "A stale fixture reading eventually becomes unavailable")
        var pendingPower = freshness
        pendingPower.note(.powerSource, at: readoutStart.addingTimeInterval(20))
        check(pendingPower.status(now: readoutStart.addingTimeInterval(21), expectedInterval: 10) == .delayed && pendingPower.eventAwaitingRefresh?.kind == .powerSource,
              "An unplug/replug notification makes the pre-event reading delayed")
        check(pendingPower.status(now: readoutStart.addingTimeInterval(41), expectedInterval: 10) == .unavailable,
              "A power transition with no post-event reading becomes unavailable")
        pendingPower.record(unpluggedReading, at: readoutStart.addingTimeInterval(22))
        check(pendingPower.status(now: readoutStart.addingTimeInterval(23), expectedInterval: 10) == .current && pendingPower.snapshot == unpluggedReading && pendingPower.eventAwaitingRefresh == nil,
              "A post-event fixture recovers the readout without inventing a power state")
        var wakeReadout = freshness
        wakeReadout.note(.wake, at: readoutStart.addingTimeInterval(5))
        let wakeStatus = wakeReadout.status(now: readoutStart.addingTimeInterval(6), expectedInterval: 10)
        let wakeLine = BatteryReadout.line(status: wakeStatus, lastSuccessfulAt: wakeReadout.lastSuccessfulAt, event: wakeReadout.eventAwaitingRefresh)
        check(wakeStatus == .delayed && wakeLine.contains("Battery reading delayed after wake") && wakeLine.contains("last successful refresh"),
              "Wake uses the same freshness wording shown by the menu bar and popover")
        var failedReadout = freshness
        failedReadout.record(BatterySnapshot(), at: readoutStart.addingTimeInterval(16))
        check(failedReadout.snapshot == pluggedReading && !failedReadout.lastAttemptAvailable && failedReadout.status(now: readoutStart.addingTimeInterval(17), expectedInterval: 10) == .delayed,
              "A failed read preserves the last good fixture instead of showing zeros as live")
        var recoveredReadout = BatteryReadout()
        recoveredReadout.record(BatterySnapshot(), at: readoutStart)
        recoveredReadout.record(pluggedReading, at: readoutStart.addingTimeInterval(1))
        check(recoveredReadout.status(now: readoutStart.addingTimeInterval(2), expectedInterval: 10) == .current,
              "An unavailable fixture recovers to current on the next successful reading")
        var floatingReading = pluggedReading; floatingReading.charging = false; floatingReading.watts = 0
        var weakAdapterReading = floatingReading; weakAdapterReading.watts = -1
        check(weakAdapterReading.menuFingerprint != floatingReading.menuFingerprint,
              "The menu fingerprint includes the watt sign that can change the live power state")
        check(StatusIcon.badge(heat: true, topUp: false, calibrating: false, freshness: .current) == "thermometer.medium" && StatusIcon.badge(heat: true, topUp: false, calibrating: false, freshness: .delayed) == BatteryReadoutStatus.delayed.symbol && StatusIcon.badge(heat: false, topUp: true, calibrating: false, freshness: .unavailable) == BatteryReadoutStatus.unavailable.symbol,
              "Freshness badges share one priority rule in the menu bar and popover")
        let retryReader = FixtureBatteryReader([unpluggedReading])
        let retryFake = FakeBackend()
        let retryModel = BatteryModel(backend: retryFake, store: StateStore(url: temp.appendingPathComponent("readout-retry.json")), startPolling: false, batteryReader: { await retryReader.next() })
        check(retryModel.readoutStatus() == .unavailable, "Safe-retry fixture starts unavailable")
        let retryResult = await retryModel.retryBatteryRead()
        check(retryResult == unpluggedReading && retryModel.battery == unpluggedReading && retryModel.readout.snapshot == unpluggedReading && retryModel.readoutStatus() == .current,
              "Safe retry republishes one recovered fixture to the shared menu/popover readout")
        check(retryModel.readoutRevision == 0, "Hidden readout retries do not republish SwiftUI windows")
        check(retryFake.calls.isEmpty, "Safe retry performs no helper or CLI calls")
        // Both surfaces while one provider read is held past the freshness window: the menu bar
        // and popover keep rendering the last honest values, overlapping triggers share that one
        // call, a failed read keeps the last sample/time, and a later retry updates both.
        let heldReader = HeldBatteryReader([BatterySnapshot(), unpluggedReading])
        let heldFake = FakeBackend()
        let heldModel = BatteryModel(backend: heldFake, store: StateStore(url: temp.appendingPathComponent("readout-held.json")), startPolling: false, batteryReader: { await heldReader.next() })
        let staleAt = Date().addingTimeInterval(-120)
        heldModel.recordBatterySnapshot(pluggedReading, at: staleAt, monotonic: heldModel.monotonicNow() - 120)
        check(heldModel.readoutStatus() == .delayed && heldModel.readout.snapshot == pluggedReading && heldModel.readout.lastSuccessfulAt == staleAt,
              "Held-read fixture starts with one aged successful sample")
        let menuBar = StatusBarController(model: heldModel)
        @MainActor func popoverImage() -> NSImage? {
            let renderer = ImageRenderer(content: BatteryReadoutLine(model: heldModel).frame(width: 320))
            renderer.scale = 1
            return renderer.nsImage
        }
        menuBar.update()
        check(popoverImage() != nil && (menuBar.menuBarToolTip ?? "").contains("Battery reading delayed") && menuBar.menuBarTitle.contains("72") && (menuBar.menuBarDescription ?? "").contains("battery reading delayed"),
              "Both surfaces render the aged sample before the held read")
        let seedCalls = await heldReader.callCount()
        check(seedCalls == 0, "The held fixture starts with no provider call")
        let heldRetry = Task { await heldModel.retryBatteryRead() }
        var waits = 0
        while await heldReader.callCount() < 1 && waits < 200 { waits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        let firstCalls = await heldReader.callCount()
        check(firstCalls == 1, "The held provider read started exactly once")
        let menuTrigger = Task { await heldModel.refreshBatteryReadout() }
        let popoverTrigger = Task { await heldModel.retryBatteryRead() }
        for _ in 0..<20 { await Task.yield() }
        let overlappedCalls = await heldReader.callCount()
        check(overlappedCalls == 1, "Overlapping menu bar and popover triggers share one held provider call")
        check(heldModel.readoutStatus() == .delayed && heldModel.readout.snapshot == pluggedReading && heldModel.readout.lastSuccessfulAt == staleAt,
              "A held read keeps the last sample and success time")
        menuBar.update()
        check(popoverImage() != nil && (menuBar.menuBarToolTip ?? "").contains("Battery reading delayed"),
              "Both surfaces still render while the provider read is held")
        await heldReader.release()
        let failedReading = await heldRetry.value
        _ = await menuTrigger.value
        _ = await popoverTrigger.value
        let callsAfterFailure = await heldReader.callCount()
        check(failedReading == BatterySnapshot() && !failedReading.available, "The held read completes as an unavailable fixture")
        check(callsAfterFailure == 1, "Three overlapping triggers still used one provider call")
        check(heldModel.readout.snapshot == pluggedReading && heldModel.readout.lastSuccessfulAt == staleAt && !heldModel.readout.lastAttemptAvailable,
              "A failed read keeps the last sample and success time")
        check(heldModel.readoutStatus() == .delayed, "The retained sample is still described as delayed after a failed read")
        menuBar.update()
        check((menuBar.menuBarToolTip ?? "").contains("Battery reading delayed") && (menuBar.menuBarToolTip ?? "").contains("last successful refresh"),
              "The menu bar keeps showing the retained sample's age after failure")
        check(popoverImage() != nil, "The popover still renders after a failed read")
        let successResult = await heldModel.retryBatteryRead()
        let callsAfterSuccess = await heldReader.callCount()
        check(callsAfterSuccess == 2 && successResult == unpluggedReading, "The successful retry used one new provider call")
        check(heldModel.readout.snapshot == unpluggedReading && heldModel.readoutStatus() == .current,
              "The successful retry replaces the last sample and restores current freshness")
        menuBar.update()
        check((menuBar.menuBarToolTip ?? "").contains("Battery reading current") && (menuBar.menuBarDescription ?? "").contains("battery reading current") && menuBar.menuBarTitle.contains("71"),
              "The menu bar updates from the successful retry")
        check(popoverImage() != nil && heldModel.readoutLine().contains("Battery reading current"),
              "The popover updates from the same successful retry")
        check(heldFake.calls.isEmpty, "Held readout retries perform no helper or CLI calls")
        print("Battery readout provider calls: seed=\(seedCalls) held=\(firstCalls) overlapped=\(overlappedCalls) afterFailure=\(callsAfterFailure) afterSuccess=\(callsAfterSuccess)")
        // Ordering: an AC read is held while wake and unplug events arrive, then the old read and
        // one follow-up fresh read are released in that order. The old read began before both
        // events and completes after them, so it must stay delayed instead of clearing the unplug
        // event, and both surfaces must remain delayed until the follow-up reading lands.
        let orderClock = FakeClock(readoutStart)
        let orderReader = HeldBatteryReader([pluggedReading, unpluggedReading])
        let orderFake = FakeBackend()
        let orderModel = BatteryModel(backend: orderFake, store: StateStore(url: temp.appendingPathComponent("readout-order.json")), startPolling: false, batteryReader: { await orderReader.next() }, now: { orderClock.now }, monotonicNow: { orderClock.now.timeIntervalSinceReferenceDate })
        orderModel.recordBatterySnapshot(pluggedReading, at: readoutStart.addingTimeInterval(-120), monotonic: orderModel.monotonicNow() - 120)
        let orderBar = StatusBarController(model: orderModel)
        @MainActor func orderPopoverImage() -> NSImage? {
            let renderer = ImageRenderer(content: BatteryReadoutLine(model: orderModel).frame(width: 320))
            renderer.scale = 1
            return renderer.nsImage
        }
        let olderRead = Task { await orderModel.refreshBatteryReadout(background: false) }
        var orderWaits = 0
        while await orderReader.callCount() < 1 && orderWaits < 200 { orderWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        let heldAcCalls = await orderReader.callCount()
        check(heldAcCalls == 1, "The AC read is held before any transition")
        orderClock.advance(1)
        orderModel.noteReadoutEvent(.wake)
        let wakeRefresh = Task { await orderModel.refreshBatteryReadout() }
        orderClock.advance(1)
        orderModel.noteReadoutEvent(.powerSource)
        let unplugRetry = Task { await orderModel.retryBatteryRead() }
        for _ in 0..<20 { await Task.yield() }
        let overlappedOrderCalls = await orderReader.callCount()
        check(overlappedOrderCalls == 1, "Wake and unplug overlap the held AC read without starting another provider call")
        check(orderModel.readoutStatus(now: orderClock.now) == .delayed && orderModel.readout.eventAwaitingRefresh?.kind == .powerSource,
              "The held AC read is delayed while the newer unplug event is unresolved")
        orderBar.update()
        check((orderBar.menuBarToolTip ?? "").contains("Battery reading delayed") && !(orderBar.menuBarToolTip ?? "").contains("Battery reading current"),
              "The menu bar keeps the held pre-transition read delayed")
        check(orderPopoverImage() != nil && orderModel.readoutLine(now: orderClock.now).contains("Battery reading delayed"),
              "The popover shows the same delayed readout while the AC read is held")
        await orderReader.releaseNext()
        var followWaits = 0
        while await orderReader.callCount() < 2 && followWaits < 200 { followWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        let followUpCalls = await orderReader.callCount()
        check(followUpCalls == 2, "Releasing the older read starts exactly one fresh follow-up provider call")
        check(orderModel.readout.lastSuccessfulAt == readoutStart,
              "The older AC read is dated when it began, not when it completed after the events")
        check(orderModel.readoutStatus(now: orderClock.now) == .delayed && orderModel.readout.eventAwaitingRefresh?.kind == .powerSource,
              "The completed pre-transition read does not clear the newer unplug event")
        orderBar.update()
        check((orderBar.menuBarToolTip ?? "").contains("Battery reading delayed") && !(orderBar.menuBarToolTip ?? "").contains("Battery reading current"),
              "The menu bar never shows the stale AC sample as current")
        check(orderPopoverImage() != nil && orderModel.readoutLine(now: orderClock.now).contains("Battery reading delayed"),
              "The popover never shows the stale AC sample as current")
        await orderReader.release()
        _ = await olderRead.value
        _ = await wakeRefresh.value
        _ = await unplugRetry.value
        let orderCalls = await orderReader.callCount()
        check(orderCalls == 2, "Overlapping wake and unplug events scheduled only the one necessary follow-up read")
        check(orderModel.readout.snapshot == unpluggedReading && orderModel.readoutStatus(now: orderClock.now) == .current && orderModel.readout.eventAwaitingRefresh == nil,
              "The post-transition reading makes the shared readout current")
        orderBar.update()
        check((orderBar.menuBarToolTip ?? "").contains("Battery reading current") && orderBar.menuBarTitle.contains("71"),
              "The menu bar converges on the post-transition reading")
        check(orderPopoverImage() != nil && orderModel.readoutLine(now: orderClock.now).contains("Battery reading current"),
              "The popover converges on the same post-transition reading")
        check(orderFake.calls.isEmpty, "The readout-ordering check performs no helper or CLI calls")
        print("Battery readout ordering provider calls: held=\(heldAcCalls) overlapped=\(overlappedOrderCalls) followUp=\(orderCalls) total=\(orderCalls)")
        // Actual control path: host the real BatteryReadoutLine in a disposable offscreen window
        // and click its Retry button with synthetic mouse events. The fake reader holds the manual
        // read so the same control must become a disabled "Refreshing…" button, swallow a duplicate
        // click, then restore Retry with the last good value/time after failure. The AppKit context
        // menu item is inspected and invoked through its real target/action as well.
        let clickClock = FakeClock(readoutStart)
        let clickReader = HeldBatteryReader([BatterySnapshot(), BatterySnapshot(), unpluggedReading])
        let clickFake = FakeBackend()
        let clickModel = BatteryModel(backend: clickFake, store: StateStore(url: temp.appendingPathComponent("readout-click.json")), startPolling: false, batteryReader: { await clickReader.next() }, now: { clickClock.now }, monotonicNow: { clickClock.now.timeIntervalSinceReferenceDate })
        clickModel.showReadoutForChecks()
        let clickStaleAt = readoutStart.addingTimeInterval(-120)
        clickModel.recordBatterySnapshot(pluggedReading, at: clickStaleAt, monotonic: clickStaleAt.timeIntervalSinceReferenceDate)
        check(clickModel.readoutStatus(now: clickClock.now) == .delayed && clickModel.readout.snapshot == pluggedReading && clickModel.readout.lastSuccessfulAt == clickStaleAt,
              "The hosted Retry fixture starts delayed with one last good sample")
        let clickBar = StatusBarController(model: clickModel)
        clickBar.update()
        check((clickBar.menuBarToolTip ?? "").contains("Battery reading delayed") && (clickBar.menuBarToolTip ?? "").contains("last successful refresh") && !(clickBar.menuBarToolTip ?? "").contains("refreshing now"),
              "The menu bar starts with Retry available and no pending read")
        check(BatteryReadoutCopy.buttonTitle(refreshing: false) == "Retry" && BatteryReadoutCopy.accessibilityLabel(refreshing: false) == "Retry battery reading" && BatteryReadoutCopy.buttonTitle(refreshing: true) == "Refreshing…" && BatteryReadoutCopy.accessibilityLabel(refreshing: true) == "Refreshing battery reading" && BatteryReadoutCopy.accessibilityHint(refreshing: true).contains("Retry will be available again") && BatteryReadoutCopy.menuTitle(refreshing: true) == "Refreshing Battery Reading…",
              "Retry and Refreshing share one accessible copy across the popover and menu")
        let (clickWindow, clickHosting) = hostedWindow(BatteryReadoutLine(model: clickModel).frame(width: 1000, height: 60), size: NSSize(width: 1000, height: 60))
        guard let clickControl = hostedControl(in: clickHosting) else { preconditionFailure("the hosted Retry control was not created") }
        check(clickModel.manualRetryRequests == 0 && !clickModel.readoutRefreshing, "The hosted Retry control starts idle")
        clickHostedControl(clickControl, in: clickWindow)
        var clickWaits = 0
        while await clickReader.callCount() < 1 && clickWaits < 200 { clickWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        spinMainRunLoop(0.2)
        let firstClickCalls = await clickReader.callCount()
        check(firstClickCalls == 1 && clickModel.manualRetryRequests == 1 && clickModel.readoutRefreshing,
              "The actual Retry control started exactly one pending provider read")
        check(clickModel.readoutLine(now: clickClock.now).contains("refreshing now") && clickModel.readoutLine(now: clickClock.now).contains("last successful refresh"),
              "The popover line says the read is refreshing and keeps the last good time")
        clickBar.update()
        check((clickBar.menuBarToolTip ?? "").contains("refreshing now") && (clickBar.menuBarToolTip ?? "").contains("last successful refresh"),
              "The menu tooltip says the same read is refreshing and keeps the last good time")
        check((clickBar.menuBarDescription ?? "").contains("refreshing"), "The menu bar accessibility description says the read is refreshing")
        let heldMenu = clickBar.makeContextMenu()
        let heldRetryItem = heldMenu.items.first { $0.action == #selector(StatusBarController.retryBatteryReading) }
        check(heldRetryItem?.title == "Refreshing Battery Reading…" && heldRetryItem?.isEnabled == false && heldRetryItem?.target === clickBar && heldRetryItem?.toolTip?.contains("Retry will be available again") == true,
              "The AppKit menu item is disabled and says the read is refreshing")
        let heldClickImage = ImageRenderer(content: BatteryReadoutLine(model: clickModel).frame(width: 360)).nsImage
        check(heldClickImage != nil && (clickBar.menuBarToolTip ?? "").contains("refreshing now"),
              "Both surfaces render while the clicked read is held")
        clickHostedControl(clickControl, in: clickWindow)
        let duplicateCalls = await clickReader.callCount()
        check(clickModel.manualRetryRequests == 1 && duplicateCalls == 1 && clickModel.readoutRefreshing,
              "A duplicate click on the disabled Retry control did not register or start another read")
        await clickReader.release()
        var failureWaits = 0
        while clickModel.readoutRefreshing && failureWaits < 200 { failureWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        spinMainRunLoop(0.2)
        check(!clickModel.readoutRefreshing && !clickModel.readout.lastAttemptAvailable, "The clicked held read completed as a failed attempt")
        check(clickModel.readout.snapshot == pluggedReading && clickModel.readout.lastSuccessfulAt == clickStaleAt && clickModel.readoutStatus(now: clickClock.now) == .delayed,
              "The failed read keeps the last good value and success time")
        check(clickModel.readoutLine(now: clickClock.now).contains("Battery reading delayed") && clickModel.readoutLine(now: clickClock.now).contains("last successful refresh") && !clickModel.readoutLine(now: clickClock.now).contains("refreshing now"),
              "The popover line restores Retry wording without hiding the last good time")
        clickBar.update()
        check((clickBar.menuBarToolTip ?? "").contains("Battery reading delayed") && (clickBar.menuBarToolTip ?? "").contains("last successful refresh") && !(clickBar.menuBarToolTip ?? "").contains("refreshing now"),
              "The menu tooltip restores Retry wording and keeps the last good time")
        let failureMenu = clickBar.makeContextMenu()
        let failureRetryItem = failureMenu.items.first { $0.action == #selector(StatusBarController.retryBatteryReading) }
        check(failureRetryItem?.title == "Retry Battery Reading" && failureRetryItem?.isEnabled == true && failureRetryItem?.toolTip?.contains("Read the battery again only") == true,
              "The AppKit menu item is enabled as Retry again after failure")
        await clickReader.hold()
        clickHostedControl(clickControl, in: clickWindow)
        var restoredWaits = 0
        while await clickReader.callCount() < 2 && restoredWaits < 200 { restoredWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        spinMainRunLoop(0.2)
        let restoredCalls = await clickReader.callCount()
        check(restoredCalls == 2 && clickModel.manualRetryRequests == 2 && clickModel.readoutRefreshing,
              "The restored Retry control started one new read after the failure")
        let secondHeldMenu = clickBar.makeContextMenu()
        check(secondHeldMenu.items.first { $0.action == #selector(StatusBarController.retryBatteryReading) }?.isEnabled == false,
              "The menu item is disabled again while the restored read is pending")
        await clickReader.release()
        var secondFailureWaits = 0
        while clickModel.readoutRefreshing && secondFailureWaits < 200 { secondFailureWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        spinMainRunLoop(0.2)
        check(!clickModel.readoutRefreshing && clickModel.readout.snapshot == pluggedReading && clickModel.readout.lastSuccessfulAt == clickStaleAt,
              "A second failed read still keeps the last good value and success time")
        await clickReader.hold()
        let actionMenu = clickBar.makeContextMenu()
        guard let actionRetryItem = actionMenu.items.first(where: { $0.action == #selector(StatusBarController.retryBatteryReading) }), let action = actionRetryItem.action else {
            preconditionFailure("the AppKit Retry item was not restored after failure")
        }
        check(actionRetryItem.isEnabled && NSApplication.shared.sendAction(action, to: actionRetryItem.target, from: actionRetryItem),
              "The AppKit Retry item invokes its real target/action")
        var actionWaits = 0
        while await clickReader.callCount() < 3 && actionWaits < 200 { actionWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        spinMainRunLoop(0.2)
        let actionCalls = await clickReader.callCount()
        check(actionCalls == 3 && clickModel.manualRetryRequests == 3 && clickModel.readoutRefreshing,
              "The AppKit Retry action started exactly one pending read")
        let actionHeldMenu = clickBar.makeContextMenu()
        check(actionHeldMenu.items.first { $0.action == #selector(StatusBarController.retryBatteryReading) }?.title == "Refreshing Battery Reading…",
              "The menu item describes the action-started read as refreshing")
        await clickReader.release()
        var successWaits = 0
        while clickModel.readoutRefreshing && successWaits < 200 { successWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        spinMainRunLoop(0.2)
        check(clickModel.readout.snapshot == unpluggedReading && clickModel.readoutStatus(now: clickClock.now) == .current && clickModel.readout.lastSuccessfulAt == readoutStart,
              "The successful retry replaces the sample and restores current freshness")
        clickBar.update()
        check((clickBar.menuBarToolTip ?? "").contains("Battery reading current") && !(clickBar.menuBarToolTip ?? "").contains("refreshing now"),
              "The menu tooltip converges on the successful retry")
        check(!clickBar.makeContextMenu().items.contains { $0.action == #selector(StatusBarController.retryBatteryReading) },
              "The menu Retry item is hidden once the reading is current")
        check(clickFake.calls.isEmpty, "The hosted-control and menu checks perform no helper or CLI calls")
        print("Retry control provider calls: firstClick=\(firstClickCalls) duplicate=\(duplicateCalls) restored=\(restoredCalls) menuAction=\(actionCalls) total=\(actionCalls)")
        // Last-attempt outcome is separate from sample age. A failure inside the current window
        // must be explicit, keep the last good value/time, and clear only on a newer success.
        var attemptReadout = BatteryReadout()
        check(attemptReadout.lastAttempt == .none && !attemptReadout.lastAttemptFailed && attemptReadout.needsRetry(now: readoutStart, expectedInterval: 10),
              "A readout with no attempt and no sample needs a retry")
        attemptReadout.record(pluggedReading, at: readoutStart)
        check(attemptReadout.lastAttempt == .succeeded && !attemptReadout.lastAttemptFailed && !attemptReadout.needsRetry(now: readoutStart.addingTimeInterval(2), expectedInterval: 10),
              "A successful seed is current and needs no retry")
        attemptReadout.record(BatterySnapshot(), at: readoutStart.addingTimeInterval(2))
        check(attemptReadout.lastAttempt == .failed && attemptReadout.lastAttemptFailed && attemptReadout.snapshot == pluggedReading && attemptReadout.lastSuccessfulAt == readoutStart && attemptReadout.status(now: readoutStart.addingTimeInterval(3), expectedInterval: 10) == .current && attemptReadout.needsRetry(now: readoutStart.addingTimeInterval(3), expectedInterval: 10),
              "A failed attempt inside the current window is explicit, keeps the sample/time and still needs a retry")
        let failureLine = BatteryReadout.line(status: attemptReadout.status(now: readoutStart.addingTimeInterval(3), expectedInterval: 10), lastSuccessfulAt: attemptReadout.lastSuccessfulAt, event: attemptReadout.eventAwaitingRefresh, attemptFailed: attemptReadout.lastAttemptFailed)
        check(failureLine.contains("Battery reading current") && failureLine.contains("latest refresh failed") && failureLine.contains("last successful refresh"),
              "The shared sentence separates a current sample from the failed latest refresh")
        attemptReadout.record(unpluggedReading, at: readoutStart.addingTimeInterval(4))
        check(!attemptReadout.lastAttemptFailed && attemptReadout.lastAttempt == .succeeded && attemptReadout.snapshot == unpluggedReading && attemptReadout.lastSuccessfulAt == readoutStart.addingTimeInterval(4) && !attemptReadout.needsRetry(now: readoutStart.addingTimeInterval(5), expectedInterval: 10),
              "A newer successful attempt clears the failure and replaces the sample/time")
        var staleAttempt = BatteryReadout()
        staleAttempt.record(pluggedReading, at: readoutStart)
        staleAttempt.note(.wake, at: readoutStart.addingTimeInterval(1))
        staleAttempt.record(unpluggedReading, at: readoutStart.addingTimeInterval(2))
        let staleSnapshot = staleAttempt.snapshot
        let staleSuccessTime = staleAttempt.lastSuccessfulAt
        let staleAttemptTime = staleAttempt.lastAttemptAt
        staleAttempt.record(BatterySnapshot(), at: readoutStart.addingTimeInterval(3), generation: 0)
        check(staleAttempt.lastAttempt == .succeeded && !staleAttempt.lastAttemptFailed && staleAttempt.snapshot == staleSnapshot && staleAttempt.lastSuccessfulAt == staleSuccessTime && staleAttempt.lastAttemptAt == staleAttemptTime,
              "A late pre-transition failure cannot clobber a newer post-transition success")
        var staleFailure = BatteryReadout()
        staleFailure.record(pluggedReading, at: readoutStart)
        staleFailure.record(BatterySnapshot(), at: readoutStart.addingTimeInterval(1), generation: 1)
        check(staleFailure.lastAttemptFailed && staleFailure.snapshot == pluggedReading && staleFailure.lastSuccessfulAt == readoutStart,
              "A post-transition failure is explicit and keeps the last sample/time")
        staleFailure.record(unpluggedReading, at: readoutStart.addingTimeInterval(2), generation: 0)
        check(staleFailure.lastAttemptFailed && staleFailure.snapshot == pluggedReading && staleFailure.lastSuccessfulAt == readoutStart,
              "A late pre-transition success cannot clear a newer failure or replace the sample")
        staleFailure.record(unpluggedReading, at: readoutStart.addingTimeInterval(3), generation: 1)
        check(!staleFailure.lastAttemptFailed && staleFailure.snapshot == unpluggedReading && staleFailure.lastSuccessfulAt == readoutStart.addingTimeInterval(3),
              "Only a success at the failed attempt's generation clears the failure")
        var sameGeneration = BatteryReadout()
        sameGeneration.record(pluggedReading, at: readoutStart)
        sameGeneration.record(BatterySnapshot(), at: readoutStart.addingTimeInterval(2))
        sameGeneration.record(unpluggedReading, at: readoutStart.addingTimeInterval(1))
        check(sameGeneration.lastAttemptFailed && sameGeneration.snapshot == pluggedReading && sameGeneration.lastSuccessfulAt == readoutStart,
              "A same-generation success that began before the failure cannot clear it")
        sameGeneration.record(unpluggedReading, at: readoutStart.addingTimeInterval(3))
        check(!sameGeneration.lastAttemptFailed && sameGeneration.snapshot == unpluggedReading,
              "A success begun after the failure clears it")
        check(StatusIcon.badge(heat: true, topUp: false, calibrating: false, freshness: .current, attemptFailed: true) == BatteryReadoutStatus.unavailable.symbol,
              "A failed latest attempt overrides a feature badge even when the sample is current")
    }
}
#endif
