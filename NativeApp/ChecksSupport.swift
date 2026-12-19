#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

@MainActor final class FakeBackend: ChargingBackend {
    var calls: [String] = []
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
    func rawRequest(_ endpoint: String, method: String, body: Data?) async throws -> Data {
        let raw = body.map { String(decoding: $0, as: UTF8.self) } ?? ""
        let label = String(endpoint.dropFirst()) + (raw.isEmpty ? "" : " " + raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
        calls.append(label)
        switch endpoint {
        case "/lower-limit-delta":
            guard let value = Int(raw) else { throw AutomationError.daemon(.invalidJSON) }
            if value < 0 || upper - value < 10 { throw AutomationError.daemon(.invalidLowerLimitDelta) }
            lowerDelta = value
        case "/prevent-idle-sleep":
            sleepSettings["preventIdleSleep"] = raw == "true"
        case "/prevent-system-sleep":
            sleepSettings["preventSystemSleep"] = raw == "true"
        case "/disable-charging-pre-sleep":
            sleepSettings["disableChargingPreSleep"] = raw == "true"
        case "/magsafe-led":
            guard raw.contains("enabled") || raw.contains("disabled") || raw.contains("always-off") else { throw AutomationError.daemon(.invalidMagSafeMode) }
        case "/calibration/start", "/calibration/pause", "/calibration/resume", "/calibration/cancel":
            guard method == DaemonHTTPMethod.post else { throw AutomationError.daemon(.unexpectedResponse) }
        default:
            throw AutomationError.daemon(.unexpectedResponse)
        }
        return Data(#"{"ok":true}"#.utf8)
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

@MainActor final class NativeCheckContext {
    var count: Int = 0
    var failures = 0
    var live: BatterySnapshot = BatterySnapshot()
    var fixture: BatterySnapshot = BatterySnapshot()
    var command: CommandResult!
    var missing: CommandResult!
    var task: ScheduledTask = ScheduledTask()
    var request: AutomationRequest!
    var temp: URL!
    var store: StateStore!
    var readoutStart: Date = Date()
    var pluggedReading: BatterySnapshot = BatterySnapshot()
    var unpluggedReading: BatterySnapshot = BatterySnapshot()
    var freshness: BatteryReadout = BatteryReadout()
    var standardPopoverSize: CGSize = CGSize()
    var narrowPopoverSize: CGSize = CGSize()
    var measuredHealth: (readout: BatteryHealthReadout, normal: NSSize, narrow: NSSize)!
    var healthGraph: TelemetryGraph!
    var denseGraph: TelemetryGraph!
    var densePoints: [TelemetryPoint] = []
    var denseSegments: [[ChartSample]] = []
    var alternatingNow: Date = Date()
    var alternatingHistory: TelemetryHistory!
    var alternatingModel: BatteryModel!
    var temperatureGraph: TelemetryGraph!
    var levelGraph: TelemetryGraph!
    var migrated: SavedState = SavedState()

    func check(_ predicate: @autoclosure () -> Bool, _ message: String) {
        if !predicate() {
            failures += 1
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
        }
        count += 1
    }

    func date(_ string: String) -> Date { ISO8601DateFormatter().date(from: string)! }

    @MainActor func hostedImage(_ hosting: NSView) -> NSImage? {
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let image = NSImage(size: hosting.bounds.size)
        image.addRepresentation(rep)
        return image
    }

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
}
#endif
