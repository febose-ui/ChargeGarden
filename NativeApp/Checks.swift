#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

@MainActor final class FakeBackend: ChargingBackend {
    var calls: [String] = []
    var failCLI = false
    var failTarget = false
    var onTarget: ((Int) -> Void)?
    var upper = 80
    var requestFailure = false
    var failGardenRead = false
    var gardenVersion = 3
    var release = "0.8.0-chargegarden.3.2"
    var lowerDelta = 5
    var sleepSettings: [String: Bool] = ["preventIdleSleep": true, "preventSystemSleep": false, "disableChargingPreSleep": true]
    var heatEnabled = false
    var maxTemperature = 35.0
    var automaticDischarge = false
    var keepAwakeDischarge = false
    var powerModes = ["battery": "automatic", "adapter": "automatic"]
    var failPowerOnce = false
    var failPowerReadOnce = false
    var failPowerAfter: Int?
    private var powerWrites = 0
    func request(_ endpoint: String, payload: [String: Any]?) async throws -> Data {
        calls.append(endpoint + (payload.map { String(data: try! JSONSerialization.data(withJSONObject: $0, options: .sortedKeys), encoding: .utf8)! } ?? ""))
        if requestFailure { throw AutomationError.command("Injected backend failure") }
        if payload?["action"] as? String == "target" {
            if failTarget { throw AutomationError.command("Injected target failure") }; upper = payload?["target"] as? Int ?? upper; lowerDelta = min(lowerDelta, upper - 20); onTarget?(upper)
        }
        if endpoint == "/garden", let payload {
            if let value = payload["heatEnabled"] as? Bool { heatEnabled = value }
            if let value = payload["maxTemperature"] as? Double { maxTemperature = value }
            if let value = payload["automaticDischarge"] as? Bool { automaticDischarge = value }
            if let value = payload["keepAwakeDuringDischarge"] as? Bool { keepAwakeDischarge = value }
        }
        switch endpoint {
        case "/config":
            var object: [String: Any] = sleepSettings.mapValues { $0 as Any }; object["limit"] = upper; object["lowerLimitDelta"] = lowerDelta
            return try JSONSerialization.data(withJSONObject: object)
        case "/version": return try JSONEncoder().encode(release)
        case "/compatibility": return Data(#"{"chargingControl":true,"chargeControlMode":"legacy","sleepHooks":true,"magSafeLED":true,"adapterControl":true,"calibration":true}"#.utf8)
        case "/garden":
            if payload == nil && failGardenRead { throw AutomationError.command("Injected care-state read failure") }
            var object = try JSONSerialization.jsonObject(with: Data(#"{"version":3,"heatEnabled":false,"maxTemperature":35,"automaticDischarge":false,"dischargeTarget":0,"topUp":false,"restoreLimit":80,"paused":false,"heatHeld":false,"ownsAdapter":false,"keepAwakeDuringDischarge":false,"blinkDuringDischarge":false,"magSafeOffDuringSleep":false,"status":"Maintaining charge limit","lastError":""}"#.utf8)) as! [String: Any]
            object["version"] = gardenVersion
            object["heatEnabled"] = heatEnabled; object["maxTemperature"] = maxTemperature; object["automaticDischarge"] = automaticDischarge; object["keepAwakeDuringDischarge"] = keepAwakeDischarge
            return try JSONSerialization.data(withJSONObject: object)
        case "/garden/power":
            if payload == nil && failPowerReadOnce {
                failPowerReadOnce = false
                throw AutomationError.command("Injected power policy read failure")
            }
            if let mode = payload?["mode"] as? String, let source = payload?["source"] as? String {
                if failPowerOnce { failPowerOnce = false; throw AutomationError.command("Injected power policy failure") }
                if let limit = failPowerAfter, powerWrites >= limit {
                    failPowerAfter = nil
                    throw AutomationError.command("Injected later power policy failure")
                }
                powerWrites += 1
                for key in source == "both" ? ["battery", "adapter"] : [source] { powerModes[key] = mode }
            }
            return try JSONSerialization.data(withJSONObject: powerModes)
        case "/telemetry?power=0": return Data(#"{"calibration":{"phase":"Idle"}}"#.utf8)
        default: return Data("{}".utf8)
        }
    }
    func cli(_ arguments: [String]) async throws -> String {
        calls.append(arguments.joined(separator: " "))
        if failCLI { throw AutomationError.command("Injected CLI failure") }
        if arguments.first == "limit", let value = Int(arguments.last!) { upper = value }
        if arguments.first == "lower-limit-delta", let value = Int(arguments.last!) { lowerDelta = value }
        let keys = ["prevent-idle-sleep": "preventIdleSleep", "prevent-system-sleep": "preventSystemSleep", "disable-charging-pre-sleep": "disableChargingPreSleep"]
        if let key = keys[arguments.first ?? ""] { sleepSettings[key] = arguments.last == "enable" }
        return "OK"
    }
}

/// Deterministic battery-read fixture source: no IOKit, no helper and no hardware access.
actor FixtureBatteryReader {
    private var readings: [BatterySnapshot]
    private var index = 0
    private(set) var calls = 0
    init(_ readings: [BatterySnapshot]) { self.readings = readings }
    func next() -> BatterySnapshot {
        calls += 1
        let reading = readings[min(index, readings.count - 1)]
        index += 1
        return reading
    }
    func callCount() -> Int { calls }
}

/// Provider fixture whose reads can be held open, so a test can prove that a slow read neither
/// blocks either surface nor multiplies provider calls when triggers overlap.
actor HeldBatteryReader {
    private var readings: [BatterySnapshot]
    private var index = 0
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var calls = 0
    init(_ readings: [BatterySnapshot]) { self.readings = readings }
    func next() async -> BatterySnapshot {
        calls += 1
        let reading = readings[min(index, readings.count - 1)]
        index += 1
        if !open { await withCheckedContinuation { waiters.append($0) } }
        return reading
    }
    func hold() { open = false }
    func release() {
        open = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
    /// Releases exactly the oldest held read, keeping later reads held. Used to reproduce a read
    /// that began before a transition completing before the follow-up read begins.
    func releaseNext() {
        guard !waiters.isEmpty else { return }
        waiters.removeFirst().resume()
    }
    func callCount() -> Int { calls }
}

/// Deterministic clock for ordering checks: read start, event and status times are all chosen by
/// the test instead of depending on how quickly the provider is released.
final class FakeClock {
    var now: Date
    init(_ now: Date) { self.now = now }
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

/// A borderless window cannot become key, which makes the first synthetic click activate the
/// window instead of pressing the control. The disposable test window opts in explicitly.
final class CheckWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Hosts a SwiftUI view in a disposable offscreen window. The control checks drive the actual
/// Retry button through synthetic mouse events delivered to this window, not by calling the model.
@MainActor func hostedWindow<V: View>(_ view: V, size: NSSize = NSSize(width: 440, height: 90)) -> (window: NSWindow, hosting: NSHostingView<V>) {
    let window = CheckWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    let hosting = NSHostingView(rootView: view)
    window.contentView = hosting
    window.setContentSize(size)
    window.orderFront(nil)
    NSApplication.shared.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    hosting.layoutSubtreeIfNeeded()
    spinMainRunLoop(0.2)
    return (window, hosting)
}

/// RunLoop.run(until:) is unavailable from an async context; this synchronous helper lets the
/// MainActor checks spin AppKit/SwiftUI without blocking the async test body directly.
@MainActor func spinMainRunLoop(_ seconds: TimeInterval) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

/// SwiftUI draws its own controls; the focus proxy is the NSView that represents the button in a
/// hosting view. BatteryReadoutLine contains exactly one button, so this finds the Retry control.
@MainActor func hostedControl(in hosting: NSView) -> NSView? {
    func walk(_ view: NSView) -> [NSView] {
        view.subviews.filter { String(describing: type(of: $0)).contains("KeyViewProxy") } + view.subviews.flatMap(walk)
    }
    return walk(hosting).first
}

@MainActor func clickHostedControl(_ control: NSView, in window: NSWindow) {
    // The focus proxy can extend past a narrow host; click the centre of the part that is
    // actually inside the hosting view instead of a clipped edge.
    let visible = control.frame.intersection(control.superview?.bounds ?? control.frame)
    let point = control.superview?.convert(NSPoint(x: visible.midX, y: visible.midY), to: nil) ?? .zero
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
            window.sendEvent(event)
        }
    }
    spinMainRunLoop(0.2)
}
@main struct NativeChecks {
    @MainActor static func main() async throws {
        var count = 0
        func check(_ predicate: @autoclosure () -> Bool, _ message: String) {
            precondition(predicate(), message); count += 1
        }
        let live = BatterySnapshot.read()
        check(live.available && (0...100).contains(live.percent), "Live battery percentage")
        check(live.temperature.map { (0...60).contains($0) } ?? false, "Live temperature must be physically plausible")
        check(abs((BatterySnapshot.temperatureCelsius(raw: 3002) ?? 0) - 27.05) < 0.01, "SmartBattery decikelvin conversion")
        check(BatterySnapshot.temperatureCelsius(raw: 0) == nil, "Missing temperature must not appear as 0 °C")
        let fixture = BatterySnapshot.parse(["CurrentCapacity": 72, "AppleRawCurrentCapacity": 3500, "AppleRawMaxCapacity": 5000, "DesignCapacity": 6000, "NominalChargeCapacity": 5400, "Temperature": 3032, "Amperage": NSNumber(value: Int64(-1000)), "Voltage": 12000])
        check(fixture.hardwarePercent == 70 && fixture.percent == 72, "Hardware and macOS percent remain distinct")
        check(fixture.watts == -12 && fixture.health == 90, "Signed discharge power and health")
        let disabledAdapter = BatterySnapshot.parse(["AppleRawExternalConnected": false, "ExternalConnected": false, "AdapterDetails": ["Watts": 35]])
        check(disabledAdapter.physicalAdapter && !disabledAdapter.plugged, "Negotiated adapter remains physically attached during software discharge")
        let command = await execute("/usr/bin/printf", ["battery transport"])
        check(command.code == 0 && command.output == "battery transport", "Capture command output")
        let missing = await execute("/no/such/chargegarden-tool", [])
        check(missing.code != 0 && !missing.output.isEmpty, "Missing executable error")
        let timeout = await execute("/bin/sleep", ["3"], timeout: 0.1)
        check(timeout.code != 0, "Bounded command execution")
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        func date(_ string: String) -> Date { ISO8601DateFormatter().date(from: string)! }
        var task = ScheduledTask(); task.start = date("2028-01-31T09:00:00Z"); task.repeatRule = .monthly
        check(task.next(after: task.start, calendar: calendar) == date("2028-02-29T09:00:00Z"), "Monthly end-of-month clamping")
        check(task.next(after: date("2028-02-29T09:00:00Z"), calendar: calendar) == date("2028-03-31T09:00:00Z"), "Monthly anchor survives short months")
        task.repeatRule = .yearly; task.start = date("2028-02-29T09:00:00Z")
        check(task.next(after: task.start, calendar: calendar) == date("2029-02-28T09:00:00Z"), "Leap-year schedule")
        task.repeatRule = .weekdays; task.start = date("2026-11-06T09:00:00Z")
        check(task.next(after: task.start, calendar: calendar) == date("2026-11-09T09:00:00Z"), "Weekdays skip weekends")
        task.repeatRule = .weekly; task.weekdays = [2, 4]
        check(task.next(after: task.start, calendar: calendar) == date("2026-11-09T09:00:00Z"), "Multiple weekly days")
        task.repeatRule = .fortnightly; task.start = date("2026-11-01T09:00:00Z")
        check(task.next(after: date("2026-11-30T10:00:00Z"), calendar: calendar) == date("2026-12-13T09:00:00Z"), "Fortnightly schedule catches up in one step")
        task.repeatRule = .once; check(task.next(after: Date(), calendar: calendar) == nil, "One-shot schedule ends")
        let request = AutomationRequest(action: .setLimit, target: 65)
        let parsedRequest = try AutomationRequest(url: request.url)
        check(parsedRequest == request, "URL action round-trip")
        do { _ = try AutomationRequest(url: URL(string: "chargegarden://action?name=setLimit&target=999")!); preconditionFailure("invalid target accepted") } catch { count += 1 }
        do { _ = try AutomationRequest(url: URL(string: "https://action?name=topUp")!); preconditionFailure("invalid scheme accepted") } catch { count += 1 }
        // External action links always require individual approval.
        check(CareAction.allCases.allSatisfy { action in
            if case .confirm = URLActionGate.decide(AutomationRequest(action: action).url) { return true }
            return false
        }, "Every state-changing URL action requires confirmation")
        if case .popover(let wantedState) = URLActionGate.decide(URL(string: "chargegarden://popover?state=open")!), wantedState == "open" { count += 1 }
        else { preconditionFailure("popover URL must stay ungated and keep its state query") }
        if case .confirm(let request) = URLActionGate.decide(URL(string: "chargegarden://action?name=setLimit&target=80")!), request.action == .setLimit, request.target == 80 { count += 1 }
        else { preconditionFailure("confirmation must carry the requested target") }
        if case .invalid = URLActionGate.decide(URL(string: "chargegarden://action?name=setLimit&target=999")!) { count += 1 }
        else { preconditionFailure("malformed target URL must still be rejected") }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("ChargeGardenChecks-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let store = StateStore(url: temp.appendingPathComponent("state.json"))
        // Battery-readout freshness fixtures: current, delayed/stale, unavailable and recovered
        // readings are evaluated entirely from deterministic snapshots and timestamps.
        let readoutStart = date("2026-12-01T12:00:00Z")
        let pluggedReading = BatterySnapshot.parse(["CurrentCapacity": 72, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": true, "Amperage": NSNumber(value: Int64(1000)), "Voltage": 12000, "AdapterDetails": ["Watts": 35]])
        let unpluggedReading = BatterySnapshot.parse(["CurrentCapacity": 71, "ExternalConnected": false, "AppleRawExternalConnected": false, "IsCharging": false, "Amperage": NSNumber(value: Int64(-1000)), "Voltage": 12000])
        var freshness = BatteryReadout()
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
        heldModel.recordBatterySnapshot(pluggedReading, at: staleAt)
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
        let orderModel = BatteryModel(backend: orderFake, store: StateStore(url: temp.appendingPathComponent("readout-order.json")), startPolling: false, batteryReader: { await orderReader.next() }, now: { orderClock.now })
        orderModel.recordBatterySnapshot(pluggedReading, at: readoutStart.addingTimeInterval(-120))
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
        let clickModel = BatteryModel(backend: clickFake, store: StateStore(url: temp.appendingPathComponent("readout-click.json")), startPolling: false, batteryReader: { await clickReader.next() }, now: { clickClock.now })
        clickModel.showReadoutForChecks()
        let clickStaleAt = readoutStart.addingTimeInterval(-120)
        clickModel.recordBatterySnapshot(pluggedReading, at: clickStaleAt)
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
        // System time estimate: the OS's AvgTimeToFull/AvgTimeToEmpty is directional and is only
        // valid for the condition it describes. Missing keys are not "unplugged"/"not charging",
        // a 65535 sentinel is not a time, and a plugged/paused reading must not borrow a
        // time-to-empty. A confirmed signed discharge while plugged in may legitimately have a
        // time-to-empty, but its copy must not imply the Mac is on battery.
        func eta(_ extra: [String: Any]) -> BatterySnapshot {
            BatterySnapshot.parse(["CurrentCapacity": 72, "Voltage": 12000].merging(extra) { _, new in new })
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
        check(BatterySystemTimeEstimateCopy.liveText(etaCharging.systemTimeEstimate!, pluggedIn: true) == "Time to Full: 1h 35m"
              && BatterySystemTimeEstimateCopy.liveText(etaUnplugged.systemTimeEstimate!) == "Time Remaining: 2h 05m"
              && BatterySystemTimeEstimateCopy.liveText(etaPluggedDischarge.systemTimeEstimate!, pluggedIn: true) == "Time to Empty: 4h 00m (discharging while plugged in)"
              && BatterySystemTimeEstimateCopy.liveText(etaSignedOnly.systemTimeEstimate!) == "Time to Empty: 4h 00m"
              && BatterySystemTimeEstimateCopy.menuText(etaCharging.systemTimeEstimate!) == "1h 35m to full"
              && BatterySystemTimeEstimateCopy.menuText(etaUnplugged.systemTimeEstimate!) == "2h 05m remaining"
              && BatterySystemTimeEstimateCopy.menuText(etaPluggedDischarge.systemTimeEstimate!) == "4h 00m to empty",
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
        // real Level card must not add a provider call, and the menu metric is the same compact
        // directional text the status bar shows.
        let etaClock = FakeClock(readoutStart)
        let etaReader = FixtureBatteryReader([etaCharging, etaUnplugged, BatterySnapshot(), etaUnplugged, etaCharging])
        let etaFake = FakeBackend()
        let etaModel = BatteryModel(backend: etaFake, store: StateStore(url: temp.appendingPathComponent("eta-model.json")),
                                    startPolling: false, batteryReader: { await etaReader.next() }, now: { etaClock.now })
        check(etaModel.systemTimeEstimateReadout(now: etaClock.now).text == "Time estimate unavailable — no successful battery reading yet"
              && etaModel.metric("remaining") == "—",
              "The cold model withholds the system time estimate")
        await etaModel.refreshBatteryReadout(background: false)
        let etaFirstCalls = await etaReader.callCount()
        check(etaFirstCalls == 1 && etaModel.systemTimeEstimateReadout(now: etaClock.now).text == "Time to Full: 1h 35m"
              && etaModel.metric("remaining") == "1h 35m to full",
              "A successful charging read presents its own direction in the card and optional menu metric")
        etaModel.noteReadoutEvent(.powerSource)
        let etaPowerPause = etaModel.systemTimeEstimateReadout(now: etaClock.now)
        check(etaPowerPause.freshness == .waiting(.powerSource)
              && etaPowerPause.text == "Time estimate paused after a power-source change — waiting for a fresh battery reading"
              && etaModel.metric("remaining") == "—",
              "A power-source change withholds the old time-to-full instead of showing it as live")
        etaClock.advance(1)
        await etaModel.refreshBatteryReadout(background: false)
        check(etaModel.systemTimeEstimateReadout(now: etaClock.now).text == "Time Remaining: 2h 05m"
              && etaModel.metric("remaining") == "2h 05m remaining",
              "The post-event unplugged read switches direction to time remaining")
        etaClock.advance(1)
        await etaModel.refreshBatteryReadout(background: false)
        let etaLastKnownTime = readoutStart.addingTimeInterval(1).formatted(date: .omitted, time: .standard)
        let etaFailed = etaModel.systemTimeEstimateReadout(now: etaClock.now)
        check(etaModel.readoutAttemptFailed && etaFailed.freshness == .lastKnown(readoutStart.addingTimeInterval(1), attemptFailed: true)
              && etaFailed.text == "Last known time remaining: 2h 05m · " + etaLastKnownTime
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
        await etaModel.refreshBatteryReadout(background: false)
        check(!etaModel.readoutAttemptFailed && etaModel.systemTimeEstimateReadout(now: etaClock.now).text == "Time Remaining: 2h 05m"
              && etaModel.metric("remaining") == "2h 05m remaining",
              "A post-wake read clears the pause and the failed attempt")
        etaClock.advance(1)
        await etaModel.refreshBatteryReadout(background: false)
        check(etaModel.systemTimeEstimateReadout(now: etaClock.now).text == "Time to Full: 1h 35m"
              && etaModel.metric("remaining") == "1h 35m to full",
              "A later charging read switches the same surfaces back to time to full")
        let etaGraph = TelemetryGraph(model: etaModel, history: etaHistory, kind: "levelGraph", endTime: etaClock.now)
        let etaNormal = etaLayout(etaGraph, width: 408)
        let etaNarrow = etaLayout(etaGraph, width: 328)
        check(etaGraph.systemTimeEstimateText == "Time to Full: 1h 35m"
              && etaNormal.image != nil && etaNormal.hosted != nil && etaNormal.size.width <= 408 && etaNormal.size.height > 100
              && etaNarrow.image != nil && etaNarrow.hosted != nil && etaNarrow.size.width <= 328 && etaNarrow.size.height > 100,
              "The real Level card hosts the live directional estimate at normal and narrow widths")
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
        // Fresh failure inside the Current window, driven through the real offscreen SwiftUI
        // control and the AppKit menu item. The held fake reader makes the failure deterministic;
        // the fake clock keeps the retained sample inside its current window throughout.
        let freshClock = FakeClock(readoutStart)
        let freshReader = HeldBatteryReader([BatterySnapshot(), unpluggedReading])
        let freshFake = FakeBackend()
        let freshModel = BatteryModel(backend: freshFake, store: StateStore(url: temp.appendingPathComponent("readout-fresh-failure.json")), startPolling: false, batteryReader: { await freshReader.next() }, now: { freshClock.now })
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
        let emptyModel = BatteryModel(backend: FakeBackend(), store: StateStore(url: temp.appendingPathComponent("readout-empty.json")), startPolling: false, batteryReader: { await emptyReader.next() }, now: { emptyClock.now })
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
        let percentModel = BatteryModel(backend: percentFake, store: StateStore(url: temp.appendingPathComponent("readout-percent-placeholder.json")), startPolling: false, batteryReader: { await percentReader.next() }, now: { percentClock.now })
        percentModel.showReadoutForChecks()
        percentModel.state.preferences.iconStyle = "battery"
        // The percentage always stays beside the main icon with separate items on; exercise that layout.
        percentModel.state.preferences.separateMenuItems = true
        // Keep the full-popover layout render free of the flow/activity widgets, whose existing
        // onAppear refresh would add helper traffic unrelated to this presentation change.
        percentModel.state.preferences.popoverWidgets = ["status"]
        let percentBar = StatusBarController(model: percentModel)
        percentBar.update()
        let standardPopoverSize = PopoverLayout.preferredSize
        let narrowPopoverSize = PopoverLayout.size(on: CGSize(width: 344, height: 500))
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
        _ = await percentModel.refreshBatteryReadout()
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
        _ = await percentModel.refreshBatteryReadout()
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
        _ = await percentModel.refreshBatteryReadout()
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
        @MainActor func hostedImage(_ hosting: NSView) -> NSImage? {
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let image = NSImage(size: hosting.bounds.size)
            image.addRepresentation(rep)
            return image
        }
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
        check(coldCard.readout.levelAccessibility == "Battery percentage not read yet; target 80%" && coldCard.readout.ringAccessibility == "Battery percentage not read yet, charge limit 80 percent, sailing from 75 percent",
              "The cold Charge Limit card has explicit unknown accessible wording and retains the target")
        check(!cardModel.battery.available && !cardModel.readout.hasSuccessfulSample && cardModel.readoutAttempt == .none,
              "The cold Charge Limit card starts with no successful sample and no fabricated failure")
        let coldCardCalls = await cardReader.callCount()
        check(coldCardCalls == 0, "Rendering the cold Charge Limit card does not call the battery provider")
        _ = await cardModel.refreshBatteryReadout()
        let zeroCardCalls = await cardReader.callCount()
        let zeroCard = recordCard("a real 0%")
        check(zeroCardCalls == 1 && cardModel.battery.available && cardModel.battery.percent == 0,
              "A real 0% read is available rather than a placeholder")
        check(zeroCard.readout.percentageText == "0%" && zeroCard.readout.levelText == "0% / 80%" && zeroCard.readout.levelAccessibility == "Battery 0% of 80% target" && zeroCard.readout.ringAccessibility == "Battery 0 percent, charge limit 80 percent, sailing from 75 percent",
              "The Charge Limit card renders a real 0% as 0% with known-level accessible wording")
        check(abs(zeroCard.normal.height - coldCard.normal.height) < 0.5 && abs(zeroCard.narrow.height - coldCard.narrow.height) < 0.5,
              "The Charge Limit card keeps its height when the first real 0% arrives")
        _ = await cardModel.refreshBatteryReadout()
        let seventyTwoCardCalls = await cardReader.callCount()
        let seventyTwoCard = recordCard("72%")
        check(seventyTwoCardCalls == 2 && cardModel.battery.available && cardModel.battery.percent == 72,
              "The next successful Charge Limit read is 72%")
        check(seventyTwoCard.readout.percentageText == "72%" && seventyTwoCard.readout.levelText == "72% / 80%" && seventyTwoCard.readout.levelAccessibility == "Battery 72% of 80% target" && seventyTwoCard.readout.ringAccessibility == "Battery 72 percent, charge limit 80 percent, sailing from 75 percent",
              "The Charge Limit card renders 72% with known-level accessible wording")
        check(abs(seventyTwoCard.normal.height - coldCard.normal.height) < 0.5 && abs(seventyTwoCard.narrow.height - coldCard.narrow.height) < 0.5,
              "The Charge Limit card keeps its height at 72%")
        _ = await cardModel.refreshBatteryReadout()
        let failedCardCalls = await cardReader.callCount()
        let failedCard = recordCard("a failed read retaining 72%")
        check(failedCardCalls == 3 && cardModel.readoutAttemptFailed && cardModel.battery.available && cardModel.battery.percent == 72 && cardModel.readout.snapshot.percent == 72,
              "A failed Charge Limit read retains the last successful 72% sample")
        check(failedCard.readout == seventyTwoCard.readout && failedCard.readout.percentageText == "72%" && failedCard.readout.levelAccessibility == "Battery 72% of 80% target",
              "A failed read leaves the Charge Limit card's known level and target presentation unchanged")
        check(cardModel.readoutLine(now: cardClock.now).contains("latest refresh failed") && cardModel.readout.snapshot.percent == 72,
              "The shared readout line reports the failed latest refresh while the card retains 72%")
        check(abs(failedCard.normal.height - coldCard.normal.height) < 0.5 && abs(failedCard.narrow.height - coldCard.narrow.height) < 0.5,
              "The Charge Limit card keeps its height when a failed read retains 72%")
        let finalCardCalls = await cardReader.callCount()
        check(finalCardCalls == 3, "Rendering the full popover at every Charge Limit state adds no battery-provider calls")
        check(cardFake.calls.isEmpty, "The Charge Limit card checks perform no helper or CLI calls")
        print("Charge Limit card provider calls: cold=\(coldCardCalls) zero=\(zeroCardCalls) seventyTwo=\(seventyTwoCardCalls) failed=\(failedCardCalls) total=\(finalCardCalls)")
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
        _ = await healthModel.refreshBatteryReadout()
        let unknownHealthCalls = await healthReader.callCount()
        let unknownHealth = recordHealth("an unavailable first read")
        check(unknownHealthCalls == 1 && !healthModel.battery.available && healthModel.readoutAttemptFailed,
              "An unavailable first read leaves the Battery Health card without a sample")
        check(unknownHealth.readout.fields.map { $0.1 } == coldHealth.readout.fields.map { $0.1 } && unknownHealth.readout.note == coldHealth.readout.note,
              "An unavailable first read does not become a last-known sample or invent health values")
        _ = await healthModel.refreshBatteryReadout()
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
        _ = await healthModel.refreshBatteryReadout()
        let measuredHealthCalls = await healthReader.callCount()
        let measuredHealth = recordHealth("measured data and a real 0 cycles")
        check(measuredHealthCalls == 3 && healthModel.battery.available && healthModel.battery.cycles == 0 && healthModel.battery.cycleCountAvailable,
              "The measured snapshot reports a real zero CycleCount")
        check(measuredHealth.readout.designCapacity == "5000 mAh" && measuredHealth.readout.maximumCapacity == "4700 mAh" && measuredHealth.readout.macOSCapacity == "4600 mAh" && measuredHealth.readout.condition == "Good",
              "The measured Battery Health card shows the reported capacities and condition")
        check(measuredHealth.readout.cycleCount == "0" && measuredHealth.readout.healthPercent == "94%" && measuredHealth.readout.note == nil,
              "A real 0 cycles stays 0, health is calculated only from the reported operands, and no note is shown")
        check(healthModel.metric("cycles") == "0" && healthModel.metric("health") == "94%" && healthModel.metric("capacity") == "4600 mAh" && healthModel.metric("condition") == "Good",
              "The existing menu-metric conventions agree with the measured health card")
        _ = await healthModel.refreshBatteryReadout()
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
        // Telemetry health/cycles must carry per-field absence from the snapshot into history and
        // the charts. Old history wrote 0 for a missing field; the new writer stores nil, decodes
        // legacy health 0 as absence and keeps legacy 0 cycles as a valid measured zero. A
        // measured → level-only → measured sequence must leave a real gap, not a false dip to
        // zero, and a real 0 CycleCount must still plot. Hosting the real chart cards at both
        // widths must not add provider or helper calls.
        let telemetryClock = FakeClock(readoutStart)
        let telemetryMeasuredA = BatterySnapshot.parse(["CurrentCapacity": 64, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "CycleCount": 0,
                                                        "NominalChargeCapacity": 4600, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4700, "BatteryHealth": "Good",
                                                        "Amperage": 0, "Voltage": 12000])
        let telemetryPartial = BatterySnapshot.parse(["CurrentCapacity": 63, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false,
                                                      "Amperage": 0, "Voltage": 12000])
        let telemetryMeasuredB = BatterySnapshot.parse(["CurrentCapacity": 63, "ExternalConnected": true, "AppleRawExternalConnected": true, "IsCharging": false, "CycleCount": 0,
                                                        "NominalChargeCapacity": 4550, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4650, "BatteryHealth": "Good",
                                                        "Amperage": 0, "Voltage": 12000])
        check(telemetryMeasuredA.healthAvailable && telemetryMeasuredA.cycleCountReported && telemetryMeasuredA.maximumHealth == 94 && telemetryMeasuredA.cycles == 0,
              "The telemetry sequence starts with measured health and a real zero CycleCount")
        check(telemetryPartial.available && !telemetryPartial.healthAvailable && !telemetryPartial.cycleCountReported,
              "The telemetry sequence's middle sample is level-only with no health or cycle fields")
        let telemetryReader = FixtureBatteryReader([telemetryMeasuredA, telemetryPartial, telemetryMeasuredB])
        let telemetryFake = FakeBackend()
        let telemetryURL = temp.appendingPathComponent("telemetry-freshness-history.json")
        let telemetryModel = BatteryModel(backend: telemetryFake, store: StateStore(url: temp.appendingPathComponent("telemetry-freshness-model.json")), startPolling: false,
                                          batteryReader: { await telemetryReader.next() }, now: { telemetryClock.now })
        let telemetryHistory = TelemetryHistory(file: telemetryURL)
        var telemetryReadings: [BatterySnapshot] = []
        for _ in 0..<3 { telemetryReadings.append(await telemetryModel.refreshBatteryReadout()) }
        for reading in telemetryReadings { telemetryHistory.append(reading, minimumSpacing: 0) }
        telemetryHistory.flush()
        let telemetryCalls = await telemetryReader.callCount()
        check(telemetryCalls == 3 && telemetryReadings.map(\.maximumHealth) == [94, 0, 93],
              "The deterministic offline sequence reads measured, level-only, measured exactly once each")
        check(telemetryHistory.points.count == 3 && telemetryHistory.points[0].health == 94 && telemetryHistory.points[0].cycles == 0
              && telemetryHistory.points[1].health == nil && telemetryHistory.points[1].cycles == nil
              && telemetryHistory.points[2].health == 93 && telemetryHistory.points[2].cycles == 0,
              "A level-only sample is stored as explicit absence while measured values and a real zero cycles are retained")
        let healthSegments = TelemetryGraph.plotSegments(kind: "healthGraph", points: telemetryHistory.points) { $0.health }
        let cycleSegments = TelemetryGraph.plotSegments(kind: "cyclesGraph", points: telemetryHistory.points) { $0.cycles.map(Double.init) }
        check(healthSegments.count == 2 && healthSegments.map { $0.map(\.value) } == [[94], [93]],
              "The Health chart splits at the level-only sample and keeps only measured values")
        check(healthSegments.flatMap { $0 }.allSatisfy { $0.value > 0 },
              "No missing health sample is plotted as a zero")
        check(cycleSegments.count == 2 && cycleSegments.map { $0.map(\.value) } == [[0], [0]],
              "The Cycles chart keeps real zero-cycle measurements and splits at the missing sample")
        check(cycleSegments.flatMap { $0 }.allSatisfy { $0.value == 0 },
              "A real zero CycleCount is plotted as 0 rather than dropped")
        let healthGraph = TelemetryGraph(model: telemetryModel, history: telemetryHistory, kind: "healthGraph")
        let cycleGraph = TelemetryGraph(model: telemetryModel, history: telemetryHistory, kind: "cyclesGraph")
        check(healthGraph.value(telemetryHistory.points[2]) == 93 && healthGraph.value(telemetryHistory.points[1]) == nil,
              "The Health chart header reads the measured value and shows nothing for absence")
        check(cycleGraph.value(telemetryHistory.points[2]) == 0 && cycleGraph.value(telemetryHistory.points[1]) == nil,
              "The Cycles chart header shows a real zero and nothing for absence")
        // Thinning must not drop the one partial sample between two measured runs; otherwise the
        // chart would interpolate a line across the gap even though the history is honest.
        let denseHistory = TelemetryHistory()
        let denseStart = Date().addingTimeInterval(-3000)
        denseHistory.points = (0..<300).map { index in
            TelemetryPoint(time: denseStart.addingTimeInterval(Double(index) * 10), percent: 50, temperature: 30, batteryWatts: 0, systemWatts: nil,
                           health: index == 151 ? nil : 90, cycles: 100)
        }
        let denseGraph = TelemetryGraph(model: telemetryModel, history: denseHistory, kind: "healthGraph")
        let densePoints = denseGraph.points
        let densePartial = densePoints.filter { $0.time == denseStart.addingTimeInterval(1510) }
        check(densePoints.count <= 241 && densePartial.count == 1 && densePartial[0].health == nil,
              "Chart thinning keeps the one absent sample that separates measured segments")
        let denseSegments = TelemetryGraph.plotSegments(kind: "healthGraph", points: densePoints) { $0.health }
        check(denseSegments.count == 2 && denseSegments[0].last?.time == denseStart.addingTimeInterval(1500) && denseSegments[1].first?.time == denseStart.addingTimeInterval(1520),
              "A thinned Health chart still breaks at the absence instead of interpolating across it")
        @MainActor func chartLayout(_ graph: TelemetryGraph, width: CGFloat) -> (size: NSSize, image: NSImage?, hosted: NSImage?) {
            let view = graph.frame(width: width)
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
        // Deterministic long alternating fixture: one measured sample, one level-only sample,
        // repeated across the full 24 h window. The measured samples carry a real zero cycle
        // count. This is presentation-only history in memory; no file is written and no provider
        // is read. Baseline measurement of the existing sampler before the bounded-sampler fix.
        let alternatingNow = Date()
        let alternatingStart = alternatingNow.addingTimeInterval(-(24 * 60 * 60 - 60))
        var alternatingPoints: [TelemetryPoint] = []
        alternatingPoints.reserveCapacity(1440)
        for index in 0..<1440 {
            let measured = index.isMultiple(of: 2)
            alternatingPoints.append(TelemetryPoint(time: alternatingStart.addingTimeInterval(Double(index) * 60), percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                                                   health: measured ? 90 : nil, cycles: measured ? 0 : nil, healthAvailable: measured, cyclesAvailable: measured, plugged: nil))
        }
        let alternatingHistoryURL = temp.appendingPathComponent("telemetry-alternating-history.json")
        let alternatingHistory = TelemetryHistory(file: alternatingHistoryURL)
        alternatingHistory.points = alternatingPoints
        let alternatingReader = FixtureBatteryReader([BatterySnapshot()])
        let alternatingFake = FakeBackend()
        let alternatingModel = BatteryModel(backend: alternatingFake, store: StateStore(url: temp.appendingPathComponent("telemetry-alternating-model.json")), startPolling: false,
                                            batteryReader: { await alternatingReader.next() }, now: { alternatingNow })
        alternatingModel.state.preferences.graphMinutes = 1440
        @MainActor func timedChart(_ graph: TelemetryGraph, width: CGFloat, repeats: Int = 3) -> (size: NSSize, image: NSImage?, hosted: NSImage?, medianDrawMs: Double, medianRenderMs: Double) {
            var draws: [Double] = []
            var renders: [Double] = []
            var resultSize = NSSize.zero
            var resultImage: NSImage?
            var resultHosted: NSImage?
            for _ in 0..<repeats {
                let view = graph.frame(width: width)
                let (window, hosting) = hostedWindow(view, size: NSSize(width: width, height: 900))
                hosting.layoutSubtreeIfNeeded()
                let start = CFAbsoluteTimeGetCurrent()
                let hosted = hostedImage(hosting)
                draws.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
                let renderStart = CFAbsoluteTimeGetCurrent()
                let renderer = ImageRenderer(content: view)
                renderer.scale = 1
                resultImage = renderer.nsImage
                renders.append((CFAbsoluteTimeGetCurrent() - renderStart) * 1000)
                resultSize = hosting.fittingSize
                resultHosted = hosted
                window.orderOut(nil)
            }
            return (resultSize, resultImage, resultHosted, draws.sorted()[draws.count / 2], renders.sorted()[renders.count / 2])
        }
        let alternatingNewestMeasured = alternatingPoints.last(where: { $0.health != nil })!
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: alternatingModel, history: alternatingHistory, kind: kind)
            let sampled = graph.points
            let segments = TelemetryGraph.plotSegments(kind: kind, points: sampled) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let measuredValues = segments.flatMap { $0 }
            let newestMeasured = alternatingPoints.last(where: { kind == "healthGraph" ? $0.health != nil : $0.cycles != nil })
            check(sampled.count == TelemetryGraph.chartPointBudget && sampled.count == Set(sampled.map(\.time)).count && zip(sampled, sampled.dropFirst()).allSatisfy { $0.time < $1.time },
                  "The alternating 24 h \(kind) fixture stays within the 240-point budget in time order")
            check(newestMeasured.map { newest in sampled.contains { $0.time == newest.time } } ?? false,
                  "The alternating 24 h \(kind) fixture keeps the newest measured sample")
            check(sampled.last?.time == alternatingNow,
                  "The alternating 24 h \(kind) fixture keeps the newest sample")
            check(segments.count <= TelemetryGraph.chartPointBudget / 2 && segments.allSatisfy { $0.count == 1 },
                  "The alternating 24 h \(kind) fixture keeps every plotted measured run separate from the next")
            check(measuredValues.allSatisfy { kind == "healthGraph" ? $0.value == 90 : $0.value == 0 },
                  "The alternating 24 h \(kind) fixture plots only measured values, including real zero cycles")
            let headline = graph.headline
            let expectedValue: Double = kind == "healthGraph" ? 90 : 0
            check(headline.value == expectedValue && headline.lastKnown && headline.measuredAt == alternatingNewestMeasured.time,
                  "The alternating 24 h \(kind) headline keeps the newest measured value as last known")
            check(graph.headlineDetailText(headline) == "Last known: " + alternatingNewestMeasured.time.formatted(date: .omitted, time: .standard),
                  "The alternating 24 h \(kind) headline keeps the exact last-known wording")
            check(graph.headlineEmptyText(headline) == nil, "The alternating 24 h \(kind) headline is not empty while a measurement exists")
            let normal = timedChart(graph, width: 408)
            let narrow = timedChart(graph, width: 328)
            check(normal.image != nil && normal.hosted != nil && normal.size.width <= 408 && normal.size.height > 100,
                  "The alternating 24 h \(kind) card renders at normal width")
            check(narrow.image != nil && narrow.hosted != nil && narrow.size.width <= 328 && narrow.size.height > 100,
                  "The alternating 24 h \(kind) card renders at narrow width")
            print("Alternating 24h \(kind): history=\(alternatingPoints.count) sampled=\(sampled.count) segments=\(segments.count) measuredPoints=\(segments.reduce(0) { $0 + $1.count }) normal=\(normal.size.width)x\(normal.size.height) drawMs=\(String(format: "%.1f", normal.medianDrawMs)) renderMs=\(String(format: "%.1f", normal.medianRenderMs)) narrow=\(narrow.size.width)x\(narrow.size.height) drawMs=\(String(format: "%.1f", narrow.medianDrawMs)) renderMs=\(String(format: "%.1f", narrow.medianRenderMs))")
        }
        check(alternatingHistory.points.count == 1440, "Chart sampling leaves the in-memory 24 h history untouched")
        // A fully measured 24 h window keeps one smooth segment, and a window with no measured
        // sample keeps the exact empty wording without inventing points.
        let contiguousHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-contiguous-history.json"))
        contiguousHistory.points = alternatingPoints.map { point in
            var measured = point
            measured.health = 90; measured.cycles = 0; measured.healthAvailable = true; measured.cyclesAvailable = true
            return measured
        }
        let emptyAlternatingHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-empty-alternating-history.json"))
        emptyAlternatingHistory.points = alternatingPoints.map { point in
            var absent = point
            absent.health = nil; absent.cycles = nil; absent.healthAvailable = false; absent.cyclesAvailable = false
            return absent
        }
        let measuredTailHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-measured-tail-history.json"))
        var measuredTail = Array(alternatingPoints.dropLast())
        var tailMeasured = alternatingPoints[alternatingPoints.count - 1]
        tailMeasured.health = 90; tailMeasured.cycles = 0; tailMeasured.healthAvailable = true; tailMeasured.cyclesAvailable = true
        measuredTail.append(tailMeasured)
        measuredTailHistory.points = measuredTail
        for kind in ["healthGraph", "cyclesGraph"] {
            let contiguousGraph = TelemetryGraph(model: alternatingModel, history: contiguousHistory, kind: kind)
            let contiguousSegments = TelemetryGraph.plotSegments(kind: kind, points: contiguousGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(contiguousGraph.points.count <= TelemetryGraph.chartPointBudget && contiguousSegments.count == 1 && contiguousSegments[0].count == contiguousGraph.points.count,
                  "A contiguous 24 h \(kind) chart stays one smooth segment within budget")
            let emptyGraph = TelemetryGraph(model: alternatingModel, history: emptyAlternatingHistory, kind: kind)
            let emptyHeadline = emptyGraph.headline
            check(emptyGraph.points.isEmpty && emptyHeadline.value == nil && emptyGraph.headlineDetailText(emptyHeadline) == nil
                  && emptyGraph.headlineEmptyText(emptyHeadline) == (kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"),
                  "A fully absent 24 h \(kind) chart keeps the exact empty wording and plots nothing")
            let tailGraph = TelemetryGraph(model: alternatingModel, history: measuredTailHistory, kind: kind)
            let tailSegments = TelemetryGraph.plotSegments(kind: kind, points: tailGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let tail = tailSegments.last ?? []
            let tailHeadline = tailGraph.headline
            check(tailGraph.points.count == TelemetryGraph.chartPointBudget && tailGraph.points.last?.time == alternatingNow
                  && tailSegments.count <= TelemetryGraph.chartPointBudget / 2 && tail.count == 2
                  && tail.first?.time == alternatingPoints[alternatingPoints.count - 2].time && tail.last?.time == alternatingNow,
                  "A measured newest sample in a 24 h \(kind) chart keeps the newest measured point and its contiguous tail within budget")
            check(tailHeadline.value == (kind == "healthGraph" ? 90 : 0) && !tailHeadline.lastKnown && tailHeadline.measuredAt == alternatingNow,
                  "A measured newest sample in a 24 h \(kind) chart is the headline value, not last known")
        }
        let alternatingCalls = await alternatingReader.callCount()
        check(alternatingCalls == 0 && alternatingFake.calls.isEmpty,
              "The alternating 24 h fixture performs no battery-provider, helper or CLI calls")
        check(!FileManager.default.fileExists(atPath: alternatingHistoryURL.path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-contiguous-history.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-empty-alternating-history.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-measured-tail-history.json").path),
              "The 24 h chart fixtures never write history to disk")
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: telemetryModel, history: telemetryHistory, kind: kind)
            let normal = chartLayout(graph, width: 408)
            let narrow = chartLayout(graph, width: 328)
            check(normal.image != nil && normal.size.width <= 408 && normal.size.height > 100,
                  "The real \(kind) card renders at normal width with a measured/partial/measured history")
            check(narrow.image != nil && narrow.size.width <= 328 && narrow.size.height > 100,
                  "The real \(kind) card renders at narrow width with a measured/partial/measured history")
            check(normal.hosted != nil && narrow.hosted != nil,
                  "The hosted \(kind) card draws at both widths")
            let segments = TelemetryGraph.plotSegments(kind: kind, points: telemetryHistory.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            print("Telemetry \(kind) card: normal=\(normal.size.width)x\(normal.size.height) narrow=\(narrow.size.width)x\(narrow.size.height) segments=\(segments.map(\.count))")
        }
        let finalTelemetryCalls = await telemetryReader.callCount()
        check(finalTelemetryCalls == 3, "Rendering the Health/Cycles charts adds no battery-provider calls")
        check(telemetryFake.calls.isEmpty, "The telemetry freshness checks perform no helper or CLI calls")
        print("Telemetry freshness: calls=\(finalTelemetryCalls) points=\(telemetryHistory.points.map { "\($0.health.map { String(format: "%.0f", $0) } ?? "nil")/\($0.cycles.map(String.init) ?? "nil")" }) healthSegments=\(healthSegments.map(\.count)) cycleSegments=\(cycleSegments.map(\.count))")
        // Restart the disposable history and decode the same file again.
        let savedTelemetry = try JSONDecoder().decode([TelemetryPoint].self, from: Data(contentsOf: telemetryURL))
        check(savedTelemetry.count == 3 && savedTelemetry[1].health == nil && savedTelemetry[1].cycles == nil
              && savedTelemetry[0].health == 94 && savedTelemetry[2].health == 93 && savedTelemetry[0].cycles == 0 && savedTelemetry[2].cycles == 0,
              "A restarted app decodes the new history with explicit absence and real zero cycles")
        let restartedHistory = TelemetryHistory(file: telemetryURL)
        for _ in 0..<100 where restartedHistory.points.count < 3 { try await Task.sleep(nanoseconds: 10_000_000) }
        check(restartedHistory.points.count == 3 && restartedHistory.points[1].health == nil && restartedHistory.points[1].cycles == nil
              && restartedHistory.points[0].health == 94 && restartedHistory.points[2].health == 93,
              "A fresh TelemetryHistory loads the disposable file after restart without turning absence into zero")
        print("Telemetry restart: decoded=\(savedTelemetry.count) loaded=\(restartedHistory.points.count) middleHealth=\(String(describing: restartedHistory.points[1].health)) middleCycles=\(String(describing: restartedHistory.points[1].cycles))")
        // Exact shape of the previous committed TelemetryPoint: non-optional `health`, optional
        // `cycles`, the same keys and the identifier excluded. It is both the old reader and the
        // old writer in the round-trip checks below.
        struct PreviousCommittedTelemetryPoint: Codable {
            var id = UUID()
            var time = Date()
            var percent: Double
            var temperature: Double?
            var batteryWatts: Double
            var systemWatts: Double?
            var health: Double
            var cycles: Int?
            var plugged: Bool?
            private enum CodingKeys: String, CodingKey { case time, percent, temperature, batteryWatts, systemWatts, health, cycles, plugged }
        }
        let legacyData = try JSONEncoder().encode([
            PreviousCommittedTelemetryPoint(time: readoutStart, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil, health: 0, cycles: 0, plugged: nil),
            PreviousCommittedTelemetryPoint(time: readoutStart.addingTimeInterval(60), percent: 61, temperature: nil, batteryWatts: 0, systemWatts: nil, health: 90, cycles: 120, plugged: nil)
        ])
        let legacyDecoded = try JSONDecoder().decode([TelemetryPoint].self, from: legacyData)
        check(legacyDecoded[0].health == nil && legacyDecoded[0].cycles == 0,
              "Legacy history health 0 decodes as absence while its ambiguous zero cycles stay a valid measured zero")
        check(legacyDecoded[1].health == 90 && legacyDecoded[1].cycles == 120,
              "Legacy history keeps plausible measured health and cycle points")
        print("Telemetry legacy: zeroHealth=\(String(describing: legacyDecoded[0].health)) zeroCycles=\(String(describing: legacyDecoded[0].cycles)) measuredHealth=\(String(describing: legacyDecoded[1].health)) measuredCycles=\(String(describing: legacyDecoded[1].cycles))")
        // Forward compatibility: the previous committed reader must load every row the new
        // writer produced. Its non-optional health sees the numeric 0 placeholder; an absent
        // cycle count is nil, exactly as that build already handled a missing optional key.
        let newHistoryData = try Data(contentsOf: telemetryURL)
        let oldReader = try JSONDecoder().decode([PreviousCommittedTelemetryPoint].self, from: newHistoryData)
        check(oldReader.count == 3 && oldReader.map(\.health) == [94, 0, 93]
              && oldReader.map(\.cycles) == ([0, nil, 0] as [Int?]),
              "The previous committed reader decodes every row of new history; absent health is its old 0 placeholder and absent cycles are nil")
        let newHistoryObject = try JSONSerialization.jsonObject(with: newHistoryData) as! [[String: Any]]
        check((newHistoryObject[1]["health"] as? NSNumber)?.doubleValue == 0
              && (newHistoryObject[1]["healthAvailable"] as? NSNumber)?.boolValue == false
              && newHistoryObject[1]["cycles"] == nil
              && (newHistoryObject[1]["cyclesAvailable"] as? NSNumber)?.boolValue == false,
              "New history keeps the numeric health key for old readers and marks absence explicitly; unreported cycles stay omitted")
        // Downgrade writer: the previous build re-saves the rows it decoded, dropping the
        // availability flags. Re-upgrading must keep measured values and recover the gap.
        let downgradedData = try JSONEncoder().encode(oldReader)
        let reupgraded = try JSONDecoder().decode([TelemetryPoint].self, from: downgradedData)
        check(reupgraded.count == 3 && reupgraded[0].health == 94 && reupgraded[0].cycles == 0
              && reupgraded[1].health == nil && reupgraded[1].cycles == nil
              && reupgraded[2].health == 93 && reupgraded[2].cycles == 0,
              "An old build's re-save preserves measured values and true zero cycles; re-upgrading restores the absent sample as a gap")
        let reupgradedHealth = TelemetryGraph.plotSegments(kind: "healthGraph", points: reupgraded) { $0.health }
        let reupgradedCycles = TelemetryGraph.plotSegments(kind: "cyclesGraph", points: reupgraded) { $0.cycles.map(Double.init) }
        check(reupgradedHealth.map { $0.map(\.value) } == [[94], [93]] && reupgradedCycles.map { $0.map(\.value) } == [[0], [0]],
              "The new decoder still renders measured→gap→measured and true zero cycles after a downgrade/re-upgrade round trip")
        let downgradedNewSample = try JSONEncoder().encode([
            PreviousCommittedTelemetryPoint(time: readoutStart.addingTimeInterval(120), percent: 62, temperature: nil, batteryWatts: 0, systemWatts: nil, health: 0, cycles: 0, plugged: nil)
        ])
        let downgradedSampleDecoded = try JSONDecoder().decode([TelemetryPoint].self, from: downgradedNewSample)
        check(downgradedSampleDecoded[0].health == nil && downgradedSampleDecoded[0].cycles == 0,
              "Known downgrade limit: an old build records a missing CycleCount as 0, which re-upgrades as a measured zero; absent health stays absent")
        print("Telemetry compatibility: oldRows=\(oldReader.count) oldHealth=\(oldReader.map(\.health)) oldCycles=\(oldReader.map { $0.cycles.map(String.init) ?? "nil" }) reupgradedHealth=\(reupgraded.map { $0.health.map { String(format: "%.0f", $0) } ?? "nil" }) reupgradedCycles=\(reupgraded.map { $0.cycles.map(String.init) ?? "nil" })")
        let absencePoint = TelemetryPoint(time: readoutStart, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, healthAvailable: false, cyclesAvailable: false, plugged: nil)
        let absenceData = try JSONEncoder().encode([absencePoint])
        let absenceObject = try JSONSerialization.jsonObject(with: absenceData) as! [[String: Any]]
        check((absenceObject[0]["health"] as? NSNumber)?.doubleValue == 0
              && (absenceObject[0]["healthAvailable"] as? NSNumber)?.boolValue == false
              && absenceObject[0]["cycles"] == nil
              && (absenceObject[0]["cyclesAvailable"] as? NSNumber)?.boolValue == false,
              "New history writes the legacy numeric health placeholder plus explicit absence, and omits unreported cycles")
        let roundTripCalls = await telemetryReader.callCount()
        check(roundTripCalls == 3, "The forward-compatibility round trip adds no battery-provider reads")
        check(telemetryFake.calls.isEmpty, "The forward-compatibility round trip performs no helper or CLI calls")
        let absentCSV = InsightsMath.telemetryCSV([TelemetryPoint(time: readoutStart, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, plugged: nil)])
        let absentCSVFields = absentCSV.split(separator: "\n")[1].split(separator: ",", omittingEmptySubsequences: false)
        check(absentCSVFields.count == 8 && absentCSVFields[6].isEmpty && absentCSVFields[7].isEmpty,
              "Telemetry CSV leaves unreported health and cycles empty")
        let zeroCycleCSV = InsightsMath.telemetryCSV([TelemetryPoint(time: readoutStart, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: 0, plugged: nil)])
        let zeroCycleCSVFields = zeroCycleCSV.split(separator: "\n")[1].split(separator: ",", omittingEmptySubsequences: false)
        check(zeroCycleCSVFields.count == 8 && zeroCycleCSVFields[6].isEmpty && zeroCycleCSVFields[7] == "0",
              "Telemetry CSV keeps a real zero CycleCount while health stays absent")
        struct OlderTelemetryPoint: Encodable { var time: Date; var percent: Double; var batteryWatts: Double }
        let olderData = try JSONEncoder().encode([OlderTelemetryPoint(time: readoutStart, percent: 60, batteryWatts: 0)])
        let olderDecoded = try JSONDecoder().decode([TelemetryPoint].self, from: olderData)
        check(olderDecoded[0].health == nil && olderDecoded[0].cycles == nil && olderDecoded[0].plugged == nil,
              "Older history without the optional health, cycles or plugged keys still decodes")
        // Health/Cycles headline freshness: a latest point that lacks health or cycles must not
        // suppress a measured value that is still inside the visible window. The headline names
        // the latest measured value and its timestamp as last known, says so honestly when the
        // window has no measurement at all, never reaches outside the window for a stale value,
        // and keeps a real zero CycleCount. The real cards are hosted offscreen at both widths.
        let headlineStart = Date()
        func headlinePoint(_ offset: TimeInterval, health: Double?, cycles: Int?) -> TelemetryPoint {
            TelemetryPoint(time: headlineStart.addingTimeInterval(offset), percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                           health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        let headlineReader = FixtureBatteryReader([BatterySnapshot()])
        let headlineFake = FakeBackend()
        let headlineModel = BatteryModel(backend: headlineFake, store: StateStore(url: temp.appendingPathComponent("telemetry-headline-model.json")), startPolling: false,
                                         batteryReader: { await headlineReader.next() }, now: { headlineStart })
        let headlineScenarios: [(name: String, minutes: Int, points: [TelemetryPoint])] = [
            ("latest present", 60, [headlinePoint(-120, health: 92, cycles: 10), headlinePoint(-60, health: 93, cycles: 11), headlinePoint(0, health: 94, cycles: 12)]),
            ("missing after measured", 60, [headlinePoint(-180, health: 90, cycles: 8), headlinePoint(-120, health: 91, cycles: 9), headlinePoint(-60, health: 92, cycles: 10), headlinePoint(0, health: nil, cycles: nil)]),
            ("all missing", 60, [headlinePoint(-180, health: nil, cycles: nil), headlinePoint(-120, health: nil, cycles: nil), headlinePoint(-60, health: nil, cycles: nil), headlinePoint(0, health: nil, cycles: nil)]),
            ("measured expired", 15, [headlinePoint(-1000, health: 95, cycles: 20), headlinePoint(-300, health: nil, cycles: nil), headlinePoint(-60, health: nil, cycles: nil)]),
            ("true zero", 60, [headlinePoint(-120, health: 90, cycles: 0), headlinePoint(-60, health: 90, cycles: 0), headlinePoint(0, health: nil, cycles: 0)])
        ]
        var headlineRenders = 0
        for scenario in headlineScenarios {
            headlineModel.state.preferences.graphMinutes = scenario.minutes
            for kind in ["healthGraph", "cyclesGraph"] {
                let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry-headline-\(scenario.name.replacingOccurrences(of: " ", with: "-"))-\(kind).json"))
                history.points = scenario.points
                let graph = TelemetryGraph(model: headlineModel, history: history, kind: kind)
                let headline = graph.headline
                let valueText = graph.headlineValueText(headline)
                let detailText = graph.headlineDetailText(headline)
                let emptyText = graph.headlineEmptyText(headline)
                let segments = TelemetryGraph.plotSegments(kind: kind, points: graph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
                let expectedValue: Double?
                let expectedLastKnown: Bool
                let expectedEmpty: String?
                switch scenario.name {
                case "latest present":
                    expectedValue = kind == "healthGraph" ? 94 : 12; expectedLastKnown = false; expectedEmpty = nil
                case "missing after measured":
                    expectedValue = kind == "healthGraph" ? 92 : 10; expectedLastKnown = true; expectedEmpty = nil
                case "all missing", "measured expired":
                    expectedValue = nil; expectedLastKnown = false
                    expectedEmpty = kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"
                case "true zero":
                    expectedValue = kind == "healthGraph" ? 90 : 0; expectedLastKnown = kind == "healthGraph"; expectedEmpty = nil
                default:
                    expectedValue = nil; expectedLastKnown = false; expectedEmpty = nil
                }
                check(headline.value == expectedValue && headline.lastKnown == expectedLastKnown,
                      "The \(kind) headline while \(scenario.name) uses the latest measured value in the visible window")
                check(emptyText == expectedEmpty, "The \(kind) headline while \(scenario.name) uses the honest no-measurement wording")
                if let expectedValue {
                    check(valueText == String(format: "%.0f ", expectedValue) + (kind == "cyclesGraph" ? "Cycles" : "%"),
                          "The \(kind) headline while \(scenario.name) renders the measured value, including a true zero")
                    if !expectedLastKnown { check(headline.measuredAt == headlineStart, "The \(kind) headline while \(scenario.name) dates the latest point") }
                } else {
                    check(valueText == nil, "The \(kind) headline while \(scenario.name) invents no value")
                    check(headline.measuredAt == nil, "The \(kind) headline while \(scenario.name) names no measurement time")
                }
                if expectedLastKnown {
                    check(abs((headline.measuredAt?.timeIntervalSince(headlineStart) ?? 0) + 60) < 0.001,
                          "The \(kind) headline while \(scenario.name) dates the last measured sample")
                    check(detailText == "Last known: " + headlineStart.addingTimeInterval(-60).formatted(date: .omitted, time: .standard),
                          "The \(kind) headline while \(scenario.name) labels the measured value and timestamp as last known")
                } else {
                    check(detailText == nil, "The \(kind) headline while \(scenario.name) is not labelled last known")
                }
                switch scenario.name {
                case "latest present", "missing after measured":
                    check(segments.count == 1 && segments[0].count == 3, "The \(kind) chart while \(scenario.name) keeps one measured run")
                case "all missing", "measured expired":
                    check(segments.isEmpty, "The \(kind) chart while \(scenario.name) plots no invented segment")
                case "true zero":
                    check(segments.count == 1 && segments[0].map(\.value) == (kind == "healthGraph" ? [90, 90] : [0, 0, 0]),
                          "The \(kind) chart while \(scenario.name) keeps every measured point and a real zero")
                default: break
                }
                if scenario.name == "measured expired" {
                    check(graph.points.count == 2 && graph.points.allSatisfy { kind == "healthGraph" ? $0.health == nil : $0.cycles == nil },
                          "The \(kind) headline ignores the measured sample outside the selected window")
                }
                for width in [408, 328] {
                    let layout = chartLayout(graph, width: CGFloat(width))
                    headlineRenders += 1
                    check(layout.image != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100,
                          "The real \(kind) card renders at \(width) pt while \(scenario.name)")
                    check(layout.hosted != nil, "The hosted \(kind) card draws at \(width) pt while \(scenario.name)")
                }
                print("Telemetry headline \(scenario.name) \(kind): value=\(valueText ?? "none") detail=\(detailText ?? "none") empty=\(emptyText ?? "none") segments=\(segments.map(\.count))")
            }
        }
        let otherHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-headline-other.json"))
        otherHistory.points = [headlinePoint(-120, health: nil, cycles: nil), headlinePoint(0, health: nil, cycles: nil)]
        let temperatureGraph = TelemetryGraph(model: headlineModel, history: otherHistory, kind: "temperatureGraph")
        let temperatureHeadline = temperatureGraph.headline
        check(temperatureHeadline.value == nil && temperatureHeadline.measuredAt == nil && !temperatureHeadline.lastKnown
              && temperatureGraph.headlineEmptyText(temperatureHeadline) == nil && temperatureGraph.headlineDetailText(temperatureHeadline) == nil,
              "Other telemetry metrics keep their existing headline behavior")
        let headlineCalls = await headlineReader.callCount()
        check(headlineCalls == 0, "Rendering the Health/Cycles headlines and cards adds no battery-provider calls")
        check(headlineFake.calls.isEmpty, "The Health/Cycles headline checks perform no helper or CLI calls")
        check(headlineRenders == headlineScenarios.count * 2 * 2, "Every Health/Cycles scenario renders both charts at both widths")
        // Health/Cycles selected-window fixtures. A fake clock supplies one end time for sampling,
        // the x-axis domain and the headline; the histories cover a measured zero at the start with
        // a long unknown tail, two measured runs split by a real gap, and a fully unknown window.
        // The x-axis must span the whole selected interval even when the marks cover only a small
        // part of it, an isolated measured sample must still be a visible point, and changing the
        // window must move the domain and the headline together without inventing values.
        let windowClock = FakeClock(readoutStart)
        let windowEnd = windowClock.now
        let windowStart = windowEnd.addingTimeInterval(-3600)
        func windowPoint(_ minute: Int, health: Double?, cycles: Int?) -> TelemetryPoint {
            // The final sample is dated from the domain's own end so the exact-window assertion
            // cannot depend on Date arithmetic rounding a hair above or below the bound.
            let time = minute == 60 ? windowEnd : windowStart.addingTimeInterval(Double(minute) * 60)
            return TelemetryPoint(time: time, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                                  health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        let isolatedHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-window-isolated.json"))
        isolatedHistory.points = (0...60).map { minute in windowPoint(minute, health: minute == 0 ? 90 : nil, cycles: minute == 0 ? 0 : nil) }
        let twoRunHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-window-two-runs.json"))
        twoRunHistory.points = (0...60).map { minute in
            let measured = (0...9).contains(minute) || (20...29).contains(minute)
            return windowPoint(minute, health: measured ? 90 + Double(minute) : nil, cycles: measured ? 100 + minute : nil)
        }
        let missingWindowHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-window-missing.json"))
        missingWindowHistory.points = (0...60).map { windowPoint($0, health: nil, cycles: nil) }
        let windowReader = FixtureBatteryReader([BatterySnapshot()])
        let windowFake = FakeBackend()
        let windowModel = BatteryModel(backend: windowFake, store: StateStore(url: temp.appendingPathComponent("telemetry-window-model.json")), startPolling: false,
                                       batteryReader: { await windowReader.next() }, now: { windowClock.now })
        windowModel.state.preferences.graphMinutes = 60
        let twoRunLastMeasured = windowStart.addingTimeInterval(29 * 60)
        let isolatedExpected: (health: Double, cycles: Double, text: String, detail: String, style: [ChartMarkStyle]) =
            (90, 0, "90 %", "Last known: " + windowStart.formatted(date: .omitted, time: .standard), [.point])
        let isolatedHealthSegments: [[Double]] = [[90]]
        let isolatedCycleSegments: [[Double]] = [[0]]
        let twoRunExpected: (health: Double, cycles: Double, text: String, detail: String, style: [ChartMarkStyle]) =
            (119, 129, "119 %", "Last known: " + twoRunLastMeasured.formatted(date: .omitted, time: .standard), [.line, .line])
        let twoRunHealthSegments = [(0...9).map { 90 + Double($0) }, (20...29).map { 90 + Double($0) }]
        let twoRunCycleSegments = [(0...9).map { Double(100 + $0) }, (20...29).map { Double(100 + $0) }]
        var windowRenders = 0
        for kind in ["healthGraph", "cyclesGraph"] {
            let isolatedGraph = TelemetryGraph(model: windowModel, history: isolatedHistory, kind: kind, endTime: windowEnd)
            let twoRunGraph = TelemetryGraph(model: windowModel, history: twoRunHistory, kind: kind, endTime: windowEnd)
            let missingGraph = TelemetryGraph(model: windowModel, history: missingWindowHistory, kind: kind, endTime: windowEnd)
            check(isolatedGraph.selectedDomain.lowerBound == windowStart && isolatedGraph.selectedDomain.upperBound == windowEnd
                  && isolatedGraph.chartDomain == isolatedGraph.selectedDomain,
                  "The \(kind) chart pins its x-axis to the exact selected 60-minute window")
            check(isolatedGraph.points.count == 61 && isolatedGraph.points.first?.time == windowStart && isolatedGraph.points.last?.time == windowEnd,
                  "The isolated \(kind) window keeps every real history point, including the long unknown tail")
            let isolatedSegments = TelemetryGraph.plotSegments(kind: kind, points: isolatedGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let isolatedChart = TelemetryChart(segments: isolatedSegments, title: "value", color: .red, domain: isolatedGraph.chartDomain,
                                               plotsIsolatedPoints: TelemetryGraph.breaksOnMissing(kind))
            check(isolatedSegments.map { $0.map(\.value) } == (kind == "healthGraph" ? isolatedHealthSegments : isolatedCycleSegments)
                  && isolatedSegments.map { isolatedChart.markStyle(for: $0) } == isolatedExpected.style,
                  "An isolated measured \(kind) sample is one point, not an invisible or bridged line")
            let isolatedHeadline = isolatedGraph.headline
            check(isolatedHeadline.value == (kind == "healthGraph" ? isolatedExpected.health : isolatedExpected.cycles) && isolatedHeadline.lastKnown
                  && isolatedHeadline.measuredAt == windowStart,
                  "The isolated \(kind) headline names the measured value at the exact start of the window as last known")
            check(isolatedGraph.headlineValueText(isolatedHeadline) == (kind == "healthGraph" ? isolatedExpected.text : "0 Cycles")
                  && isolatedGraph.headlineDetailText(isolatedHeadline) == isolatedExpected.detail
                  && isolatedGraph.headlineEmptyText(isolatedHeadline) == nil,
                  "The isolated \(kind) headline keeps the exact value, last-known time and no empty wording")
            let twoRunSegments = TelemetryGraph.plotSegments(kind: kind, points: twoRunGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let twoRunChart = TelemetryChart(segments: twoRunSegments, title: "value", color: .red, domain: twoRunGraph.chartDomain,
                                             plotsIsolatedPoints: TelemetryGraph.breaksOnMissing(kind))
            check(twoRunGraph.points.count == 61 && twoRunSegments.map { $0.map(\.value) } == (kind == "healthGraph" ? twoRunHealthSegments : twoRunCycleSegments)
                  && twoRunSegments.map { twoRunChart.markStyle(for: $0) } == twoRunExpected.style,
                  "Two measured \(kind) runs separated by a real gap stay two line runs with no bridged value")
            let twoRunHeadline = twoRunGraph.headline
            check(twoRunHeadline.value == (kind == "healthGraph" ? twoRunExpected.health : twoRunExpected.cycles) && twoRunHeadline.lastKnown
                  && twoRunHeadline.measuredAt == twoRunLastMeasured,
                  "The two-run \(kind) headline names the newest measured value and its exact time")
            check(twoRunGraph.headlineValueText(twoRunHeadline) == (kind == "healthGraph" ? twoRunExpected.text : "129 Cycles")
                  && twoRunGraph.headlineDetailText(twoRunHeadline) == twoRunExpected.detail,
                  "The two-run \(kind) headline keeps the exact last-known wording")
            let missingSegments = TelemetryGraph.plotSegments(kind: kind, points: missingGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let missingHeadline = missingGraph.headline
            check(missingGraph.points.count == 61 && missingSegments.isEmpty && missingGraph.chartDomain == missingGraph.selectedDomain,
                  "A fully unknown \(kind) window keeps the exact domain and plots no invented segment")
            check(missingHeadline.value == nil && !missingHeadline.lastKnown && missingHeadline.measuredAt == nil
                  && missingGraph.headlineValueText(missingHeadline) == nil
                  && missingGraph.headlineEmptyText(missingHeadline) == (kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"),
                  "A fully unknown \(kind) window keeps the honest empty wording and invents no value")
            for (name, graph) in [("isolated", isolatedGraph), ("two runs", twoRunGraph), ("fully missing", missingGraph)] {
                let normal = chartLayout(graph, width: 408)
                let narrow = chartLayout(graph, width: 328)
                windowRenders += 2
                check(normal.image != nil && normal.hosted != nil && normal.size.width <= 408 && normal.size.height > 100,
                      "The real \(kind) \(name) card renders at normal width with the fixed domain")
                check(narrow.image != nil && narrow.hosted != nil && narrow.size.width <= 328 && narrow.size.height > 100,
                      "The real \(kind) \(name) card renders at narrow width with the fixed domain")
                print("Telemetry window render \(kind) \(name): normal=\(normal.size.width)x\(normal.size.height) narrow=\(narrow.size.width)x\(narrow.size.height) hosted=\(normal.hosted != nil && narrow.hosted != nil)")
            }
            print("Telemetry window \(kind): isolatedDomain=\(isolatedGraph.selectedDomain.lowerBound.timeIntervalSince1970)...\(isolatedGraph.selectedDomain.upperBound.timeIntervalSince1970) isolatedPoints=\(isolatedGraph.points.count) isolatedSegments=\(isolatedSegments.map(\.count)) isolatedStyle=\(isolatedSegments.map { isolatedChart.markStyle(for: $0) }) isolatedHeadline=\(isolatedGraph.headlineValueText(isolatedHeadline) ?? "none") twoRunSegments=\(twoRunSegments.map(\.count)) twoRunHeadline=\(twoRunGraph.headlineValueText(twoRunHeadline) ?? "none") missingSegments=\(missingSegments.count)")
        }
        windowModel.state.preferences.graphMinutes = 40
        let clippedHealthSegments: [[Double]] = [(20...29).map { 90 + Double($0) }]
        let clippedCycleSegments: [[Double]] = [(20...29).map { Double(100 + $0) }]
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: windowModel, history: twoRunHistory, kind: kind, endTime: windowEnd)
            let segments = TelemetryGraph.plotSegments(kind: kind, points: graph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let headline = graph.headline
            check(graph.selectedDomain.lowerBound == windowEnd.addingTimeInterval(-2400) && graph.selectedDomain.upperBound == windowEnd
                  && graph.points.count == 41
                  && segments.map { $0.map(\.value) } == (kind == "healthGraph" ? clippedHealthSegments : clippedCycleSegments),
                  "Changing the \(kind) window to 40 minutes moves the exact domain and keeps only the measured run still inside it")
            check(headline.value == (kind == "healthGraph" ? 119 : 129) && headline.lastKnown && headline.measuredAt == twoRunLastMeasured,
                  "The 40-minute \(kind) headline follows the same selected window")
        }
        windowModel.state.preferences.graphMinutes = 15
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: windowModel, history: twoRunHistory, kind: kind, endTime: windowEnd)
            let segments = TelemetryGraph.plotSegments(kind: kind, points: graph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let headline = graph.headline
            check(graph.selectedDomain.lowerBound == windowEnd.addingTimeInterval(-900) && graph.selectedDomain.upperBound == windowEnd
                  && graph.points.count == 16 && segments.isEmpty,
                  "Changing the \(kind) window to 15 minutes moves the exact domain and plots nothing from outside it")
            check(headline.value == nil && !headline.lastKnown && headline.measuredAt == nil
                  && graph.headlineEmptyText(headline) == (kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"),
                  "The 15-minute \(kind) headline reads only the selected window and stays honestly empty")
        }
        let levelGraph = TelemetryGraph(model: windowModel, history: isolatedHistory, kind: "levelGraph", endTime: windowEnd)
        check(levelGraph.chartDomain == nil && TelemetryChart.markStyle(segmentCount: 1, totalSegments: 1, plotsIsolatedPoints: false) == .line
              && TelemetryChart.markStyle(segmentCount: 1, totalSegments: 2, plotsIsolatedPoints: false) == .point,
              "Level and other non-break charts keep their existing auto-scaled domain and singleton mark behavior")
        check(TelemetryChart.markStyle(segmentCount: 2, totalSegments: 2, plotsIsolatedPoints: true) == .line,
              "A multi-sample Health/Cycles run is still drawn as a line")
        // Native hosted raster evidence: the isolated point must actually draw in the chart, while
        // the fully unknown window must draw no accent mark at all. Magenta is used only for this
        // check so axis labels and grid lines cannot be mistaken for a measurement.
        @MainActor func hostedAccentPixels(_ segments: [[ChartSample]], width: CGFloat) -> (size: NSSize, pixels: Int) {
            let chart = TelemetryChart(segments: segments, title: "value", color: Color(red: 1, green: 0, blue: 1), domain: windowStart...windowEnd,
                                       plotsIsolatedPoints: true).frame(width: width)
            let (window, hosting) = hostedWindow(chart, size: NSSize(width: width, height: 95))
            hosting.layoutSubtreeIfNeeded()
            let size = hosting.fittingSize
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { window.orderOut(nil); return (size, -1) }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            var pixels = 0
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.redComponent > 0.6 && color.greenComponent < 0.4 && color.blueComponent > 0.6 { pixels += 1 }
                }
            }
            window.orderOut(nil)
            return (size, pixels)
        }
        let isolatedCyclePlotSegments = TelemetryGraph.plotSegments(kind: "cyclesGraph", points: isolatedHistory.points) { $0.cycles.map(Double.init) }
        let missingCyclePlotSegments = TelemetryGraph.plotSegments(kind: "cyclesGraph", points: missingWindowHistory.points) { $0.cycles.map(Double.init) }
        for width in [408, 328] {
            let isolatedPixels = hostedAccentPixels(isolatedCyclePlotSegments, width: CGFloat(width))
            let missingPixels = hostedAccentPixels(missingCyclePlotSegments, width: CGFloat(width))
            check(isolatedPixels.size.width <= CGFloat(width) && isolatedPixels.size.height > 50 && isolatedPixels.pixels > 0,
                  "The isolated zero-cycle point rasterizes at \(width) pt")
            check(missingPixels.size.width <= CGFloat(width) && missingPixels.size.height > 50 && missingPixels.pixels == 0,
                  "The fully unknown window rasterizes no measurement mark at \(width) pt")
            print("Telemetry window raster \(width): isolatedSize=\(isolatedPixels.size.width)x\(isolatedPixels.size.height) isolatedAccentPixels=\(isolatedPixels.pixels) missingAccentPixels=\(missingPixels.pixels)")
        }
        let windowCalls = await windowReader.callCount()
        check(windowCalls == 0, "The selected-window fixtures add no battery-provider reads")
        check(windowFake.calls.isEmpty, "The selected-window fixtures perform no helper or CLI calls")
        check(!FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-window-isolated.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-window-two-runs.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-window-missing.json").path),
              "The selected-window fixtures never write history to disk")
        check(windowRenders == 12, "Every selected-window scenario renders both metrics at both widths")
        print("Telemetry window summary: kinds=2 widths=2 renders=\(windowRenders) providerCalls=\(windowCalls) helperCalls=0")
        print("Telemetry headline summary: scenarios=\(headlineScenarios.count) kinds=2 widths=2 renders=\(headlineRenders) providerCalls=\(headlineCalls) helperCalls=\(headlineFake.calls.count)")
        // Recording gaps are a property of the raw history, not of the chart's thinned samples.
        // A ten-minute measured run, a two-hour interval with no snapshot at all, then another
        // measured run must stay two segments. A dense, irregular 24 h run must stay one line
        // even though thinning spaces its samples wider than the raw gap threshold. A mixed
        // history with explicit level-only samples and a two-hour no-entry interval must break
        // at both, keep the real zero-cycle run, and stay inside the 240-point budget.
        let recordClock = FakeClock(readoutStart)
        let recordEnd = recordClock.now
        let recordStart = recordEnd.addingTimeInterval(-24 * 60 * 60)
        let recordReader = FixtureBatteryReader([BatterySnapshot()])
        let recordFake = FakeBackend()
        let recordModel = BatteryModel(backend: recordFake, store: StateStore(url: temp.appendingPathComponent("telemetry-recording-gap-model.json")), startPolling: false,
                                       batteryReader: { await recordReader.next() }, now: { recordClock.now })
        recordModel.state.preferences.graphMinutes = 1440
        func recordPoint(_ offset: TimeInterval, health: Double?, cycles: Int?) -> TelemetryPoint {
            TelemetryPoint(time: recordStart.addingTimeInterval(offset), percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                           health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        let recordingGapHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-recording-gap.json"))
        let gapFirstRun = (0...10).map { recordPoint(Double($0 * 60), health: 90, cycles: 0) }
        let gapSecondRun = (0...10).map { recordPoint(7800 + Double($0 * 60), health: 91, cycles: 1) }
        recordingGapHistory.points = gapFirstRun + gapSecondRun
        let rawGapStarts = TelemetryGraph.gapStartIndices(in: recordingGapHistory.points[...])
        let thresholdPoints = [recordPoint(0, health: 90, cycles: 0), recordPoint(180, health: 90, cycles: 0)]
        let overThresholdPoints = [recordPoint(0, health: 90, cycles: 0), recordPoint(181, health: 90, cycles: 0)]
        check(TelemetryGraph.samplingGapInterval == 180 && TelemetryGraph.samplingGapInterval == 3 * TelemetryHistory.storedSampleSpacing,
              "The recording-gap threshold is three times the writer's one-minute sampling cadence")
        check(rawGapStarts == [11],
              "A two-hour empty interval is one raw recording gap after the tenth sample")
        check(TelemetryGraph.gapStartIndices(in: thresholdPoints[...]).isEmpty && TelemetryGraph.gapStartIndices(in: overThresholdPoints[...]) == [1],
              "An interval at the cadence threshold is still sampling; one second beyond it is a recording gap")
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: recordModel, history: recordingGapHistory, kind: kind, endTime: recordEnd)
            let sampled = graph.points
            let flagged = sampled.filter(\.breakBefore)
            let value: (TelemetryPoint) -> Double? = { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            let segments = TelemetryGraph.plotSegments(kind: kind, points: sampled, value: value)
            let firstExpected = gapFirstRun.map(\.time)
            let secondExpected = gapSecondRun.map(\.time)
            check(sampled.count == 22 && sampled.first?.time == recordStart && sampled.last?.time == recordStart.addingTimeInterval(8400),
                  "The recording-gap \(kind) chart keeps every raw sample and the exact selected 24 h end")
            check(graph.selectedDomain == recordStart...recordEnd && graph.chartDomain == graph.selectedDomain,
                  "The recording-gap \(kind) chart keeps its exact selected time domain")
            check(flagged.count == 1 && flagged[0].time == recordStart.addingTimeInterval(7800) && value(flagged[0]) == (kind == "healthGraph" ? 91 : 1),
                  "The recording-gap \(kind) chart flags only the first real sample after the empty interval")
            check(sampled.allSatisfy { $0.time <= recordStart.addingTimeInterval(600) || $0.time >= recordStart.addingTimeInterval(7800) },
                  "The recording-gap \(kind) chart invents no sample inside the empty interval")
            check(segments.count == 2 && segments[0].map(\.time) == firstExpected && segments[1].map(\.time) == secondExpected,
                  "The recording-gap \(kind) segments end at 10 minutes and resume at 2 h 10 m with no interpolated timestamp")
            check(segments.map { $0.map(\.value) } == (kind == "healthGraph"
                                                        ? [Array(repeating: 90, count: 11), Array(repeating: 91, count: 11)]
                                                        : [Array(repeating: 0, count: 11), Array(repeating: 1, count: 11)]),
                  "The recording-gap \(kind) chart plots only real values, including a real zero cycle count")
            let headline = graph.headline
            check(headline.value == (kind == "healthGraph" ? 91 : 1) && !headline.lastKnown && headline.measuredAt == recordStart.addingTimeInterval(8400),
                  "The recording-gap \(kind) headline names the newest measured sample, not the gap")
            for width in [408, 328] {
                let layout = chartLayout(graph, width: CGFloat(width))
                check(layout.image != nil && layout.hosted != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100,
                      "The real recording-gap \(kind) card renders at \(width) pt")
            }
        }
        check(recordingGapHistory.points.count == 22 && recordingGapHistory.points.allSatisfy { !$0.breakBefore },
              "Recording-gap sampling leaves the in-memory history and its rows untouched")
        var flaggedGapSample = gapSecondRun[0]
        flaggedGapSample.breakBefore = true
        let flaggedGapData = try JSONEncoder().encode([flaggedGapSample])
        let flaggedGapObject = try JSONSerialization.jsonObject(with: flaggedGapData) as! [[String: Any]]
        check(flaggedGapObject[0]["breakBefore"] == nil,
              "The presentation-only recording-gap flag is never written to history")
        let singletonGapHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-singleton-gap.json"))
        singletonGapHistory.points = [recordPoint(0, health: 90, cycles: 0), recordPoint(7200, health: 91, cycles: 1)]
        let singletonGapGraph = TelemetryGraph(model: recordModel, history: singletonGapHistory, kind: "cyclesGraph", endTime: recordEnd)
        let singletonGapSegments = TelemetryGraph.plotSegments(kind: "cyclesGraph", points: singletonGapGraph.points) { $0.cycles.map(Double.init) }
        let singletonGapChart = TelemetryChart(segments: singletonGapSegments, title: "value", color: .red, domain: singletonGapGraph.chartDomain,
                                               plotsIsolatedPoints: true)
        check(singletonGapGraph.points.count == 2 && singletonGapSegments.map(\.count) == [1, 1]
              && singletonGapSegments.map { singletonGapChart.markStyle(for: $0) } == [.point, .point],
              "A measured sample on each side of a recording gap renders as two singleton dots")
        var flaggedLevelPoint = recordPoint(60, health: 90, cycles: 0)
        flaggedLevelPoint.breakBefore = true
        let nonBreakSegments = TelemetryGraph.plotSegments(kind: "powerGraph", points: [recordPoint(0, health: 90, cycles: 0), flaggedLevelPoint]) { $0.percent }
        check(nonBreakSegments.count == 1 && nonBreakSegments[0].count == 2,
              "Non-break charts keep their existing single-series semantics despite the recording-gap flag")
        // Dense irregular 24 h history: every adjacent raw interval is ordinary sampling, but the
        // 240-point stride makes adjacent sampled points minutes apart. Only raw cadence may
        // decide, so this stays one smooth line.
        let denseIrregularHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-dense-irregular.json"))
        var denseIrregular = (0..<1440).map { index -> TelemetryPoint in
            let jitter = index % 3 == 0 ? -20.0 : index % 3 == 1 ? 20.0 : 0.0
            return recordPoint(Double(index) * 60 + jitter, health: 90 + Double(index % 3), cycles: index)
        }
        denseIrregular[denseIrregular.count - 1] = recordPoint(86400, health: 93, cycles: 1440)
        denseIrregularHistory.points = denseIrregular
        check(TelemetryGraph.gapStartIndices(in: denseIrregular[...]).isEmpty,
              "Ordinary irregular 24 h sampling contains no raw recording gap")
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: recordModel, history: denseIrregularHistory, kind: kind, endTime: recordEnd)
            let sampled = graph.points
            let segments = TelemetryGraph.plotSegments(kind: kind, points: sampled) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(sampled.count <= TelemetryGraph.chartPointBudget && sampled.allSatisfy { !$0.breakBefore } && segments.count == 1,
                  "The dense irregular 24 h \(kind) chart stays one smooth segment within the 240-point budget")
            check(zip(sampled, sampled.dropFirst()).contains { $1.time.timeIntervalSince($0.time) > TelemetryGraph.samplingGapInterval },
                  "The dense irregular \(kind) fixture really does thin to sampled intervals wider than the raw gap threshold")
            check(sampled.last?.time == recordEnd && segments.last?.last?.time == recordEnd,
                  "The dense irregular \(kind) chart keeps its newest sample and exact selected end")
            let headline = graph.headline
            check(headline.value == (kind == "healthGraph" ? 93 : 1440) && !headline.lastKnown && headline.measuredAt == recordEnd,
                  "The dense irregular \(kind) headline reads the newest measured sample")
            for width in [408, 328] {
                let layout = chartLayout(graph, width: CGFloat(width))
                check(layout.image != nil && layout.hosted != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100,
                      "The real dense irregular \(kind) card renders at \(width) pt")
            }
        }
        // Mixed 24 h history: a real zero-cycle run, an explicit level-only hour, and a two-hour
        // interval with no history rows at all. The honest set exceeds the budget, so this also
        // exercises the bounded sampler and its exact run boundaries.
        let mixedGapHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-mixed-gap.json"))
        var mixedGapPoints: [TelemetryPoint] = []
        for index in 0..<2880 {
            if (1440...1679).contains(index) { continue }
            let levelOnly = (600...719).contains(index)
            let offset = index == 2879 ? 86400.0 : Double(index) * 30
            mixedGapPoints.append(recordPoint(offset, health: levelOnly ? nil : 90 + Double(index % 2),
                                             cycles: levelOnly ? nil : (index < 600 ? 0 : index)))
        }
        mixedGapHistory.points = mixedGapPoints
        check(mixedGapHistory.points.count == 2640 && TelemetryGraph.gapStartIndices(in: mixedGapHistory.points[...]) == [1440],
              "The mixed 24 h history has one explicit level-only hour and one two-hour no-entry recording gap")
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: recordModel, history: mixedGapHistory, kind: kind, endTime: recordEnd)
            let sampled = graph.points
            let segments = TelemetryGraph.plotSegments(kind: kind, points: sampled) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(sampled.count <= TelemetryGraph.chartPointBudget,
                  "The mixed \(kind) chart stays within the 240-point budget")
            check(sampled.contains { $0.time == recordStart.addingTimeInterval(600 * 30) && $0.health == nil },
                  "The mixed \(kind) chart keeps one real level-only marker at the start of the explicit gap")
            check(segments.count == 3
                  && segments[0].first?.time == recordStart && segments[0].last?.time == recordStart.addingTimeInterval(599 * 30)
                  && segments[1].first?.time == recordStart.addingTimeInterval(720 * 30) && segments[1].last?.time == recordStart.addingTimeInterval(1439 * 30)
                  && segments[2].first?.time == recordStart.addingTimeInterval(1680 * 30) && segments[2].last?.time == recordEnd,
                  "The mixed \(kind) segments keep exact boundaries at the explicit level-only hour and the two-hour no-entry interval")
            check(segments.flatMap { $0 }.allSatisfy { sample in
                let offset = sample.time.timeIntervalSince(recordStart)
                return offset <= 599 * 30 || (offset >= 720 * 30 && offset <= 1439 * 30) || offset >= 1680 * 30
            }, "The mixed \(kind) chart plots no interpolated sample inside either gap")
            if kind == "cyclesGraph" {
                check(segments[0].allSatisfy { $0.value == 0 },
                      "The mixed cycles chart keeps the real zero-cycle run instead of treating it as absence")
            }
            let headline = graph.headline
            check(headline.value == (kind == "healthGraph" ? 91 : 2879) && !headline.lastKnown && headline.measuredAt == recordEnd,
                  "The mixed \(kind) headline names the newest measured sample after both gaps")
            for width in [408, 328] {
                let layout = chartLayout(graph, width: CGFloat(width))
                check(layout.image != nil && layout.hosted != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100,
                      "The real mixed \(kind) card renders at \(width) pt")
            }
        }
        check(mixedGapHistory.points.count == 2640 && mixedGapHistory.points.allSatisfy { !$0.breakBefore },
              "Mixed-gap sampling leaves the in-memory history untouched")
        check(!FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-recording-gap.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-dense-irregular.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-mixed-gap.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-singleton-gap.json").path),
              "The recording-gap fixtures never write history to disk")
        let recordCalls = await recordReader.callCount()
        check(recordCalls == 0 && recordFake.calls.isEmpty,
              "Recording-gap sampling and rendering add no battery-provider, helper or CLI calls")
        let gapPrintPoints = TelemetryGraph(model: recordModel, history: recordingGapHistory, kind: "healthGraph", endTime: recordEnd).points
        print("Telemetry recording gaps: threshold=\(TelemetryGraph.samplingGapInterval) rawGapStarts=\(rawGapStarts) gapSegments=\(TelemetryGraph.plotSegments(kind: "healthGraph", points: gapPrintPoints) { $0.health }.map(\.count)) densePoints=\(TelemetryGraph(model: recordModel, history: denseIrregularHistory, kind: "healthGraph", endTime: recordEnd).points.count) mixedPoints=\(TelemetryGraph(model: recordModel, history: mixedGapHistory, kind: "cyclesGraph", endTime: recordEnd).points.count) providerCalls=\(recordCalls) helperCalls=\(recordFake.calls.count)")
        // Health/Cycles chart notes: the native card must say why a line is broken using only
        // the raw selected window. The note distinguishes a recording gap (no samples at all)
        // from a contiguous stretch where snapshots omitted the field, aggregates counts on one
        // quiet line, and stays out of the full and no-data states. All fixtures are in memory.
        let noteClock = FakeClock(readoutStart)
        let noteEnd = noteClock.now
        let noteStart = noteEnd.addingTimeInterval(-3600)
        let noteReader = FixtureBatteryReader([BatterySnapshot()])
        let noteFake = FakeBackend()
        let noteModel = BatteryModel(backend: noteFake, store: StateStore(url: temp.appendingPathComponent("telemetry-note-model.json")), startPolling: false,
                                     batteryReader: { await noteReader.next() }, now: { noteClock.now })
        noteModel.state.preferences.graphMinutes = 60
        func notePoint(_ minute: Int, health: Double?, cycles: Int?) -> TelemetryPoint {
            let time = minute == 60 ? noteEnd : noteStart.addingTimeInterval(Double(minute) * 60)
            return TelemetryPoint(time: time, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                                  health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        func notePoint(_ time: Date, health: Double?, cycles: Int?) -> TelemetryPoint {
            TelemetryPoint(time: time, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                           health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        func noteHistory(_ name: String, _ points: [TelemetryPoint]) -> TelemetryHistory {
            let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry-note-\(name).json"))
            history.points = points
            return history
        }
        let gapOnlyNoteHistory = noteHistory("gap-only", (0...10).map { notePoint($0, health: 90, cycles: 0) }
                                             + (50...60).map { notePoint($0, health: 91, cycles: 1) })
        let missingOnlyNoteHistory = noteHistory("missing-only", (0...9).map { notePoint($0, health: 90, cycles: 0) }
                                                 + (10...29).map { notePoint($0, health: nil, cycles: nil) }
                                                 + (30...60).map { notePoint($0, health: 91, cycles: 1) })
        let mixedNoteHistory = noteHistory("mixed", (0...4).map { notePoint($0, health: 90, cycles: 0) }
                                           + (10...14).map { notePoint($0, health: 91, cycles: 1) }
                                           + (15...19).map { notePoint($0, health: nil, cycles: nil) }
                                           + (20...60).map { notePoint($0, health: 92, cycles: 2) })
        let allUnknownNoteHistory = noteHistory("all-unknown", (0...10).map { notePoint($0, health: nil, cycles: nil) }
                                                + (50...60).map { notePoint($0, health: nil, cycles: nil) })
        let emptyNoteHistory = noteHistory("empty", [])
        let denseNoteStart = noteEnd.addingTimeInterval(-86400)
        let denseNoGapNoteHistory = noteHistory("dense-no-gap", (0...1440).map { index in
            notePoint(denseNoteStart.addingTimeInterval(Double(index) * 60), health: 90, cycles: 0)
        })
        let boundaryNoteHistory = noteHistory("boundary", [
            notePoint(noteStart.addingTimeInterval(-600), health: 90, cycles: 0),
            notePoint(noteStart.addingTimeInterval(-540), health: nil, cycles: nil),
            notePoint(noteStart.addingTimeInterval(-300), health: 91, cycles: 1)
        ] + (0...60).map { notePoint($0, health: 92, cycles: 2) } + [
            notePoint(noteEnd.addingTimeInterval(120), health: nil, cycles: nil),
            notePoint(noteEnd.addingTimeInterval(180), health: nil, cycles: nil),
            notePoint(noteEnd.addingTimeInterval(240), health: 93, cycles: 3)
        ])
        let windowShiftNoteHistory = noteHistory("window-shift", (0...4).map { notePoint($0, health: nil, cycles: nil) }
                                                 + (10...24).map { notePoint($0, health: 90, cycles: 0) }
                                                 + (25...29).map { notePoint($0, health: nil, cycles: nil) }
                                                 + (30...60).map { notePoint($0, health: 91, cycles: 1) })
        for kind in ["healthGraph", "cyclesGraph"] {
            let field = kind == "healthGraph" ? "Health" : "Cycles"
            let expectedFirst: Double = kind == "healthGraph" ? 90 : 0
            let expectedSecond: Double = kind == "healthGraph" ? 91 : 1
            let gapGraph = TelemetryGraph(model: noteModel, history: gapOnlyNoteHistory, kind: kind, endTime: noteEnd)
            let gapNote = gapGraph.chartNote
            let gapSegments = TelemetryGraph.plotSegments(kind: kind, points: gapGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(gapNote?.text == "Chart gaps: 1 gap with no recorded samples.",
                  "The gap-only \(kind) note names the one recording gap and no missing field")
            check(gapNote?.accessibilityText == "The chart has 1 gap with no recorded samples.",
                  "The gap-only \(kind) note has the accessible sentence")
            check(gapGraph.selectedWindow.gapStarts.count == 1 && gapGraph.points.count == 22 && gapSegments.count == 2,
                  "The gap-only \(kind) fixture has one raw recording gap and two measured runs")
            check(gapSegments[0].allSatisfy { $0.value == expectedFirst } && gapSegments[1].allSatisfy { $0.value == expectedSecond },
                  "The gap-only \(kind) chart keeps only measured values, including a real zero")
            check(gapGraph.headline.value == (kind == "healthGraph" ? 91 : 1) && !gapGraph.headline.lastKnown,
                  "The gap-only \(kind) headline stays the newest measured value")
            check(gapNote?.text.contains(field) == false,
                  "The gap-only \(kind) note does not blame a missing field")
            let missingGraph = TelemetryGraph(model: noteModel, history: missingOnlyNoteHistory, kind: kind, endTime: noteEnd)
            let missingNote = missingGraph.chartNote
            let missingSegments = TelemetryGraph.plotSegments(kind: kind, points: missingGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(missingNote?.text == "Chart gaps: 1 stretch where snapshots didn't report \(field).",
                  "The missing-field-only \(kind) note names the one omitted-field stretch")
            check(missingNote?.accessibilityText == "The chart has 1 stretch where snapshots didn't report \(field).",
                  "The missing-field-only \(kind) note has the accessible sentence")
            check(missingGraph.selectedWindow.gapStarts.isEmpty && missingGraph.points.count == 61 && missingSegments.count == 2,
                  "The missing-field-only \(kind) fixture has no raw recording gap and two measured runs")
            check(missingSegments[0].allSatisfy { $0.value == expectedFirst } && missingSegments[1].allSatisfy { $0.value == expectedSecond },
                  "The missing-field-only \(kind) chart splits at absence and keeps measured values")
            check(missingNote?.text.contains("with no recorded samples") == false,
                  "The missing-field-only \(kind) note does not blame a recording gap")
            let mixedGraph = TelemetryGraph(model: noteModel, history: mixedNoteHistory, kind: kind, endTime: noteEnd)
            let mixedNote = mixedGraph.chartNote
            let mixedSegments = TelemetryGraph.plotSegments(kind: kind, points: mixedGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(mixedNote?.text == "Chart gaps: 1 gap with no recorded samples; 1 stretch where snapshots didn't report \(field).",
                  "The mixed \(kind) note names both causes on one line")
            check(mixedNote?.accessibilityText == "The chart has 1 gap with no recorded samples and 1 stretch where snapshots didn't report \(field).",
                  "The mixed \(kind) note joins both causes in the accessible sentence")
            check(mixedGraph.selectedWindow.gapStarts.count == 1 && mixedGraph.points.count == 56 && mixedSegments.count == 3,
                  "The mixed \(kind) fixture keeps both causes and three measured runs")
            check(mixedSegments[0].allSatisfy { $0.value == expectedFirst } && mixedSegments[1].allSatisfy { $0.value == expectedSecond }
                  && mixedSegments[2].allSatisfy { $0.value == (kind == "healthGraph" ? 92 : 2) },
                  "The mixed \(kind) chart keeps every measured run and no interpolated value")
            let unknownGraph = TelemetryGraph(model: noteModel, history: allUnknownNoteHistory, kind: kind, endTime: noteEnd)
            let unknownHeadline = unknownGraph.headline
            let unknownSegments = TelemetryGraph.plotSegments(kind: kind, points: unknownGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(unknownGraph.chartNote == nil && unknownGraph.selectedWindow.gapStarts.count == 1 && unknownGraph.points.count == 22,
                  "The all-unknown \(kind) window has a recording gap but shows no line-break note")
            check(unknownGraph.headlineEmptyText(unknownHeadline) == (kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window")
                  && unknownSegments.isEmpty,
                  "The all-unknown \(kind) window keeps the exact no-data wording and plots no invented segment")
            let emptyGraph = TelemetryGraph(model: noteModel, history: emptyNoteHistory, kind: kind, endTime: noteEnd)
            let emptyHeadline = emptyGraph.headline
            check(emptyGraph.selectedWindow.points.isEmpty && emptyGraph.points.isEmpty && emptyGraph.chartNote == nil,
                  "A fully empty \(kind) history shows no chart note")
            check(emptyGraph.headlineEmptyText(emptyHeadline) == (kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"),
                  "A fully empty \(kind) history keeps the exact no-data wording")
        }
        let levelNoteGraph = TelemetryGraph(model: noteModel, history: gapOnlyNoteHistory, kind: "levelGraph", endTime: noteEnd)
        let powerNoteGraph = TelemetryGraph(model: noteModel, history: gapOnlyNoteHistory, kind: "powerGraph", endTime: noteEnd)
        check(levelNoteGraph.chartNote?.text == "Chart gaps: 1 gap with no recorded samples." && powerNoteGraph.chartNote == nil,
              "Level shows the recording-gap note; power charts never show a chart note")
        noteModel.state.preferences.graphMinutes = 1440
        for kind in ["healthGraph", "cyclesGraph"] {
            let denseGraph = TelemetryGraph(model: noteModel, history: denseNoGapNoteHistory, kind: kind, endTime: noteEnd)
            let denseSegments = TelemetryGraph.plotSegments(kind: kind, points: denseGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(denseGraph.selectedWindow.gapStarts.isEmpty && denseGraph.chartNote == nil,
                  "A dense 24 h \(kind) window with no gaps shows no chart note")
            check(denseGraph.points.count <= TelemetryGraph.chartPointBudget && denseSegments.count == 1 && denseSegments[0].count == denseGraph.points.count,
                  "The dense no-gap \(kind) chart stays one smooth segment within budget")
            check(denseSegments[0].allSatisfy { $0.value == (kind == "healthGraph" ? 90 : 0) },
                  "The dense no-gap \(kind) chart keeps every measured value, including a real zero cycle count")
            check(denseGraph.headline.value == (kind == "healthGraph" ? 90 : 0) && !denseGraph.headline.lastKnown,
                  "The dense no-gap \(kind) headline stays measured")
        }
        noteModel.state.preferences.graphMinutes = 60
        for kind in ["healthGraph", "cyclesGraph"] {
            let boundaryGraph = TelemetryGraph(model: noteModel, history: boundaryNoteHistory, kind: kind, endTime: noteEnd)
            check(TelemetryGraph.gapStartIndices(in: boundaryNoteHistory.points[...]).contains(2),
                  "The boundary \(kind) fixture has a raw gap before the selected window")
            check(boundaryGraph.selectedWindow.gapStarts.isEmpty && boundaryGraph.selectedWindow.points.count == 61 && boundaryGraph.chartNote == nil,
                  "The boundary \(kind) note ignores a gap and missing field outside the selected window")
            let field = kind == "healthGraph" ? "Health" : "Cycles"
            let wideGraph = TelemetryGraph(model: noteModel, history: windowShiftNoteHistory, kind: kind, endTime: noteEnd)
            check(wideGraph.chartNote?.text == "Chart gaps: 1 gap with no recorded samples; 2 stretches where snapshots didn't report \(field).",
                  "The 60-minute \(kind) note counts both causes inside the selected window")
            noteModel.state.preferences.graphMinutes = 15
            let narrowGraph = TelemetryGraph(model: noteModel, history: windowShiftNoteHistory, kind: kind, endTime: noteEnd)
            check(narrowGraph.selectedWindow.points.count == 16 && narrowGraph.chartNote == nil,
                  "The 15-minute \(kind) note follows the selected window and drops breaks outside it")
            noteModel.state.preferences.graphMinutes = 60
            let alternatingNoteGraph = TelemetryGraph(model: alternatingModel, history: alternatingHistory, kind: kind, endTime: alternatingNow)
            let alternatingNote = alternatingNoteGraph.chartNote
            check(alternatingNote?.text == "Chart gaps: 720 stretches where snapshots didn't report \(field).",
                  "The alternating 24 h \(kind) note aggregates 720 raw missing-field stretches into one line")
            check((alternatingNote?.text.contains("\n") ?? true) == false && (alternatingNote?.text.count ?? 999) < 120,
                  "The alternating 24 h \(kind) note stays one bounded line instead of one row per gap")
        }
        noteModel.state.preferences.graphMinutes = 60
        let noteRenderScenarios: [(String, TelemetryHistory)] = [
            ("gap-only", gapOnlyNoteHistory), ("missing-field-only", missingOnlyNoteHistory), ("mixed", mixedNoteHistory),
            ("all-unknown", allUnknownNoteHistory), ("empty", emptyNoteHistory)
        ]
        var noteRenders = 0
        for (name, history) in noteRenderScenarios {
            for kind in ["healthGraph", "cyclesGraph"] {
                let graph = TelemetryGraph(model: noteModel, history: history, kind: kind, endTime: noteEnd)
                for width in [408, 328] {
                    let layout = chartLayout(graph, width: CGFloat(width))
                    noteRenders += 1
                    check(layout.image != nil && layout.hosted != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100,
                          "The real \(kind) card with the \(name) note state renders at \(width) pt")
                }
            }
        }
        check(noteRenders == 20, "Every chart-note state renders both metrics at both widths")
        let noteCalls = await noteReader.callCount()
        check(noteCalls == 0 && noteFake.calls.isEmpty,
              "Chart-note computation and rendering add no battery-provider, helper or CLI calls")
        check(!FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-gap-only.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-missing-only.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-mixed.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-all-unknown.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-empty.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-dense-no-gap.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-boundary.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-window-shift.json").path),
              "The chart-note fixtures never write history to disk")
        let noteGapText = TelemetryGraph(model: noteModel, history: gapOnlyNoteHistory, kind: "healthGraph", endTime: noteEnd).chartNote?.text ?? "none"
        let noteMissingText = TelemetryGraph(model: noteModel, history: missingOnlyNoteHistory, kind: "healthGraph", endTime: noteEnd).chartNote?.text ?? "none"
        let noteMixedText = TelemetryGraph(model: noteModel, history: mixedNoteHistory, kind: "healthGraph", endTime: noteEnd).chartNote?.text ?? "none"
        let noteAlternatingText = TelemetryGraph(model: alternatingModel, history: alternatingHistory, kind: "healthGraph", endTime: alternatingNow).chartNote?.text ?? "none"
        print("Telemetry chart notes: gap=\"\(noteGapText)\" missing=\"\(noteMissingText)\" mixed=\"\(noteMixedText)\" alternating=\"\(noteAlternatingText)\" renders=\(noteRenders) providerCalls=\(noteCalls) helperCalls=\(noteFake.calls.count)")
        // Historical sample inspection: opt-in, exact raw samples from the selected window (never
        // the thinned chart points), exact timestamps, an honest no-sample gap, and an honest
        // "did not report" for a sample that omitted the metric. Every fixture is in memory and
        // no provider, helper or history write is involved.
        let inspectClock = FakeClock(readoutStart)
        let inspectEnd = inspectClock.now
        let inspectStart = inspectEnd.addingTimeInterval(-3600)
        let inspectReader = FixtureBatteryReader([BatterySnapshot()])
        let inspectFake = FakeBackend()
        let inspectModel = BatteryModel(backend: inspectFake, store: StateStore(url: temp.appendingPathComponent("telemetry-inspect-model.json")), startPolling: false,
                                        batteryReader: { await inspectReader.next() }, now: { inspectClock.now })
        inspectModel.state.preferences.graphMinutes = 60
        inspectModel.state.preferences.temperatureFahrenheit = false
        func inspectPoint(_ minute: Int, health: Double? = 90, cycles: Int? = 0, percent: Double = 60,
                          temperature: Double? = 30, batteryWatts: Double = -10, systemWatts: Double? = nil) -> TelemetryPoint {
            let time = minute == 60 ? inspectEnd : inspectStart.addingTimeInterval(Double(minute) * 60)
            return TelemetryPoint(time: time, percent: percent, temperature: temperature, batteryWatts: batteryWatts,
                                  systemWatts: systemWatts, health: health, cycles: cycles,
                                  healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        let inspectPoints = [
            inspectPoint(0, health: 90, cycles: 0, percent: 60, temperature: 30, batteryWatts: -10),
            inspectPoint(1, health: 91, cycles: 1, percent: 61, temperature: nil, batteryWatts: -11),
            inspectPoint(2, health: nil, cycles: nil, percent: 62, temperature: 31, batteryWatts: 12),
            inspectPoint(3, health: 93, cycles: 0, percent: 63, temperature: 0, batteryWatts: -5, systemWatts: 8),
            inspectPoint(4, health: nil, cycles: 0, percent: 64, temperature: 32, batteryWatts: 12, systemWatts: -3),
            inspectPoint(5, health: 95, cycles: 5, percent: 65, temperature: 33, batteryWatts: -14),
            inspectPoint(20, health: 96, cycles: 6, percent: 66, temperature: 34, batteryWatts: -15),
            inspectPoint(21, health: nil, cycles: nil, percent: 67, temperature: nil, batteryWatts: -16),
            inspectPoint(22, health: 97, cycles: 7, percent: 0, temperature: 35, batteryWatts: -17),
            inspectPoint(55, health: 98, cycles: 8, percent: 68, temperature: 36, batteryWatts: -18),
            inspectPoint(60, health: 99, cycles: 9, percent: 69, temperature: 37, batteryWatts: -19)
        ]
        let inspectHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-inspect-sparse.json"))
        inspectHistory.points = inspectPoints
        let inspectHealthGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd)
        let inspectCycleGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "cyclesGraph", endTime: inspectEnd)
        let inspectLevelGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "levelGraph", endTime: inspectEnd)
        let inspectTempGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "temperatureGraph", endTime: inspectEnd)
        let inspectPowerGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "powerGraph", endTime: inspectEnd)
        let inspectWindow = inspectHealthGraph.selectedWindow.points
        check(inspectWindow.count == inspectPoints.count && inspectWindow.first?.time == inspectPoints.first?.time
              && inspectWindow.last?.time == inspectPoints.last?.time,
              "The inspection fixture's raw window keeps every stored sample exactly")
        check(inspectHealthGraph.activeInspection == nil && !inspectHealthGraph.isInspecting
              && inspectHealthGraph.inspectionReadout == nil && inspectHealthGraph.inspectionMarker == nil,
              "A telemetry chart starts without an inspection marker or readout")
        check(ChartInspection.step(in: inspectWindow, from: nil, by: -1) == inspectPoints.last?.time
              && ChartInspection.step(in: inspectWindow, from: nil, by: 1) == inspectPoints.last?.time,
              "Starting inspection lands on the newest raw sample for either direction")
        check(ChartInspection.step(in: inspectWindow, from: inspectPoints[5].time, by: -1) == inspectPoints[4].time
              && ChartInspection.step(in: inspectWindow, from: inspectPoints[5].time, by: 1) == inspectPoints[6].time,
              "Previous and next step to the adjacent raw samples, including a sample that omitted the metric")
        check(ChartInspection.step(in: inspectWindow, from: inspectPoints[0].time, by: -1) == nil
              && ChartInspection.step(in: inspectWindow, from: inspectPoints[10].time, by: 1) == nil,
              "Inspection stops at the oldest and newest raw sample instead of wrapping")
        let gapTarget = ChartInspection.target(in: inspectWindow, at: inspectStart.addingTimeInterval(12 * 60))
        let gapReadout = TelemetryGraph.inspectionReadout(kind: "healthGraph", target: gapTarget, window: inspectWindow) { $0.health }
        check(gapTarget == .gap(start: inspectPoints[5].time, end: inspectPoints[6].time)
              && gapReadout?.content == .gap(start: inspectPoints[5].time, end: inspectPoints[6].time)
              && gapReadout?.time == nil && gapReadout?.ordinal == nil,
              "Pointing into the 15-minute no-sample interval resolves to the exact gap, not either sample")
        check(gapReadout.map { inspectHealthGraph.inspectionValueText($0) } == "No sample recorded"
              && gapReadout.map { inspectHealthGraph.inspectionDetailText($0) }?.contains("no recorded samples") == true
              && gapReadout.map { inspectHealthGraph.inspectionAccessibilityText($0) }?.contains("No sample between") == true,
              "A gap readout says there is no sample and shows no value")
        check(!(gapReadout.map { inspectHealthGraph.inspectionValueText($0) } ?? "").contains("95"),
              "A gap readout never borrows the value of the sample before it")
        check(ChartInspection.target(in: inspectWindow, at: inspectStart.addingTimeInterval(20)) == .sample(time: inspectPoints[0].time)
              && ChartInspection.target(in: inspectWindow, at: inspectStart.addingTimeInterval(40)) == .sample(time: inspectPoints[1].time)
              && ChartInspection.target(in: inspectWindow, at: inspectPoints[1].time) == .sample(time: inspectPoints[1].time),
              "Pointer inspection resolves to the nearest exact raw sample inside a normal sampling interval")
        let missingHealth = TelemetryGraph.inspectionReadout(kind: "healthGraph", target: .sample(time: inspectPoints[2].time), window: inspectWindow) { $0.health }!
        check(missingHealth.content == .notReported(field: "Health") && missingHealth.time == inspectPoints[2].time
              && missingHealth.ordinal == 3 && missingHealth.count == inspectPoints.count,
              "A sample that omitted Health keeps its own exact timestamp and ordinal")
        check(inspectHealthGraph.inspectionValueText(missingHealth) == "Did not report Health"
              && inspectHealthGraph.inspectionDetailText(missingHealth) == inspectHealthGraph.inspectionStamp(inspectPoints[2].time) + " · sample 3 of 11"
              && inspectHealthGraph.inspectionAccessibilityText(missingHealth) == "Sample at " + inspectPoints[2].time.formatted(date: .abbreviated, time: .standard) + " did not report Health.",
              "A missing Health sample shows the exact time and says the field was not reported")
        check(!inspectHealthGraph.inspectionValueText(missingHealth).contains("90")
              && !inspectHealthGraph.inspectionAccessibilityText(missingHealth).contains("90 %"),
              "A missing Health sample never shows an older measured value")
        let missingCycles = TelemetryGraph.inspectionReadout(kind: "cyclesGraph", target: .sample(time: inspectPoints[2].time), window: inspectWindow) { $0.cycles.map(Double.init) }!
        check(missingCycles.content == .notReported(field: "Cycles") && inspectCycleGraph.inspectionValueText(missingCycles) == "Did not report Cycles",
              "A sample that omitted Cycles says so instead of showing a zero")
        let zeroCycles = TelemetryGraph.inspectionReadout(kind: "cyclesGraph", target: .sample(time: inspectPoints[3].time), window: inspectWindow) { $0.cycles.map(Double.init) }!
        check(zeroCycles.content == .measured(0) && inspectCycleGraph.inspectionValueText(zeroCycles) == "0 Cycles"
              && zeroCycles.time == inspectPoints[3].time,
              "A real zero CycleCount is a measured inspection value, not absence")
        let zeroLevel = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: inspectPoints[8].time), window: inspectWindow) { $0.percent }!
        check(zeroLevel.content == .measured(0) && inspectLevelGraph.inspectionValueText(zeroLevel) == "0 %",
              "A true zero battery percentage is a measured inspection value")
        let missingTemp = TelemetryGraph.inspectionReadout(kind: "temperatureGraph", target: .sample(time: inspectPoints[1].time), window: inspectWindow) { $0.temperature }!
        let zeroTemp = TelemetryGraph.inspectionReadout(kind: "temperatureGraph", target: .sample(time: inspectPoints[3].time), window: inspectWindow) { $0.temperature }!
        check(missingTemp.content == .notReported(field: "Temperature") && inspectTempGraph.inspectionValueText(missingTemp) == "Did not report Temperature"
              && zeroTemp.content == .measured(0) && inspectTempGraph.inspectionValueText(zeroTemp) == "0.0 °C",
              "An unreported temperature stays absent while a measured 0 °C stays measured")
        let dischargePower = TelemetryGraph.inspectionReadout(kind: "powerGraph", target: .sample(time: inspectPoints[0].time), window: inspectWindow) { $0.consumptionWatts }!
        let chargingPower = TelemetryGraph.inspectionReadout(kind: "powerGraph", target: .sample(time: inspectPoints[2].time), window: inspectWindow) { $0.consumptionWatts }!
        let systemPower = TelemetryGraph.inspectionReadout(kind: "powerGraph", target: .sample(time: inspectPoints[3].time), window: inspectWindow) { $0.consumptionWatts }!
        let rejectedPower = TelemetryGraph.inspectionReadout(kind: "powerGraph", target: .sample(time: inspectPoints[4].time), window: inspectWindow) { $0.consumptionWatts }!
        check(dischargePower.content == .measured(10) && inspectPowerGraph.inspectionValueText(dischargePower) == "10.0 W",
              "A negative cell wattage is inspected as the measured discharge rate")
        check(chargingPower.content == .notReported(field: "Power") && systemPower.content == .measured(8)
              && rejectedPower.content == .notReported(field: "Power"),
              "Charge power and a negative system reading are not presented as measured consumption")
        // The chart's selection is revalidated against the raw window on every render and cleared
        // when the range changes, so a sample outside the new window cannot reappear later.
        let wideSelection = ChartInspectionSelection(metric: "healthGraph", time: inspectPoints[0].time)
        let wideInspectGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd, inspection: wideSelection)
        check(wideInspectGraph.activeInspection == wideSelection && wideInspectGraph.inspectionReadout?.time == inspectPoints[0].time
              && wideInspectGraph.isInspecting,
              "An injected selection is active while the raw window contains its exact sample")
        inspectModel.state.preferences.graphMinutes = 15
        let narrowInspectGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd, inspection: wideSelection)
        check(narrowInspectGraph.activeInspection == nil && narrowInspectGraph.inspectionReadout == nil && narrowInspectGraph.inspectionMarker == nil,
              "A selection whose sample left the 15-minute window is cleared instead of retargeted")
        let keptSelection = ChartInspectionSelection(metric: "healthGraph", time: inspectPoints[9].time)
        let keptInspectGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd, inspection: keptSelection)
        check(keptInspectGraph.activeInspection == keptSelection && keptInspectGraph.inspectionReadout?.time == inspectPoints[9].time,
              "A selection whose exact sample remains in the narrower window stays active")
        inspectModel.state.preferences.graphMinutes = 60
        let wrongMetric = ChartInspectionSelection(metric: "cyclesGraph", time: inspectPoints[0].time)
        let wrongMetricGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd, inspection: wrongMetric)
        check(wrongMetricGraph.activeInspection == nil && wrongMetricGraph.inspectionReadout == nil,
              "A selection made for another metric is cleared instead of being applied to this chart")
        // Dense history: 12,000 raw samples, a 240-point chart. Inspection must resolve a sample the
        // sampler dropped, using a bounded number of comparisons rather than scanning the window.
        let denseInspectStart = inspectEnd.addingTimeInterval(-(24 * 60 * 60 - 60))
        var denseInspectPoints: [TelemetryPoint] = []
        denseInspectPoints.reserveCapacity(12000)
        for index in 0..<12000 {
            denseInspectPoints.append(TelemetryPoint(time: denseInspectStart.addingTimeInterval(Double(index) * 7),
                                                     percent: 50, temperature: nil, batteryWatts: -10, systemWatts: nil,
                                                     health: 90, cycles: index % 7, healthAvailable: true, cyclesAvailable: true, plugged: nil))
        }
        let denseInspectHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-inspect-dense.json"))
        denseInspectHistory.points = denseInspectPoints
        inspectModel.state.preferences.graphMinutes = 1440
        let denseInspectGraph = TelemetryGraph(model: inspectModel, history: denseInspectHistory, kind: "cyclesGraph", endTime: inspectEnd)
        let denseWindow = denseInspectGraph.selectedWindow.points
        let omittedDense = denseInspectPoints[1]
        check(denseWindow.count == 12000 && denseInspectGraph.points.count <= TelemetryGraph.chartPointBudget,
              "The dense inspection fixture keeps 12,000 raw samples while the chart stays within its point budget")
        check(!denseInspectGraph.points.contains { $0.time == omittedDense.time },
              "The chart sampler omits the dense sample used by the inspection lookup")
        var denseProbes = 0
        let denseIndex = ChartInspection.sampleIndex(in: denseWindow, at: omittedDense.time, probe: { denseProbes += 1 })
        let denseReadout = TelemetryGraph.inspectionReadout(kind: "cyclesGraph", target: .sample(time: omittedDense.time), window: denseWindow) { $0.cycles.map(Double.init) }
        check(denseIndex == 1 && denseProbes <= 16 && denseReadout?.content == .measured(1)
              && denseReadout?.ordinal == 2 && denseReadout?.count == 12000,
              "Inspection resolves the raw dense sample in a bounded number of comparisons, not a scan")
        var stepProbes = 0
        let denseStepBack = ChartInspection.step(in: denseWindow, from: denseInspectPoints[6000].time, by: -1, probe: { stepProbes += 1 })
        check(denseStepBack == denseInspectPoints[5999].time && stepProbes <= 16,
              "Stepping through dense history is also bounded")
        // Out-of-inspection chart equality is unchanged; a marker or pointer mode changes it only
        // when it actually changes, never because the parent rebuilt the closure.
        let inspectSegments = TelemetryGraph.plotSegments(kind: "healthGraph", points: inspectHistory.points) { $0.health }
        let baseChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true)
        let sameChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true)
        let markedChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true,
                                         inspected: ChartInspectionMarker(time: inspectPoints[0].time, value: 90))
        let sameMarkedChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true,
                                             inspected: ChartInspectionMarker(time: inspectPoints[0].time, value: 90))
        let interactiveChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true,
                                              inspected: ChartInspectionMarker(time: inspectPoints[0].time, value: 90), interactive: true, onPointerTime: { _ in })
        let otherInteractiveChart = TelemetryChart(segments: inspectSegments, title: "value", color: .red, domain: inspectStart...inspectEnd, plotsIsolatedPoints: true,
                                                   inspected: ChartInspectionMarker(time: inspectPoints[0].time, value: 90), interactive: true, onPointerTime: { _ in })
        check(baseChart == sameChart && baseChart.inspected == nil,
              "An uninspected chart keeps its previous Equatable inputs")
        check(markedChart != baseChart && markedChart == sameMarkedChart && interactiveChart == otherInteractiveChart && interactiveChart != markedChart,
              "Inspection changes chart equality only when the marker or pointer mode changes, not when the closure is rebuilt")
        let inspectedHealthGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd,
                                                  inspection: ChartInspectionSelection(metric: "healthGraph", time: inspectPoints[0].time))
        let plainHealthGraph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: "healthGraph", endTime: inspectEnd)
        let inspectCSV = InsightsMath.telemetryCSV(inspectHistory.points)
        let inspectExport = InsightsMath.telemetryExportSelection(inspectHistory.points, range: .oneHour, now: inspectEnd)
        check(inspectedHealthGraph.headline == plainHealthGraph.headline && inspectedHealthGraph.chartNote == plainHealthGraph.chartNote
              && inspectedHealthGraph.points.map(\.time) == plainHealthGraph.points.map(\.time),
              "The latest headline, gap legend and plotted samples stay independent of inspection")
        check(inspectExport.points.count == inspectHistory.points.count && InsightsMath.telemetryCSV(inspectExport.points) == inspectCSV
              && SailingBand.range(upper: 80, delta: 5) == 75...80,
              "The range-aware CSV and sailing band stay independent of inspection")
        // Real hosted cards: the active bar must fit both widths, and a range change must clear it
        // rather than resurrect the old anchor when the wider range returns.
        for kind in ["healthGraph", "cyclesGraph"] {
            let graph = TelemetryGraph(model: inspectModel, history: inspectHistory, kind: kind, endTime: inspectEnd,
                                       inspection: ChartInspectionSelection(metric: kind, time: inspectPoints[2].time))
            let normal = chartLayout(graph, width: 408)
            let narrow = chartLayout(graph, width: 328)
            check(normal.image != nil && normal.hosted != nil && normal.size.width <= 408 && normal.size.height > 100,
                  "The real \(kind) card renders its active inspection bar at normal width")
            check(narrow.image != nil && narrow.hosted != nil && narrow.size.width <= 328 && narrow.size.height > 100,
                  "The real \(kind) card renders its active inspection bar at narrow width")
            check(graph.activeInspection != nil && graph.inspectionReadout?.content == .notReported(field: kind == "healthGraph" ? "Health" : "Cycles"),
                  "The hosted \(kind) selection resolves to the exact sample that omitted its metric")
            print("Telemetry inspection render \(kind): normal=\(normal.size.width)x\(normal.size.height) narrow=\(narrow.size.width)x\(narrow.size.height) value=\"\(graph.inspectionReadout.map { graph.inspectionValueText($0) } ?? "none")\"")
        }
        let gapBarView = ChartInspectionBar(valueText: inspectHealthGraph.inspectionValueText(gapReadout!),
                                            detailText: inspectHealthGraph.inspectionDetailText(gapReadout!),
                                            accessibilityText: inspectHealthGraph.inspectionAccessibilityText(gapReadout!),
                                            canPrevious: true, canNext: false, onPrevious: {}, onNext: {}, onEnd: {}).frame(width: 292)
        let (gapBarWindow, gapBarHosting) = hostedWindow(gapBarView, size: NSSize(width: 292, height: 120))
        gapBarHosting.layoutSubtreeIfNeeded()
        let gapBarFit = gapBarHosting.fittingSize
        let gapBarRenderer = ImageRenderer(content: gapBarView)
        gapBarRenderer.scale = 1
        let gapBarImage = gapBarRenderer.nsImage
        let gapBarHosted = hostedImage(gapBarHosting)
        gapBarWindow.orderOut(nil)
        check(gapBarImage != nil && gapBarHosted != nil && gapBarFit.width <= 292 && gapBarFit.height > 0,
              "The no-sample inspection bar renders inside the narrow card content width")
        inspectModel.state.preferences.graphMinutes = 60
        let transitionHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-inspect-transition.json"))
        transitionHistory.points = (0...60).map { inspectPoint($0, health: 90, cycles: 0) }
        let inspectTransitionGraph = TelemetryGraph(model: inspectModel, history: transitionHistory, kind: "healthGraph", endTime: inspectEnd,
                                                    inspection: ChartInspectionSelection(metric: "healthGraph", time: inspectStart))
        let transitionView = inspectTransitionGraph.frame(width: 328)
        let (transitionWindow, transitionHosting) = hostedWindow(transitionView, size: NSSize(width: 328, height: 900))
        transitionHosting.layoutSubtreeIfNeeded()
        let activeHeight = transitionHosting.fittingSize.height
        inspectModel.state.preferences.graphMinutes = 15
        spinMainRunLoop(0.4)
        transitionHosting.layoutSubtreeIfNeeded()
        let clearedHeight = transitionHosting.fittingSize.height
        inspectModel.state.preferences.graphMinutes = 60
        spinMainRunLoop(0.4)
        transitionHosting.layoutSubtreeIfNeeded()
        let restoredHeight = transitionHosting.fittingSize.height
        transitionWindow.orderOut(nil)
        let plainTransition = TelemetryGraph(model: inspectModel, history: transitionHistory, kind: "healthGraph", endTime: inspectEnd)
        let plainTransitionLayout = chartLayout(plainTransition, width: 328)
        check(activeHeight > clearedHeight && abs(clearedHeight - plainTransitionLayout.size.height) < 1,
              "Changing the range clears the active inspection bar back to the plain card height")
        check(abs(restoredHeight - clearedHeight) < 1,
              "Returning to the wider range does not resurrect a selection cleared by the range change")
        let inspectCalls = await inspectReader.callCount()
        check(inspectHistory.points.count == inspectPoints.count && inspectHistory.points.map(\.time) == inspectPoints.map(\.time)
              && inspectHistory.points.allSatisfy { !$0.breakBefore }
              && denseInspectHistory.points.count == 12000,
              "Inspection and stepping leave the in-memory history untouched")
        check(inspectCalls == 0 && inspectFake.calls.isEmpty,
              "Inspection, stepping and rendering add no battery-provider, helper or CLI calls")
        check(!FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-inspect-sparse.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-inspect-dense.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-inspect-transition.json").path),
              "The inspection fixtures never write history to disk")
        print("Telemetry inspection: raw=\(inspectWindow.count) gap=\"\(gapReadout.map { inspectHealthGraph.inspectionValueText($0) } ?? "none")\" missingHealth=\"\(inspectHealthGraph.inspectionValueText(missingHealth))\" denseRaw=\(denseWindow.count) denseChart=\(denseInspectGraph.points.count) probes=\(denseProbes) stepProbes=\(stepProbes) heights=\(activeHeight)/\(clearedHeight)/\(restoredHeight) providerCalls=\(inspectCalls) helperCalls=\(inspectFake.calls.count)")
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
        // Stale generation through the model: a pre-transition failure cannot mark a newer
        // post-transition success as failed, and a late pre-transition failure cannot reappear
        // after that success. Both surfaces must stay on the newer sample and outcome.
        let staleClock = FakeClock(readoutStart)
        let staleReader = HeldBatteryReader([BatterySnapshot(), unpluggedReading])
        let staleFake = FakeBackend()
        let staleModel = BatteryModel(backend: staleFake, store: StateStore(url: temp.appendingPathComponent("readout-stale-generation.json")), startPolling: false, batteryReader: { await staleReader.next() }, now: { staleClock.now })
        staleModel.showReadoutForChecks()
        staleModel.recordBatterySnapshot(pluggedReading, at: readoutStart)
        let staleBar = StatusBarController(model: staleModel)
        staleModel.noteReadoutEvent(.wake, at: readoutStart.addingTimeInterval(1))
        staleClock.advance(2)
        let staleFailureTask = Task { await staleModel.retryBatteryRead() }
        var staleFailureWaits = 0
        while await staleReader.callCount() < 1 && staleFailureWaits < 200 { staleFailureWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        await staleReader.release()
        _ = await staleFailureTask.value
        let staleFailureCalls = await staleReader.callCount()
        check(staleModel.readoutAttemptFailed && staleModel.readoutStatus(now: staleClock.now) == .delayed && staleModel.readout.snapshot == pluggedReading && staleModel.readout.lastSuccessfulAt == readoutStart,
              "A post-wake failure is explicit while the pre-event sample stays delayed")
        let staleModelAttemptTime = staleModel.readout.lastAttemptAt
        staleModel.recordBatterySnapshot(unpluggedReading, at: readoutStart.addingTimeInterval(0.5), generation: 0)
        check(staleModel.readoutAttemptFailed && staleModel.readout.lastAttemptAt == staleModelAttemptTime && staleModel.readout.snapshot == pluggedReading && staleModel.readout.lastSuccessfulAt == readoutStart,
              "A late pre-transition success cannot clear the newer post-wake failure")
        staleBar.update()
        check((staleBar.menuBarToolTip ?? "").contains("Battery reading delayed after wake") && (staleBar.menuBarToolTip ?? "").contains("latest refresh failed") && staleModel.readoutLine(now: staleClock.now).contains("latest refresh failed") && ImageRenderer(content: BatteryReadoutLine(model: staleModel).frame(width: 360)).nsImage != nil,
              "Both surfaces show the delayed sample and failed latest refresh after the stale success")
        staleClock.advance(1)
        let staleSuccessTask = Task { await staleModel.retryBatteryRead() }
        var staleSuccessWaits = 0
        while await staleReader.callCount() < 2 && staleSuccessWaits < 200 { staleSuccessWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        await staleReader.release()
        _ = await staleSuccessTask.value
        let staleSuccessCalls = await staleReader.callCount()
        check(staleSuccessCalls == 2 && !staleModel.readoutAttemptFailed && staleModel.readoutStatus(now: staleClock.now) == .current && staleModel.readout.snapshot == unpluggedReading && staleModel.readout.lastSuccessfulAt == readoutStart.addingTimeInterval(3) && staleModel.readout.eventAwaitingRefresh == nil,
              "The post-wake success clears the failure, event and retained pre-event sample")
        staleModel.recordBatterySnapshot(BatterySnapshot(), at: readoutStart.addingTimeInterval(4), generation: 0)
        check(!staleModel.readoutAttemptFailed && staleModel.readout.snapshot == unpluggedReading && staleModel.readout.lastSuccessfulAt == readoutStart.addingTimeInterval(3) && !staleModel.readoutLine(now: staleClock.now).contains("latest refresh failed"),
              "A late pre-transition failure cannot clobber the newer post-transition success")
        staleBar.update()
        check((staleBar.menuBarToolTip ?? "").contains("Battery reading current") && !(staleBar.menuBarToolTip ?? "").contains("latest refresh failed") && !staleBar.makeContextMenu().items.contains { $0.action == #selector(StatusBarController.retryBatteryReading) },
              "The menu bar stays on the newer success and does not offer Retry")
        check(staleFake.calls.isEmpty, "The stale-generation checks perform no helper or CLI calls")
        print("Stale generation provider calls: failure=\(staleFailureCalls) success=\(staleSuccessCalls) total=\(staleSuccessCalls)")
        let visibleReader = FixtureBatteryReader([pluggedReading])
        let visibleModel = BatteryModel(backend: FakeBackend(), store: StateStore(url: temp.appendingPathComponent("readout-visible.json")), startPolling: false, batteryReader: { await visibleReader.next() })
        visibleModel.popoverShown = true
        let revisionBeforeRead = visibleModel.readoutRevision
        let visibleReading = await visibleModel.refreshBatteryReadout()
        check(visibleReading == pluggedReading && visibleModel.readoutRevision > revisionBeforeRead
              && visibleModel.readoutStatus() == .current, "A visible popover is invalidated when a read lands")
        visibleModel.popoverShown = false
        var state = SavedState(); state.preferences.target = 65; state.schedules = [task]
        try store.save(state); let restored = try store.load()
        check(restored.preferences.target == 65 && restored.schedules == [task], "Atomic settings and schedule persistence")
        let damagedSettingsURL = temp.appendingPathComponent("damaged-state.json")
        let damagedSettings = Data(#"{"preferences":"repairs pending""#.utf8)
        try damagedSettings.write(to: damagedSettingsURL)
        let compromisedModel = BatteryModel(backend: FakeBackend(), store: StateStore(url: damagedSettingsURL), startPolling: false)
        compromisedModel.state.preferences.target = 90
        compromisedModel.persist()
        let untouchedSettings = try Data(contentsOf: damagedSettingsURL)
        check(untouchedSettings == damagedSettings, "An ordinary save must preserve an unreadable settings file")
        let earlierBackup = damagedSettingsURL.appendingPathExtension("before-reset")
        let earlierContents = Data("prior backup".utf8)
        try earlierContents.write(to: earlierBackup)
        compromisedModel.resetSettings()
        let recoveredSettings = try StateStore(url: damagedSettingsURL).load()
        let currentBackup = try FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("damaged-state.json.before-reset-") }
        let previousBackupContents = try Data(contentsOf: earlierBackup)
        let currentBackupContents = try currentBackup.map { try Data(contentsOf: $0) }
        check(recoveredSettings.preferences.target == 90 && currentBackupContents == damagedSettings && previousBackupContents == earlierContents,
              "An explicit reset recovers unreadable settings and keeps both backups")
        let allowURL = temp.appendingPathComponent("url-allowlist.json")
        let allowStore = StateStore(url: allowURL)
        let legacyGrant = #"{"preferences":{"target":72,"urlActionAllowlist":{"alwaysAllowedActions":["discharge"]}}}"#
        try Data(legacyGrant.utf8).write(to: allowURL)
        let migratedGrant = try allowStore.load()
        check(migratedGrant.preferences.target == 72, "Settings containing an old URL grant still load")
        let persisted = try JSONEncoder().encode(migratedGrant)
        check(!String(decoding: persisted, as: UTF8.self).contains("urlActionAllowlist"), "Saving migrated settings removes obsolete URL grants")
        if case .confirm(let request) = URLActionGate.decide(URL(string: "chargegarden://action?name=discharge&target=72")!), request.action == .discharge { count += 1 }
        else { preconditionFailure("a previously allowed charging link still needs confirmation") }
        let versionFake = FakeBackend()
        versionFake.gardenVersion = 4
        versionFake.release = "0.8.0-chargegarden.4.4"
        let versionModel = BatteryModel(backend: versionFake, store: store, startPolling: false, expectedHelperRelease: "0.8.0-chargegarden.4.5")
        await versionModel.refresh()
        check(versionModel.gardenReady && !versionModel.helperCurrent, "An older release of protocol v4 must still offer an update")
        versionFake.release = "0.8.0-chargegarden.4.5"
        await versionModel.refresh()
        check(versionModel.helperCurrent, "The bundled release is current")
        versionFake.release = "0.8.0-chargegarden.4.10"
        await versionModel.refresh()
        check(versionModel.helperCurrent, "Newer compatible helper releases stay current")
        versionModel.careValues["systemOverride"] = true
        versionFake.failGardenRead = true
        await versionModel.refresh()
        check(versionModel.ready && !versionModel.gardenReady && versionModel.careValues.isEmpty,
              "Loss of care state clears stale overrides while keeping basic helper connectivity")
        versionFake.failGardenRead = false
        versionFake.requestFailure = true
        await versionModel.refresh()
        check(!versionModel.ready && !versionModel.gardenReady && !versionModel.helperCurrent, "Socket loss clears all helper readiness")
        versionFake.requestFailure = false
        await versionModel.refresh()
        versionFake.requestFailure = true
        await versionModel.reportExternalDisplayIfNeeded()
        versionFake.requestFailure = false
        await versionModel.reportExternalDisplayIfNeeded()
        await versionModel.reportExternalDisplayIfNeeded()
        check(versionFake.calls.filter { $0.hasPrefix("/garden{") && $0.contains("externalDisplay") }.count == 2,
              "A failed external-display update must retry before being cached")
        let fake = FakeBackend(); let model = BatteryModel(backend: fake, store: store, startPolling: false)
        check(ChargePolicy.typedTarget(" 75 ", in: 20...100) == 75
                && ["", "79.5", "nan", "∞", "99999999999999999999", "19", "101"]
                    .allSatisfy { ChargePolicy.typedTarget($0, in: 20...100) == nil },
              "Charge limit input accepts whole percentages and rejects malformed or unsafe values")
        check(ChargePolicy.typedTarget("79", in: 80...100) == nil && ChargePolicy.typedTarget("80", in: 80...100) == 80,
              "Charge limit input respects the below-80 preference")
        fake.upper = 72
        await model.refresh()
        check(model.chargeLimitTarget == 72 && model.state.preferences.target == 65,
              "Charge controls show a helper-side limit change without modifying per-user preferences")
        await model.setSailing(50)
        check(fake.lowerDelta == 50 && model.activeSailingBand == 22...72, "Sailing uses the active helper limit")
        model.config = ["limit": 100, "lowerLimitDelta": 50]
        model.care?.topUp = true
        model.care?.restoreLimit = 72
        let beforeTopUpSailing = fake.calls.count
        await model.setSailing(10)
        check(model.currentLimit == 100 && model.chargeLimitTarget == 72 && model.activeSailingBand == nil
                && fake.calls.count == beforeTopUpSailing,
              "Top Up preserves the editable limit and suspends sailing")
        await model.refresh()
        model.care?.topUp = false
        model.ready = true; model.gardenReady = true
        model.capabilities = try JSONDecoder().decode(Capabilities.self, from: await fake.request("/compatibility", payload: nil))
        model.config = ["lowerLimitDelta": 20]
        try await model.perform(.init(action: .setLimit, target: 20))
        check(fake.calls.last?.contains("\"action\":\"target\"") == true && fake.upper == 20, "Target uses one atomic helper transaction")
        check(model.state.preferences.target == 20, "Persist successful target")
        await model.setSailing(10)
        check(fake.calls.contains("lower-limit-delta 0"), "Sailing never sets a lower boundary below 20%")
        fake.failTarget = true
        let targetError = await model.run(.init(action: .setLimit, target: 90))
        check(targetError == "Injected target failure", "Charge action failures are returned to the calling control")
        check(model.state.preferences.target == 20 && !model.busy, "Failed command must preserve target and release busy state")
        fake.failTarget = false
        model.calibration = ["phase": "ChargeToFull"]
        do { try await model.perform(.init(action: .topUp)); preconditionFailure("calibration conflict accepted") } catch { count += 1 }
        model.calibration = [:]; model.capabilities.adapterControl = false
        model.battery.percent = 95; model.battery.physicalAdapter = true
        do { try await model.perform(.init(action: .discharge, target: 80)); preconditionFailure("unsupported adapter accepted") } catch { count += 1 }
        var due = ScheduledTask(); due.name = "Once"; due.action = .setLimit; due.target = 70; due.repeatRule = .once; due.nextRun = Date().addingTimeInterval(-2)
        model.state.schedules = [due]
        await model.runDueSchedules(now: Date())
        let first = fake.calls.filter { $0.contains("\"target\":70") }.count
        await model.runDueSchedules(now: Date())
        check(first == 1 && fake.calls.filter { $0.contains("\"target\":70") }.count == 1, "Scheduled occurrence executes once across repeated ticks")
        due.id = UUID(); due.nextRun = Date().addingTimeInterval(-3600); due.catchUp = false; due.target = 75
        model.state.schedules = [due]; await model.runDueSchedules(now: Date())
        check(!fake.calls.contains(where: { $0.contains("\"target\":75") }), "Missed tasks skip when catch-up is disabled")
        due.id = UUID(); due.catchUp = true; model.state.schedules = [due]; await model.runDueSchedules(now: Date())
        check(fake.calls.filter { $0.contains("\"target\":75") }.count == 1, "Catch-up executes one missed occurrence")
        check(!model.state.history.isEmpty, "Task outcomes are recorded")
        var firstDue = due; firstDue.id = UUID(); firstDue.target = 81
        var secondDue = due; secondDue.id = UUID(); secondDue.target = 82
        let secondID = secondDue.id
        fake.onTarget = { target in
            guard target == 81, let index = model.state.schedules.firstIndex(where: { $0.id == secondID }) else { return }
            model.state.schedules[index].enabled = false
        }
        model.state.schedules = [firstDue, secondDue]
        await model.runDueSchedules(now: Date())
        fake.onTarget = nil
        check(fake.upper == 81, "A task disabled while an earlier action is in flight must not execute")
        var previewTask = firstDue
        previewTask.target = 83
        model.state.schedules = [previewTask]
        await model.refresh()
        check(fake.upper == 81 && model.state.schedules[0].enabled, "A non-polling refresh must leave scheduled charging actions untouched")
        // Version 2 settings must survive added preferences without a reset.
        let legacyURL = temp.appendingPathComponent("legacy.json")
        let legacy = #"{"preferences":{"target":65,"menuPercentage":false,"menuHardware":true,"showFlow":false},"schedules":[],"history":[]}"#
        try Data(legacy.utf8).write(to: legacyURL)
        let migrated = try StateStore(url: legacyURL).load()
        check(migrated.preferences.target == 65, "Migration preserves saved target")
        check(migrated.preferences.menuItems == ["hardware"], "Migration preserves previous menu selections")
        check(migrated.preferences.hiddenWidgets.contains("flow"), "Migration preserves hidden widgets")
        check(migrated.preferences.sleepBatteryThreshold == 20 && !migrated.preferences.sleepOnUnplug, "New sleep controls get the spec defaults (re-enable at 20%, unplug option off)")
        check(migrated.preferences.widgetOrder.contains("powerGraph"), "New graph widgets are available after migration")
        check(migrated.preferences.widgetOrder.contains("healthGauge"), "The Health Gauge appears once after migration")
        let customOrder = temp.appendingPathComponent("custom-order.json")
        try Data(#"{"preferences":{"widgetOrder":["specs","adapter","flow"],"hiddenWidgets":[]},"schedules":[],"history":[]}"#.utf8).write(to: customOrder)
        let customMigrated = try StateStore(url: customOrder).load().preferences
        check(customMigrated.widgetOrder == ["specs", "adapter", "flow", "healthGauge"], "A saved widget order gets the gauge without losing its arrangement")
        let high = AutomationRequest(action: .highPowerOn)
        let highRoundTrip = try AutomationRequest(url: high.url)
        check(highRoundTrip == high, "High Power Mode URL action round-trip")
        model.ready = true; model.gardenReady = true; model.calibration = [:]
        try await model.perform(.init(action: .highPowerOn))
        check(fake.calls.contains(where: { $0.contains("/garden/power") && $0.contains("high") }), "High Power action sends a validated energy-mode request")
        // A two-source policy must not be left half-applied if the second helper call fails.
        let rollbackFake = FakeBackend()
        rollbackFake.powerModes = ["battery": "automatic", "adapter": "low"]
        let rollbackModel = BatteryModel(backend: rollbackFake, store: store, startPolling: false)
        await rollbackModel.refresh()
        rollbackFake.failPowerAfter = 1
        do { try await rollbackModel.applyEnergyPolicy("battery", high: false); preconditionFailure("second power failure swallowed") } catch { count += 1 }
        check(rollbackFake.calls.filter { $0.hasPrefix("/garden/power{") }.count == 4, "Test exercised both writes and both rollbacks")
        check(rollbackFake.powerModes["battery"] == "automatic" && rollbackFake.powerModes["adapter"] == "low", "A failed per-source power policy restores both sources")
        let callStart = rollbackFake.calls.count
        rollbackFake.failPowerReadOnce = true
        do {
            try await rollbackModel.applyEnergyPolicy("battery", high: false)
            preconditionFailure("A two-source power policy must abort when it cannot read the original modes")
        } catch { count += 1 }
        check(rollbackFake.calls.dropFirst(callStart).allSatisfy { !$0.hasPrefix("/garden/power{") },
              "The helper receives no power writes on snapshot failure")
        model.careValues = ["systemOverride": true]
        do { try await model.perform(.init(action: .setLimit, target: 80)); preconditionFailure("system override bypassed") } catch { count += 1 }
        model.careValues = [:]; model.state.preferences.allowBelow80 = false
        do { try await model.perform(.init(action: .setLimit, target: 50)); preconditionFailure("below-80 gate bypassed") } catch { count += 1 }
        model.state.preferences.widgetOrder = ["specs", "health", "adapter"]
        model.moveWidget("adapter", relativeTo: "specs")
        check(model.state.preferences.widgetOrder == ["adapter", "specs", "health"], "Widget reordering persists actual order")
        model.state.preferences.popoverWidgets = ["status", "specs", "flow"]
        check(!model.movePopoverWidget("external text", relativeTo: "specs")
                && !model.movePopoverWidget("flow", relativeTo: "calibration")
                && model.state.preferences.popoverWidgets == ["status", "specs", "flow"],
              "Popover reordering refuses external items and temporary widget destinations")
        check(model.movePopoverWidget("flow", relativeTo: "specs")
                && model.state.preferences.popoverWidgets == ["status", "flow", "specs"],
              "Popover reordering moves a configured widget")
        check(model.movePopoverWidget("status", relativeTo: "specs", placement: .atDestinationIndex)
                && model.state.preferences.popoverWidgets == ["flow", "specs", "status"],
              "Dragging onto a later widget can move a card into the final slot")
        check(WidgetOrder.visible(["status", "typo", "flow", "status"], allowed: PopoverCatalog.availableIDs) == ["status", "flow"],
              "Legacy widget layouts skip invalid and duplicate entries")
        model.care = GardenStatus(); model.care?.topUp = true
        check(model.shortcutState == "Topup", "Shortcut exposes Topup state")
        model.care?.heatHeld = true
        check(model.shortcutState == "HeatProtect", "Heat protection state takes priority over top-up")
        model.calibration = ["phase": "ChargeToFull"]
        check(model.shortcutState == "Calibration", "Calibration takes priority over care modes")
        // One measured-consumption rule is shared by the live snapshot, history and the
        // battery-only estimate. A finite positive SystemLoad wins; otherwise only a finite
        // signed discharge counts. Positive battery watts are charge power, not consumption.
        func estimateSnapshot(percent: Int = 80, capacity: Int = 5000, voltage: Double = 12,
                              watts: Double, systemWatts: Double? = nil,
                              charging: Bool = false, plugged: Bool = false,
                              available: Bool = true) -> BatterySnapshot {
            var snapshot = BatterySnapshot()
            snapshot.available = available
            snapshot.percent = percent
            snapshot.capacity = capacity
            snapshot.voltage = voltage
            snapshot.watts = watts
            snapshot.systemWatts = systemWatts
            snapshot.charging = charging
            snapshot.plugged = plugged
            return snapshot
        }
        let liveDischarge = estimateSnapshot(watts: -20)
        check(liveDischarge.consumptionWatts == 20, "A finite signed discharge is measured consumption")
        let livePositive = estimateSnapshot(watts: 20, plugged: true)
        check(livePositive.consumptionWatts == nil, "Positive watts while plugged but not charging is charge power, not consumption")
        let liveCharging = estimateSnapshot(watts: 20, charging: true, plugged: true)
        check(liveCharging.consumptionWatts == nil, "Charging without SystemLoad has no measured consumption")
        let liveChargingLoad = estimateSnapshot(watts: 20, systemWatts: 12, charging: true, plugged: true)
        check(liveChargingLoad.consumptionWatts == 12, "A measured SystemLoad is consumption while charging")
        let liveHoldingLoad = estimateSnapshot(watts: 20, systemWatts: 12, charging: false, plugged: true)
        check(liveHoldingLoad.consumptionWatts == 12, "A measured SystemLoad is consumption while holding charge; positive battery watts are ignored")
        let liveContradictoryLoad = estimateSnapshot(watts: -5, systemWatts: 20, charging: true, plugged: true)
        check(liveContradictoryLoad.consumptionWatts == 20, "A measured SystemLoad remains usable when the battery sign contradicts the charging flag")
        let liveZeroLoad = estimateSnapshot(watts: 20, systemWatts: 0, charging: true, plugged: true)
        check(liveZeroLoad.consumptionWatts == nil, "A zero SystemLoad is not a measured consumption rate")
        let liveNaNLoad = estimateSnapshot(watts: -20, systemWatts: .nan)
        check(liveNaNLoad.consumptionWatts == 20, "A nonfinite SystemLoad falls back to a trustworthy discharge")
        let liveInfiniteLoad = estimateSnapshot(watts: -20, systemWatts: .infinity)
        check(liveInfiniteLoad.consumptionWatts == 20, "An infinite SystemLoad falls back to a trustworthy discharge")
        let liveNegativeLoad = estimateSnapshot(watts: -20, systemWatts: -5)
        check(liveNegativeLoad.consumptionWatts == 20, "A negative SystemLoad is not a measured consumption rate")
        let liveNaNCell = estimateSnapshot(watts: .nan)
        check(liveNaNCell.consumptionWatts == nil, "A nonfinite cell wattage is unavailable")
        let liveInfiniteCell = estimateSnapshot(watts: -.infinity)
        check(liveInfiniteCell.consumptionWatts == nil, "An infinite cell wattage is unavailable")
        let liveUnavailable = estimateSnapshot(watts: -20, available: false)
        check(liveUnavailable.consumptionWatts == nil, "An unavailable snapshot cannot supply consumption")
        let liveContradictory = estimateSnapshot(watts: -5, charging: true, plugged: true)
        check(liveContradictory.consumptionWatts == nil, "Charging plus a negative cell wattage is contradictory, not a discharge")
        let liveNoise = estimateSnapshot(watts: -0.05)
        check(liveNoise.consumptionWatts == nil, "A sub-threshold discharge is unavailable")
        let livePositiveNoise = estimateSnapshot(watts: 0.05, plugged: true)
        check(livePositiveNoise.consumptionWatts == nil, "A sub-threshold positive wattage is not consumption")
        // History uses the same rule but cannot carry the live charging flag.
        let pointNaNLoad = TelemetryPoint(percent: 80, temperature: nil, batteryWatts: -7, systemWatts: .nan, health: nil, cycles: nil)
        check(pointNaNLoad.consumptionWatts == 7, "A history row with an invalid SystemLoad falls back to signed discharge")
        let pointNaNCell = TelemetryPoint(percent: 80, temperature: nil, batteryWatts: .nan, systemWatts: nil, health: nil, cycles: nil)
        check(pointNaNCell.consumptionWatts == nil, "A history row with a nonfinite cell wattage is unavailable")
        let pointPositive = TelemetryPoint(percent: 80, temperature: nil, batteryWatts: 18, systemWatts: nil, health: nil, cycles: nil)
        let pointDischarge = TelemetryPoint(percent: 80, temperature: nil, batteryWatts: -7, systemWatts: nil, health: nil, cycles: nil)
        let pointSystem = TelemetryPoint(percent: 80, temperature: nil, batteryWatts: 18, systemWatts: 12, health: nil, cycles: nil)
        check(pointPositive.consumptionWatts == nil && pointDischarge.consumptionWatts == 7 && pointSystem.consumptionWatts == 12,
              "History and live consumption agree: ignore charge power, use system load, fall back to discharge")
        // Exact arithmetic for the battery-only estimate. Current mode must use the latest
        // snapshot's percent/capacity/voltage; averaging must keep its window and use the newest
        // state of charge inside that same window. Future rows are outside the window.
        let runtimeNow = date("2026-12-02T12:00:00Z")
        func runtimePoint(minutesAgo: Double, percent: Double, watts: Double, systemWatts: Double? = nil) -> TelemetryPoint {
            TelemetryPoint(time: runtimeNow.addingTimeInterval(-minutesAgo * 60), percent: percent, temperature: nil,
                           batteryWatts: watts, systemWatts: systemWatts, health: nil, cycles: nil)
        }
        let runtimeHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime.json"))
        let currentSnapshot = estimateSnapshot(percent: 80, capacity: 5000, voltage: 12, watts: -20)
        runtimeHistory.points = [runtimePoint(minutesAgo: 5, percent: 90, watts: -10)]
        let currentEstimate = runtimeHistory.runtimeEstimate(snapshot: currentSnapshot, averagingMinutes: 0, now: runtimeNow)
        check(currentEstimate.hours.map { abs($0 - 2.4) < 1e-12 } == true
              && currentEstimate.basis == .currentSnapshot && currentEstimate.isBatteryOnly && currentEstimate.unavailable == nil,
              "Current uses the snapshot's 80% (2.4 h), not the history's stale 90%")
        let emptyRuntimeHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-empty.json"))
        let emptyCurrent = emptyRuntimeHistory.runtimeEstimate(snapshot: currentSnapshot, averagingMinutes: 0, now: runtimeNow)
        check(emptyCurrent.hours.map { abs($0 - 2.4) < 1e-12 } == true, "Current works with a valid latest snapshot and empty history")
        let staleRuntimeHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-stale.json"))
        staleRuntimeHistory.points = [runtimePoint(minutesAgo: 120, percent: 95, watts: -5)]
        let staleCurrent = staleRuntimeHistory.runtimeEstimate(snapshot: currentSnapshot, averagingMinutes: 0, now: runtimeNow)
        check(staleCurrent.hours.map { abs($0 - 2.4) < 1e-12 } == true, "Current ignores a stale history percentage")
        let customCurrent = estimateSnapshot(percent: 80, capacity: 4000, voltage: 10, watts: -10)
        let customCurrentEstimate = emptyRuntimeHistory.runtimeEstimate(snapshot: customCurrent, averagingMinutes: 0, now: runtimeNow)
        check(customCurrentEstimate.hours.map { abs($0 - 3.2) < 1e-12 } == true, "Current uses the snapshot's capacity and voltage")
        let nanLoadCurrent = emptyRuntimeHistory.runtimeEstimate(snapshot: estimateSnapshot(watts: -20, systemWatts: .nan), averagingMinutes: 0, now: runtimeNow)
        check(nanLoadCurrent.hours.map { abs($0 - 2.4) < 1e-12 } == true, "Current falls back to discharge when SystemLoad is nonfinite")
        let infiniteLoadCurrent = emptyRuntimeHistory.runtimeEstimate(snapshot: estimateSnapshot(watts: -20, systemWatts: .infinity), averagingMinutes: 0, now: runtimeNow)
        check(infiniteLoadCurrent.hours.map { abs($0 - 2.4) < 1e-12 } == true, "Current falls back to discharge when SystemLoad is infinite")
        let chargingLoadCurrent = emptyRuntimeHistory.runtimeEstimate(snapshot: estimateSnapshot(watts: 30, systemWatts: 20, charging: true, plugged: true), averagingMinutes: 0, now: runtimeNow)
        check(chargingLoadCurrent.hours.map { abs($0 - 2.4) < 1e-12 } == true, "Charging with a valid SystemLoad uses that load, not charge watts")
        func unavailableCase(_ snapshot: BatterySnapshot, minutes: Int = 0) -> BatteryRuntimeEstimate.Unavailable? {
            emptyRuntimeHistory.runtimeEstimate(snapshot: snapshot, averagingMinutes: minutes, now: runtimeNow).unavailable
        }
        check(unavailableCase(estimateSnapshot(watts: -20, available: false)) == .noBatteryReading, "An unavailable snapshot has no runtime estimate")
        check(unavailableCase(estimateSnapshot(capacity: 0, watts: -20)) == .incompleteBatteryReading, "Zero capacity has no runtime estimate")
        check(unavailableCase(estimateSnapshot(voltage: 0, watts: -20)) == .incompleteBatteryReading, "Zero voltage has no runtime estimate")
        check(unavailableCase(estimateSnapshot(voltage: .nan, watts: -20)) == .incompleteBatteryReading, "Nonfinite voltage has no runtime estimate")
        check(unavailableCase(estimateSnapshot(percent: 0, watts: -20)) == .noCurrentStateOfCharge, "A zero current percent has no current estimate")
        check(unavailableCase(estimateSnapshot(percent: 101, watts: -20)) == .noCurrentStateOfCharge, "An out-of-range current percent has no current estimate")
        check(unavailableCase(estimateSnapshot(watts: 5, plugged: true)) == .noMeasuredConsumption, "Positive watts while plugged but not charging never estimate runtime")
        check(unavailableCase(estimateSnapshot(watts: 30, charging: true, plugged: true)) == .noMeasuredConsumption, "Charging without SystemLoad has no estimate")
        check(unavailableCase(estimateSnapshot(watts: -5, charging: true, plugged: true)) == .noMeasuredConsumption, "A contradictory charging/discharge sample has no estimate")
        check(unavailableCase(estimateSnapshot(watts: .nan)) == .noMeasuredConsumption, "Nonfinite battery watts have no estimate")
        check(unavailableCase(estimateSnapshot(watts: -.infinity)) == .noMeasuredConsumption, "Infinite battery watts have no estimate")
        // Averaging keeps the last-15-minute/last-hour semantics. The 15 m window contains the
        // -10 m consumption and the -5 m level-only state of charge; the 60 m window adds the
        // -20 m and -50 m consumption but excludes the -90 m stale row and the +5 m future row.
        let averageSnapshot = estimateSnapshot(percent: 50, capacity: 5000, voltage: 12, watts: 30, charging: true, plugged: true)
        let averageHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-average.json"))
        averageHistory.points = [
            runtimePoint(minutesAgo: 90, percent: 95, watts: -5),
            runtimePoint(minutesAgo: 50, percent: 90, watts: -40),
            runtimePoint(minutesAgo: 20, percent: 85, watts: -20),
            runtimePoint(minutesAgo: 10, percent: 80, watts: -10),
            runtimePoint(minutesAgo: 5, percent: 75, watts: 0),
            TelemetryPoint(time: runtimeNow.addingTimeInterval(300), percent: 99, temperature: nil, batteryWatts: -100, systemWatts: nil, health: nil, cycles: nil)
        ]
        let average15 = averageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(average15.hours.map { abs($0 - 4.5) < 1e-12 } == true && average15.basis == .average(minutes: 15),
              "15 m average uses only in-window consumption and the newest in-window 75%")
        let average60 = averageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 60, now: runtimeNow)
        check(average60.hours.map { abs($0 - 135.0 / 70.0) < 1e-12 } == true && average60.basis == .average(minutes: 60),
              "60 m average excludes stale and future samples and averages 10/20/40 W")
        let positiveAverageHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-positive.json"))
        positiveAverageHistory.points = [runtimePoint(minutesAgo: 5, percent: 75, watts: 20)]
        check(positiveAverageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noMeasuredConsumptionInWindow,
              "Averaging never counts positive charge watts as consumption")
        let chargingAverageHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-charging.json"))
        chargingAverageHistory.points = [runtimePoint(minutesAgo: 5, percent: 75, watts: 30, systemWatts: 20)]
        let chargingAverage = chargingAverageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(chargingAverage.hours.map { abs($0 - 2.25) < 1e-12 } == true,
              "Averaging uses measured SystemLoad while charging instead of charge watts")
        let chargingNoLoadHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-charging-no-load.json"))
        chargingNoLoadHistory.points = [runtimePoint(minutesAgo: 5, percent: 75, watts: 30)]
        check(chargingNoLoadHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noMeasuredConsumptionInWindow,
              "Averaging has no estimate while charging without SystemLoad")
        let mixedAverageHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-mixed.json"))
        mixedAverageHistory.points = [runtimePoint(minutesAgo: 10, percent: 80, watts: 18, systemWatts: 12),
                                      runtimePoint(minutesAgo: 5, percent: 75, watts: -8)]
        let mixedAverage = mixedAverageHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(mixedAverage.hours.map { abs($0 - 4.5) < 1e-12 } == true,
              "A mixed window averages measured SystemLoad and signed discharge with one rule")
        let mixedPositiveHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-mixed-positive.json"))
        mixedPositiveHistory.points = [runtimePoint(minutesAgo: 10, percent: 80, watts: -10),
                                       runtimePoint(minutesAgo: 5, percent: 75, watts: 20)]
        let mixedPositive = mixedPositiveHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(mixedPositive.hours.map { abs($0 - 4.5) < 1e-12 } == true,
              "A mixed window ignores positive charge watts but keeps the newest state of charge")
        let nanConsumptionHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-nan-consumption.json"))
        nanConsumptionHistory.points = [runtimePoint(minutesAgo: 5, percent: 75, watts: .nan)]
        check(nanConsumptionHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noMeasuredConsumptionInWindow,
              "Averaging ignores nonfinite consumption and has no estimate")
        let emptyAverage = emptyRuntimeHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(emptyAverage.unavailable == .noSamplesInWindow, "An empty history has no averaging-window samples")
        let staleAverage = staleRuntimeHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow)
        check(staleAverage.unavailable == .noSamplesInWindow, "A stale-only history has no averaging-window samples")
        check(emptyRuntimeHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 60, now: runtimeNow).unavailable == .noSamplesInWindow,
              "An empty 60 m window has no samples")
        check(staleRuntimeHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 60, now: runtimeNow).unavailable == .noSamplesInWindow,
              "A stale-only 60 m window has no samples")
        let noConsumptionHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-no-consumption.json"))
        noConsumptionHistory.points = [runtimePoint(minutesAgo: 5, percent: 75, watts: 0)]
        check(noConsumptionHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noMeasuredConsumptionInWindow,
              "An averaging window with only level-only samples has no measured consumption")
        let noPercentHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-no-percent.json"))
        noPercentHistory.points = [TelemetryPoint(time: runtimeNow.addingTimeInterval(-300), percent: .nan, temperature: nil, batteryWatts: -10, systemWatts: nil, health: nil, cycles: nil)]
        check(noPercentHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noStateOfChargeInWindow,
              "A nonfinite newest state of charge has no averaged estimate")
        let zeroPercentHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-zero-percent.json"))
        zeroPercentHistory.points = [runtimePoint(minutesAgo: 5, percent: 0, watts: -10)]
        check(zeroPercentHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noStateOfChargeInWindow,
              "A zero newest state of charge has no averaged estimate")
        let futureOnlyHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry-runtime-future.json"))
        futureOnlyHistory.points = [TelemetryPoint(time: runtimeNow.addingTimeInterval(300), percent: 75, temperature: nil, batteryWatts: -10, systemWatts: nil, health: nil, cycles: nil)]
        check(futureOnlyHistory.runtimeEstimate(snapshot: averageSnapshot, averagingMinutes: 15, now: runtimeNow).unavailable == .noSamplesInWindow,
              "A future-only history has no averaging-window samples")
        check(averageHistory.runtimeEstimate(snapshot: estimateSnapshot(watts: -20, available: false), averagingMinutes: 15, now: runtimeNow).unavailable == .noBatteryReading,
              "Averaging still needs an available snapshot for capacity and voltage")
        check(averageHistory.runtimeEstimate(snapshot: estimateSnapshot(capacity: 0, watts: -20), averagingMinutes: 15, now: runtimeNow).unavailable == .incompleteBatteryReading,
              "Averaging still needs a real capacity")
        let zeroCurrentPercentAverage = averageHistory.runtimeEstimate(snapshot: estimateSnapshot(percent: 0, capacity: 5000, voltage: 12, watts: -20), averagingMinutes: 15, now: runtimeNow)
        check(zeroCurrentPercentAverage.hours.map { abs($0 - 4.5) < 1e-12 } == true,
              "Averaging uses the window's state of charge, not the current percent")
        // Freshness-aware presentation. The estimate math above is unchanged; these checks drive
        // the shared readout through a fake clock and provider so a current sample, a retained
        // sample after a power transition or wake, a rejected out-of-order success, a failed
        // latest read, fresh recovery and no sample all use accepted timestamps.
        func standardTime(_ date: Date) -> String { date.formatted(date: .omitted, time: .standard) }
        @MainActor func estimateLayouts(_ graph: TelemetryGraph) -> (renders: Int, rendered: Bool) {
            var renders = 0
            var rendered = true
            for width in [408, 328] {
                let layout = chartLayout(graph, width: CGFloat(width))
                renders += 1
                rendered = rendered && layout.image != nil && layout.hosted != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100
            }
            return (renders, rendered)
        }
        var runtimeRenders = 0
        let estimateClock = FakeClock(runtimeNow)
        let estimateReader = FixtureBatteryReader([currentSnapshot])
        let estimateFake = FakeBackend()
        let estimateModel = BatteryModel(backend: estimateFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-freshness.json")),
                                        startPolling: false, batteryReader: { await estimateReader.next() }, now: { estimateClock.now })
        estimateModel.state.preferences.remainingAverageMinutes = 0
        let noSampleGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: runtimeNow)
        let noSampleText = noSampleGraph.runtimeEstimateText
        check(noSampleText == "Battery-only estimate: — (no current battery reading)", "No accepted sample remains unavailable")
        check(noSampleGraph.runtimeEstimateReadout.lastSuccessfulAt == nil && !noSampleText.contains("Last known"),
              "No sample is never labelled last known")
        let noSampleLayouts = estimateLayouts(noSampleGraph)
        runtimeRenders += noSampleLayouts.renders
        check(noSampleLayouts.renders == 2 && noSampleLayouts.rendered, "The real power graph renders the no-sample estimate at 408 and 328 pt")
        estimateModel.state.preferences.remainingAverageMinutes = 15
        let noSampleAverageGraph = TelemetryGraph(model: estimateModel, history: averageHistory, kind: "powerGraph", endTime: runtimeNow)
        let noSampleAverageText = noSampleAverageGraph.runtimeEstimateText
        check(noSampleAverageText == "Battery-only average (15 m): — (no current battery reading)", "No accepted sample leaves the historical average unavailable")
        estimateModel.state.preferences.remainingAverageMinutes = 0
        let seeded = await estimateModel.refreshBatteryReadout(background: false)
        let freshAt = runtimeNow.addingTimeInterval(10)
        let freshGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: freshAt)
        let freshText = freshGraph.runtimeEstimateText
        check(seeded == currentSnapshot && estimateModel.readout.lastSuccessfulAt == runtimeNow && estimateModel.readoutStatus(now: freshAt) == .current,
              "The fake provider seeds one accepted current sample")
        check(freshText == "Battery-only estimate: 2h 24m" && freshGraph.runtimeEstimateReadout.freshness == .fresh,
              "A fresh Current estimate keeps the plain battery-only copy")
        let freshLayouts = estimateLayouts(freshGraph)
        runtimeRenders += freshLayouts.renders
        check(freshLayouts.renders == 2 && freshLayouts.rendered, "The real power graph renders the fresh current estimate at 408 and 328 pt")
        estimateClock.now = runtimeNow.addingTimeInterval(30)
        estimateModel.noteReadoutEvent(.powerSource)
        let transitionAt = runtimeNow.addingTimeInterval(31)
        let transitionGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: transitionAt)
        let transitionText = transitionGraph.runtimeEstimateText
        check(estimateModel.readoutStatus(now: transitionAt) == .delayed, "A power transition leaves the pre-event sample delayed")
        check(transitionGraph.runtimeEstimateReadout.freshness == .lastKnown(runtimeNow), "A retained Current estimate carries its accepted sample time")
        check(transitionText == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow),
              "A retained Current estimate says Last known with the exact sample time")
        let transitionLayouts = estimateLayouts(transitionGraph)
        runtimeRenders += transitionLayouts.renders
        check(transitionLayouts.renders == 2 && transitionLayouts.rendered, "The real power graph renders the retained power-transition estimate at 408 and 328 pt")
        let expiredAt = runtimeNow.addingTimeInterval(92)
        let expiredGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: expiredAt)
        check(estimateModel.readoutStatus(now: expiredAt) == .unavailable, "An unresolved transition eventually makes the sample unavailable")
        check(expiredGraph.runtimeEstimateText == transitionText && expiredGraph.runtimeEstimateReadout.freshness == .lastKnown(runtimeNow),
              "An unresolved transition still shows the retained value as Last known")
        estimateClock.now = runtimeNow.addingTimeInterval(102)
        let recovered = await estimateModel.refreshBatteryReadout(background: false)
        let recoveredAt = runtimeNow.addingTimeInterval(103)
        let recoveredGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: recoveredAt)
        check(recovered == currentSnapshot && estimateModel.readout.lastSuccessfulAt == runtimeNow.addingTimeInterval(102) && estimateModel.readoutStatus(now: recoveredAt) == .current,
              "An accepted post-transition read clears the pending event")
        check(recoveredGraph.runtimeEstimateText == "Battery-only estimate: 2h 24m" && recoveredGraph.runtimeEstimateReadout.freshness == .fresh,
              "A fresh post-transition read restores the plain copy")
        estimateClock.now = runtimeNow.addingTimeInterval(110)
        estimateModel.noteReadoutEvent(.wake)
        let wakeAt = runtimeNow.addingTimeInterval(111)
        let wakeGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: wakeAt)
        let wakeText = wakeGraph.runtimeEstimateText
        check(estimateModel.readoutStatus(now: wakeAt) == .delayed && wakeGraph.runtimeEstimateReadout.freshness == .lastKnown(runtimeNow.addingTimeInterval(102)),
              "A wake retains the last accepted sample and its time")
        check(wakeText == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow.addingTimeInterval(102)),
              "A wake labels the retained estimate Last known with the exact sample time")
        estimateClock.now = runtimeNow.addingTimeInterval(121)
        _ = await estimateModel.refreshBatteryReadout(background: false)
        let wakeRecoveredGraph = TelemetryGraph(model: estimateModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: runtimeNow.addingTimeInterval(122))
        check(wakeRecoveredGraph.runtimeEstimateText == "Battery-only estimate: 2h 24m" && wakeRecoveredGraph.runtimeEstimateReadout.freshness == .fresh,
              "An accepted post-wake read clears the Last known state")
        // A latest failed read keeps the last successful value but must not look fresh even while
        // that retained sample is still inside the current window.
        let failureClock = FakeClock(runtimeNow)
        let freshReading = estimateSnapshot(percent: 60, capacity: 5000, voltage: 12, watts: -20)
        let failureReader = FixtureBatteryReader([currentSnapshot, BatterySnapshot(), freshReading])
        let failureFake = FakeBackend()
        let failureModel = BatteryModel(backend: failureFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-failure.json")),
                                        startPolling: false, batteryReader: { await failureReader.next() }, now: { failureClock.now })
        failureModel.state.preferences.remainingAverageMinutes = 0
        _ = await failureModel.refreshBatteryReadout(background: false)
        failureClock.now = runtimeNow.addingTimeInterval(10)
        _ = await failureModel.refreshBatteryReadout(background: false)
        let failedAt = runtimeNow.addingTimeInterval(11)
        let failureGraph = TelemetryGraph(model: failureModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: failedAt)
        let failureText = failureGraph.runtimeEstimateText
        check(failureModel.readout.lastSuccessfulAt == runtimeNow && failureModel.readoutAttemptFailed && failureModel.readoutStatus(now: failedAt) == .current,
              "A failed latest read keeps the last sample and time while the sample is still current")
        check(failureGraph.runtimeEstimateReadout.freshness == .lastKnown(runtimeNow),
              "A recent retained sample after a failed read is still last known")
        check(failureText == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow),
              "A failed latest read says Last known with the exact sample time")
        let failureLayouts = estimateLayouts(failureGraph)
        runtimeRenders += failureLayouts.renders
        check(failureLayouts.renders == 2 && failureLayouts.rendered, "The real power graph renders the failed-latest-read estimate at 408 and 328 pt")
        failureClock.now = runtimeNow.addingTimeInterval(20)
        let recoveredReading = await failureModel.refreshBatteryReadout(background: false)
        let failureRecoveredAt = runtimeNow.addingTimeInterval(21)
        let failureRecoveredGraph = TelemetryGraph(model: failureModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: failureRecoveredAt)
        check(recoveredReading == freshReading && !failureModel.readoutAttemptFailed && failureModel.readoutStatus(now: failureRecoveredAt) == .current,
              "An accepted fresh read clears the failed attempt")
        check(failureRecoveredGraph.runtimeEstimateText == "Battery-only estimate: 1h 48m" && failureRecoveredGraph.runtimeEstimateReadout.freshness == .fresh,
              "Fresh recovery shows the new value without Last known")
        // A slow success that began before a newer failed read is rejected by the shared readout;
        // it must not clear the failed state. A later accepted success is the only thing that does.
        let rejectedClock = FakeClock(runtimeNow)
        let olderSuccess = estimateSnapshot(percent: 70, capacity: 5000, voltage: 12, watts: -20)
        let rejectedReader = HeldBatteryReader([olderSuccess])
        let rejectedFake = FakeBackend()
        let rejectedModel = BatteryModel(backend: rejectedFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-rejected.json")),
                                         startPolling: false, batteryReader: { await rejectedReader.next() }, now: { rejectedClock.now })
        rejectedModel.state.preferences.remainingAverageMinutes = 0
        rejectedModel.recordBatterySnapshot(currentSnapshot, at: runtimeNow)
        let heldSuccess = Task { await rejectedModel.refreshBatteryReadout(background: false) }
        var rejectedWaits = 0
        while await rejectedReader.callCount() < 1 && rejectedWaits < 200 { rejectedWaits += 1; try? await Task.sleep(nanoseconds: 5_000_000) }
        let heldRejectedCalls = await rejectedReader.callCount()
        check(heldRejectedCalls == 1, "The out-of-order success is held after it began")
        rejectedClock.now = runtimeNow.addingTimeInterval(5)
        rejectedModel.recordBatterySnapshot(BatterySnapshot(), at: runtimeNow.addingTimeInterval(5))
        let rejectedFailedAt = runtimeNow.addingTimeInterval(6)
        let rejectedFailedGraph = TelemetryGraph(model: rejectedModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: rejectedFailedAt)
        check(rejectedModel.readoutAttemptFailed && rejectedFailedGraph.runtimeEstimateText == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow),
              "The newer failed read marks the estimate last known")
        rejectedClock.now = runtimeNow.addingTimeInterval(10)
        await rejectedReader.release()
        _ = await heldSuccess.value
        let afterRejectedAt = runtimeNow.addingTimeInterval(11)
        let afterRejectedGraph = TelemetryGraph(model: rejectedModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: afterRejectedAt)
        check(rejectedModel.readout.lastSuccessfulAt == runtimeNow && rejectedModel.readoutAttemptFailed,
              "A slow success that began before the failed read is rejected")
        let afterRejectedText = afterRejectedGraph.runtimeEstimateText
        check(afterRejectedText == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow),
              "A rejected out-of-order success cannot clear the stale estimate")
        rejectedClock.now = runtimeNow.addingTimeInterval(20)
        rejectedModel.recordBatterySnapshot(olderSuccess, at: runtimeNow.addingTimeInterval(20))
        let acceptedAt = runtimeNow.addingTimeInterval(21)
        let acceptedGraph = TelemetryGraph(model: rejectedModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: acceptedAt)
        check(!rejectedModel.readoutAttemptFailed && rejectedModel.readoutStatus(now: acceptedAt) == .current,
              "A later accepted success clears the failed attempt")
        check(acceptedGraph.runtimeEstimateText == "Battery-only estimate: 2h 06m" && acceptedGraph.runtimeEstimateReadout.freshness == .fresh,
              "The accepted fresh read shows the new value without Last known")
        let attemptNotSample = BatteryRuntimeEstimateReadout(estimate: currentEstimate, status: .current,
                                                             lastSuccessfulAt: runtimeNow, lastAttemptAt: runtimeNow.addingTimeInterval(5),
                                                             attemptFailed: false)
        check(attemptNotSample.freshness == .lastKnown(runtimeNow)
              && attemptNotSample.text == "Battery-only estimate: 2h 24m · Last known: " + standardTime(runtimeNow),
              "An accepted attempt that did not become the sample cannot clear stale UI")
        // An accepted reading that cannot supply a rate stays unavailable rather than becoming a
        // stale value or a guessed number.
        let invalidClock = FakeClock(runtimeNow)
        let invalidSnapshot = estimateSnapshot(watts: 20, plugged: true)
        let invalidReader = FixtureBatteryReader([invalidSnapshot])
        let invalidFake = FakeBackend()
        let invalidModel = BatteryModel(backend: invalidFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-invalid.json")),
                                        startPolling: false, batteryReader: { await invalidReader.next() }, now: { invalidClock.now })
        invalidModel.state.preferences.remainingAverageMinutes = 0
        invalidModel.recordBatterySnapshot(invalidSnapshot, at: runtimeNow)
        let invalidGraph = TelemetryGraph(model: invalidModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: runtimeNow.addingTimeInterval(1))
        check(invalidGraph.runtimeEstimateText == "Battery-only estimate: — (no measured consumption)",
              "An accepted sample with no measured rate remains unavailable")
        check(!invalidGraph.runtimeEstimateText.contains("Last known"), "An invalid value is not labelled last known")
        // The 15 m and 1 h modes keep their existing math but are labelled as historical averages,
        // not fresh telemetry. A delayed readout does not hide a valid average.
        let averageClock = FakeClock(runtimeNow)
        let averageReader = FixtureBatteryReader([averageSnapshot])
        let averageFake = FakeBackend()
        let averageModel = BatteryModel(backend: averageFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-average.json")),
                                        startPolling: false, batteryReader: { await averageReader.next() }, now: { averageClock.now })
        _ = await averageModel.refreshBatteryReadout(background: false)
        averageModel.state.preferences.remainingAverageMinutes = 15
        let avg15Graph = TelemetryGraph(model: averageModel, history: averageHistory, kind: "powerGraph", endTime: runtimeNow)
        let avg15Text = avg15Graph.runtimeEstimateText
        check(avg15Graph.runtimeEstimate.hours.map { abs($0 - 4.5) < 1e-12 } == true && avg15Graph.runtimeEstimateReadout.freshness == .historicalAverage(minutes: 15),
              "The 15 m mode keeps its 4.5 h math and is a historical average")
        check(avg15Text == "Battery-only average (15 m): 4h 30m", "The 15 m average is labelled as a historical average")
        let avg15Layouts = estimateLayouts(avg15Graph)
        runtimeRenders += avg15Layouts.renders
        check(avg15Layouts.renders == 2 && avg15Layouts.rendered, "The real power graph renders the 15 m historical average at 408 and 328 pt")
        averageModel.state.preferences.remainingAverageMinutes = 60
        let avg60Graph = TelemetryGraph(model: averageModel, history: averageHistory, kind: "powerGraph", endTime: runtimeNow)
        let avg60Text = avg60Graph.runtimeEstimateText
        check(avg60Graph.runtimeEstimate.hours.map { abs($0 - 135.0 / 70.0) < 1e-12 } == true && avg60Graph.runtimeEstimateReadout.freshness == .historicalAverage(minutes: 60),
              "The 1 h mode keeps its 135/70 h math and is a historical average")
        check(avg60Text == "Battery-only average (1 h): 1h 56m", "The 1 h average is labelled as a historical average")
        let avg60Layouts = estimateLayouts(avg60Graph)
        runtimeRenders += avg60Layouts.renders
        check(avg60Layouts.renders == 2 && avg60Layouts.rendered, "The real power graph renders the 1 h historical average at 408 and 328 pt")
        averageModel.state.preferences.remainingAverageMinutes = 15
        let emptyAvgGraph = TelemetryGraph(model: averageModel, history: emptyRuntimeHistory, kind: "powerGraph", endTime: runtimeNow)
        check(emptyAvgGraph.runtimeEstimateText == "Battery-only average (15 m): — (no samples in the averaging window)",
              "An empty averaging window keeps the explicit historical-average reason")
        let emptyAvgLayouts = estimateLayouts(emptyAvgGraph)
        runtimeRenders += emptyAvgLayouts.renders
        check(emptyAvgLayouts.renders == 2 && emptyAvgLayouts.rendered, "The real power graph renders the empty 15 m average at 408 and 328 pt")
        let delayedAverageClock = FakeClock(runtimeNow)
        let delayedAverageReader = FixtureBatteryReader([averageSnapshot])
        let delayedAverageFake = FakeBackend()
        let delayedAverageModel = BatteryModel(backend: delayedAverageFake, store: StateStore(url: temp.appendingPathComponent("runtime-estimate-delayed-average.json")),
                                               startPolling: false, batteryReader: { await delayedAverageReader.next() }, now: { delayedAverageClock.now })
        delayedAverageModel.recordBatterySnapshot(averageSnapshot, at: runtimeNow.addingTimeInterval(-120))
        delayedAverageModel.state.preferences.remainingAverageMinutes = 15
        let delayedAvgGraph = TelemetryGraph(model: delayedAverageModel, history: averageHistory, kind: "powerGraph", endTime: runtimeNow)
        check(delayedAverageModel.readoutStatus(now: runtimeNow) == .delayed, "The delayed-average fixture starts with a delayed readout")
        check(delayedAvgGraph.runtimeEstimateText == "Battery-only average (15 m): 4h 30m" && delayedAvgGraph.runtimeEstimateReadout.freshness == .historicalAverage(minutes: 15),
              "A delayed readout does not hide or relabel a valid historical average")
        let delayedAvgLayouts = estimateLayouts(delayedAvgGraph)
        runtimeRenders += delayedAvgLayouts.renders
        check(delayedAvgLayouts.renders == 2 && delayedAvgLayouts.rendered, "The real power graph renders the delayed-readout 15 m average at 408 and 328 pt")
        check(runtimeRenders == 16, "Every estimate copy state renders at normal and narrow widths")
        let estimateCalls = await estimateReader.callCount()
        let failureCalls = await failureReader.callCount()
        let rejectedCalls = await rejectedReader.callCount()
        let averageCalls = await averageReader.callCount()
        let delayedAverageCalls = await delayedAverageReader.callCount()
        let invalidCalls = await invalidReader.callCount()
        let currentHoursText = currentEstimate.hours.map { String($0) } ?? "nil"
        let average15HoursText = average15.hours.map { String($0) } ?? "nil"
        let average60HoursText = average60.hours.map { String($0) } ?? "nil"
        print("Runtime estimate freshness: current=\(currentHoursText) avg15=\(average15HoursText) avg60=\(average60HoursText) noSample=[\(noSampleText)] noSampleAverage=[\(noSampleAverageText)] fresh=[\(freshText)] transition=[\(transitionText)] wake=[\(wakeText)] failed=[\(failureText)] rejected=[\(afterRejectedText)] recovered=[\(failureRecoveredGraph.runtimeEstimateText)] avg15=[\(avg15Text)] avg60=[\(avg60Text)] emptyAvg=[\(emptyAvgGraph.runtimeEstimateText)] delayedAvg=[\(delayedAvgGraph.runtimeEstimateText)] renders=\(runtimeRenders) providerCalls=estimate:\(estimateCalls),failure:\(failureCalls),rejected:\(rejectedCalls),average:\(averageCalls),delayedAverage:\(delayedAverageCalls),invalid:\(invalidCalls) helperCalls=estimate:\(estimateFake.calls.count),failure:\(failureFake.calls.count),rejected:\(rejectedFake.calls.count),average:\(averageFake.calls.count),delayedAverage:\(delayedAverageFake.calls.count),invalid:\(invalidFake.calls.count)")
        check(estimateCalls == 3 && failureCalls == 3 && rejectedCalls == 1 && averageCalls == 1 && delayedAverageCalls == 0 && invalidCalls == 0,
              "Rendering and copy checks add no provider calls beyond the scripted reads")
        check(estimateFake.calls.isEmpty && failureFake.calls.isEmpty && rejectedFake.calls.isEmpty && averageFake.calls.isEmpty && delayedAverageFake.calls.isEmpty && invalidFake.calls.isEmpty,
              "The estimate freshness checks perform no helper or CLI calls")
        check(!FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-runtime.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-runtime-average.json").path),
              "The estimate fixtures never write history to disk")
        // A failed history write must stay dirty so a later save retries instead of losing data.
        let saveBlocker = temp.appendingPathComponent("telemetry-not-a-directory")
        try Data().write(to: saveBlocker)
        let failingHistory = TelemetryHistory(file: saveBlocker.appendingPathComponent("telemetry.json"))
        var savedSnap = BatterySnapshot(); savedSnap.available = true; savedSnap.percent = 70
        failingHistory.append(savedSnap); failingHistory.flush()
        check(failingHistory.dirty, "A failed telemetry write keeps its data dirty for a retry")
        let workingHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
        workingHistory.append(savedSnap); workingHistory.flush()
        check(!workingHistory.dirty, "A successful telemetry write clears the dirty flag")
        let milestonesURL = temp.appendingPathComponent("milestones.json")
        let milestones = BatteryMilestones(url: milestonesURL)
        var fullBattery = BatterySnapshot(); fullBattery.available = true; fullBattery.percent = 100; fullBattery.charging = true; fullBattery.full = false
        let fullTime = date("2026-11-04T09:00:00Z")
        milestones.observe(fullBattery, now: fullTime)
        check(milestones.lastFullCharge == nil, "Rounded 100% while charging is not saturation")
        fullBattery.charging = false; fullBattery.full = true
        milestones.observe(fullBattery, now: fullTime)
        check(milestones.lastFullCharge == fullTime, "Observed saturation records its real observation time")
        milestones.observe(fullBattery, now: fullTime.addingTimeInterval(60))
        check(milestones.lastFullCharge == fullTime, "Holding full must not move the reached-full timestamp")
        let reloadedMilestones = BatteryMilestones(url: milestonesURL)
        reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(120))
        check(reloadedMilestones.lastFullCharge == fullTime, "Full-charge latch survives app restarts")
        fullBattery.percent = 90; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(180))
        fullBattery.percent = 100; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(240))
        check(reloadedMilestones.lastFullCharge == fullTime.addingTimeInterval(240), "A later full-charge event updates the milestone")
        // A Mac holding 100 % often draws a small trickle; that is still real saturation.
        fullBattery.percent = 90; fullBattery.watts = 0; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(300))
        fullBattery.percent = 100; fullBattery.watts = 1.2; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(360))
        check(reloadedMilestones.lastFullCharge == fullTime.addingTimeInterval(360), "A small trickle at 100 % still records saturation")
        // A real discharge at a rounded 100 % is not saturation.
        fullBattery.percent = 90; fullBattery.watts = 0; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(420))
        fullBattery.percent = 100; fullBattery.watts = -2; reloadedMilestones.observe(fullBattery, now: fullTime.addingTimeInterval(480))
        check(reloadedMilestones.lastFullCharge == fullTime.addingTimeInterval(360), "A discharging cell at a rounded 100 % is not saturation")
        let profileFake = FakeBackend()
        let profileModel = BatteryModel(backend: profileFake, store: StateStore(url: temp.appendingPathComponent("profile.json")), startPolling: false)
        await profileModel.refresh(); try await profileModel.applyLongevityProfile()
        check(profileModel.longevityProfileActive && profileFake.upper == 50 && profileFake.lowerDelta == 5, "Longevity profile verifies its target, sailing and care policies")
        check(profileFake.sleepSettings["preventIdleSleep"] == false && profileFake.sleepSettings["preventSystemSleep"] == false, "Longevity profile preserves normal sleep")
        check(profileModel.state.preferences.target == 50 && profileModel.state.preferences.widgetOrder.first == "charge", "Longevity preferences persist after hardware verification")
        check(!profileFake.calls.contains(where: { $0.contains("\"discharge\":true") }), "Longevity profile never forces a discharge")
        profileFake.upper = 80; profileFake.lowerDelta = 2; profileFake.heatEnabled = false
        profileFake.powerModes = ["battery": "automatic", "adapter": "automatic"]
        profileFake.failPowerOnce = true
        do { try await profileModel.applyLongevityProfile(); preconditionFailure("profile failure swallowed") } catch { count += 1 }
        check(profileFake.upper == 80 && profileFake.lowerDelta == 2 && !profileFake.heatEnabled && profileFake.powerModes["adapter"] == "automatic" && !profileModel.busy, "Failed profile restores hardware policies and releases busy state")
        let blocker = temp.appendingPathComponent("not-a-directory"); try Data().write(to: blocker)
        let blockedModel = BatteryModel(backend: profileFake, store: StateStore(url: blocker.appendingPathComponent("state.json")), startPolling: false)
        await blockedModel.refresh()
        do { try await blockedModel.applyLongevityProfile(); preconditionFailure("profile persistence failure swallowed") } catch { count += 1 }
        check(profileFake.upper == 80 && blockedModel.state.preferences.target == 80, "Failed settings save rolls hardware back and preserves preferences")
        // macOS charging policy (Charge Limit / Optimized Charging) detection.
        func policyFile(_ records: [ChargePolicyRecord], boot: String) throws -> Data {
            let archiver = NSKeyedArchiver(requiringSecureCoding: false)
            archiver.setClassName("ChargeCtrlPolicy", for: ChargePolicyRecord.self)
            archiver.encode(records as NSArray, forKey: NSKeyedArchiveRootObjectKey); archiver.finishEncoding()
            return try PropertyListSerialization.data(fromPropertyList: ["bootSessionUUID": boot, "policies": archiver.encodedData], format: .binary, options: 0)
        }
        let policyData = try policyFile([.init(limit: 100, reason: "other", terminated: false), .init(limit: 80, reason: "manualChargeLimit", terminated: false), .init(limit: 60, reason: "old", terminated: true)], boot: "boot-a")
        let parsedPolicy = MacOSChargePolicy.parse(policyData, bootSession: "boot-a")
        check(parsedPolicy?.limit == 80 && parsedPolicy?.isManualLimit == true, "macOS charge cap is read from powerd's active policies, ignoring ended ones")
        let uncappedData = try policyFile([.init(limit: 100, reason: "x", terminated: false)], boot: "boot-a")
        check(MacOSChargePolicy.parse(policyData, bootSession: "boot-b") == nil && MacOSChargePolicy.parse(uncappedData, bootSession: "boot-a") == nil, "Policies from an earlier boot or at 100% do not count as a cap")
        let livePolicy = MacOSChargePolicy.read()
        check(livePolicy.map { (20...99).contains($0.limit) } ?? true, "Live macOS charging policy reads as a plausible cap or none")
        check(migrated.preferences.onboardingCompleted && !SavedState().preferences.onboardingCompleted, "Existing users skip onboarding; new users see it")
        check(PopoverPreset.all.allSatisfy { $0.widgets.allSatisfy { id in WidgetDefinition.all.contains { $0.id == id } } }, "Popover presets only use real widgets")
        check(WidgetDefinition.all.contains { $0.id == "healthGauge" } && PopoverCatalog.widgets.contains { $0.id == "healthGauge" }, "Health gauge is available on the dashboard and in the popover")
        check(BatteryHealth.grade(maximumCapacity: 96, cycles: 120) == .excellent && BatteryHealth.grade(maximumCapacity: 85, cycles: 700) == .good && BatteryHealth.grade(maximumCapacity: 74, cycles: 900) == .fair && BatteryHealth.grade(maximumCapacity: 60, cycles: 1200) == .poor, "Health gauge grades capacity with cycle count")
        check(!BatteryHealth.hasReading(maximumCapacity: 0, available: true) && !BatteryHealth.hasReading(maximumCapacity: 82, available: false) && BatteryHealth.hasReading(maximumCapacity: 82, available: true), "Health gauge hides a missing 0% reading instead of grading it Poor")
        check(ChargePreset.allCases.map(\.target) == [50, 80, 100], "Charge presets offer storage, everyday and full limits")
        let baseModes = ActiveModes.keys(calibrating: false, heatHeld: false, topUp: false, discharging: false, sailing: false, paused: false, lowPower: false)
        let allModes = ActiveModes.keys(calibrating: true, heatHeld: true, topUp: true, discharging: true, sailing: true, paused: true, lowPower: true)
        check(baseModes.isEmpty && allModes == ["calibration", "heat", "topUp", "discharge", "sailing", "paused", "lowPower"], "Active-mode chips prioritise calibration and only appear when a mode is on")
        check(BatteryModel.chargedOverLimit(percent: 85, limit: 80, topUp: false, calibrating: false, systemOverride: false) && !BatteryModel.chargedOverLimit(percent: 81, limit: 80, topUp: false, calibrating: false, systemOverride: false) && !BatteryModel.chargedOverLimit(percent: 100, limit: 80, topUp: true, calibrating: false, systemOverride: false) && !BatteryModel.chargedOverLimit(percent: 100, limit: 100, topUp: false, calibrating: false, systemOverride: false), "Over-limit notice ignores holding wobble, Top Up and a 100% limit")
        let guideFake = FakeBackend()
        let guideURL = temp.appendingPathComponent("guide.json")
        let guide = BatteryModel(backend: guideFake, store: StateStore(url: guideURL), startPolling: false)
        await guide.refresh()
        var unplugged = BatterySnapshot(); unplugged.available = true; unplugged.percent = 70
        guide.battery = unplugged
        for action in [CareAction.topUp, .discharge, .calibration] {
            do { try await guide.perform(.init(action: action, target: 50)); preconditionFailure("\(action) accepted while unplugged") } catch { count += 1 }
        }
        guide.battery = BatterySnapshot.parse(["CurrentCapacity": 70, "ExternalConnected": true, "AppleRawExternalConnected": true, "AdapterDetails": ["Watts": 30]])
        check(guide.battery.physicalAdapter, "Fixture battery is on adapter power")
        try await guide.perform(.init(action: .discharge, target: 75))
        check(guideFake.upper == 75 && !(guideFake.calls.last ?? "").contains("\"discharge\":true"), "Discharge to a level above the current charge sets the limit instead (spec: Schedule → Discharge to)")
        guide.macOSPolicy = .init(limit: 80, reason: "manualChargeLimit")
        check(guide.macOSLimitConflict == nil && guide.notices.isEmpty, "macOS cap at or above the limit is not flagged")
        guide.care?.topUp = true
        check(guide.macOSLimitConflict?.limit == 80 && guide.notices.contains { $0.kind == .macOSLimit }, "macOS cap below Top Up is flagged")
        guide.care?.topUp = false; guide.macOSPolicy = nil
        guide.careValues["systemOverride"] = true; guide.battery.charging = true; guide.battery.percent = 85
        check(guide.needsCableReconnect && guide.notices.first?.kind == .reconnectCable, "macOS calibration charging past the limit asks to reconnect the cable")
        guide.careValues["systemOverride"] = false
        let plan = SetupPlan.recommend(usage: "home", popoverPreset: "health")
        check(plan.target == 60 && plan.sailing == 5 && SetupPlan.recommend(usage: "go", popoverPreset: "power").target == 90, "Quick Setup recommends limits by usage")
        let setupResults = await guide.applySetup(plan)
        check(guideFake.upper == 60 && guideFake.lowerDelta == 5 && guideFake.heatEnabled && guide.state.preferences.popoverPreset == "health" && guide.state.preferences.onboardingCompleted && setupResults.count == 3, "Quick Setup applies limit, sailing, heat protection and popover style")
        guide.log("Test", "entry", success: true)
        guide.state.preferences.compact = true; guide.state.preferences.showDockIcon = false; guide.persist()
        guide.resetSettings()
        check(guide.state.preferences.target == 60 && !guide.state.preferences.compact && guide.state.preferences.showDockIcon && guide.state.preferences.popoverPreset == "minimalist" && !guide.state.history.isEmpty, "Reset Settings restores defaults but keeps the limit and history")
        check(!guide.state.preferences.onboardingCompleted && FileManager.default.fileExists(atPath: guideURL.path + ".before-reset"), "Reset Settings backs up the old file and shows onboarding again")
        guide.clearTaskHistory()
        let clearedHistory = try StateStore(url: guideURL).load().history
        check(guide.state.history.isEmpty && clearedHistory.isEmpty, "Clear Task History empties the saved history")
        var mapped = SoCPower()
        for (name, watts) in [("CPU Energy", 1.0), ("ECPU", 0.7), ("PCPU0", 0.3), ("ECPU0_SRAM", 0.1), ("GPU", 2.0), ("GPU Energy", 2.0), ("DISP", 0.2), ("DISPEXT", 0.1), ("DRAM", 0.5), ("AVE", 0.05)] { SoCPowerSampler.add(name: name, watts: watts, to: &mapped) }
        check(abs(mapped.total - 3.85) < 1e-9 && mapped.cpu == 1 && mapped.gpu == 2 && abs(mapped.display - 0.3) < 1e-9, "Chip power counts top-level IOReport blocks once")
        let loss = BatterySnapshot.parse(["ExternalConnected": true, "PowerTelemetryData": ["SystemPowerIn": 30000, "SystemLoad": 11000, "AdapterEfficiencyLoss": 765]])
        check(loss.adapterLossWatts == 0.765 && BatterySnapshot.parse(["PowerTelemetryData": ["AdapterEfficiencyLoss": 765]]).adapterLossWatts == nil, "Charger conversion loss only reported while adapter power flows")
        let chip = SoCPowerSampler()
        if chip.available {
            _ = chip.sample(); try await Task.sleep(nanoseconds: 600_000_000)
            let reading = chip.sample()
            check(reading.map { $0.total > 0 && $0.total < 200 && $0.cpu > 0 } ?? false, "Live chip power is measured and physically plausible")
        }
        count += try await ParityChecks.run(temp: temp)
        print("Passed \(count) native checks covering live telemetry, units, scheduling, persistence, automation, backend failures and conflict handling.")
        print("Live telemetry: \(live.percent)%, \(live.cycles) cycles, \(String(format: "%.2f", live.temperature ?? 0)) °C")
    }
}
#endif
