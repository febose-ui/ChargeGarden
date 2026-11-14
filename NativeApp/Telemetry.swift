import Foundation
import AppKit
import CoreAudio
import IOKit

struct TelemetryPoint: Codable, Identifiable {
    var id = UUID()
    var time = Date()
    var percent: Double
    var temperature: Double?
    var batteryWatts: Double
    var systemWatts: Double?
    var health: Double
    var cycles: Int?
    // The identifier is display-only; leaving it out of the file shrinks history by about 60%.
    private enum CodingKeys: String, CodingKey { case time, percent, temperature, batteryWatts, systemWatts, health, cycles }
}
@MainActor final class TelemetryHistory: ObservableObject {
    /// Not @Published: graphs are only told about new samples while they are on screen.
    var points: [TelemetryPoint] = [] { willSet { if publishesChanges { objectWillChange.send() } } }
    var publishesChanges = true { didSet { if publishesChanges && !oldValue { objectWillChange.send() } } }
    private let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ChargeGarden/telemetry.json")
    private var lastSave = Date()
    private var lastPrune = Date.distantPast
    private var dirty = false
    private static let writer = DispatchQueue(label: "local.chargegarden.telemetry-writer", qos: .background)
    init() {
        // Decode the saved day of history off the main thread so launch is not blocked by it.
        let file = file
        Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([TelemetryPoint].self, from: data) else { return }
            let cutoff = Date().addingTimeInterval(-86400)
            let recent = saved.filter { $0.time > cutoff }.sorted { $0.time < $1.time }
            await MainActor.run { [weak self] in
                guard let self, !recent.isEmpty else { return }
                // Keep samples taken while loading; only prepend older saved ones.
                let firstLive = self.points.first?.time ?? .distantFuture
                self.points = recent.filter { $0.time < firstLive } + self.points
            }
        }
    }
    /// Thins history older than `date` to one point per `spacing` seconds: the last hour keeps full
    /// detail, the rest of the day keeps ~1,400 points instead of up to 8,600.
    func compact(before date: Date, spacing: TimeInterval) {
        let end = firstIndex(atOrAfter: date)
        guard end > 1 else { return }
        var kept: [TelemetryPoint] = []; kept.reserveCapacity(end)
        for point in points[..<end] where kept.last.map({ point.time.timeIntervalSince($0.time) >= spacing }) ?? true { kept.append(point) }
        guard kept.count < end else { return }
        points.replaceSubrange(..<end, with: kept)
    }
    /// Binary search: index of the first point at or after `date` (points are time-ordered).
    func firstIndex(atOrAfter date: Date) -> Int {
        var low = 0, high = points.count
        while low < high { let mid = (low + high) / 2; if points[mid].time < date { low = mid + 1 } else { high = mid } }
        return low
    }
    func append(_ snapshot: BatterySnapshot, minimumSpacing: TimeInterval = 5) {
        let now = Date()
        guard snapshot.available, points.last.map({ now.timeIntervalSince($0.time) >= minimumSpacing }) ?? true else { return }
        points.append(.init(percent: Double(snapshot.percent), temperature: snapshot.temperature, batteryWatts: snapshot.watts, systemWatts: snapshot.systemWatts, health: Double(snapshot.maximumHealth), cycles: snapshot.cycles))
        dirty = true
        // Points are time-ordered: drop expired ones from the front once a minute instead of
        // filtering the whole day on every sample.
        if now.timeIntervalSince(lastPrune) >= 60 {
            lastPrune = now
            let cutoff = now.addingTimeInterval(-86400)
            if let first = points.firstIndex(where: { $0.time > cutoff }), first > 0 { points.removeFirst(first) }
            compact(before: now.addingTimeInterval(-3600), spacing: 60)
        }
        // Persist every 10 minutes (and on sleep/quit) rather than rewriting the file each minute.
        if now.timeIntervalSince(lastSave) >= 600 { save() }
    }
    func save() {
        guard dirty else { return }
        dirty = false; lastSave = Date()
        let snapshot = points, file = file
        Self.writer.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }
    /// Blocks until queued writes finish; used when the app quits.
    func flush() { save(); Self.writer.sync {} }
    func remainingHours(capacity: Int, voltage: Double, currentWatts: Double, averagingMinutes: Int) -> Double? {
        let samples = points[firstIndex(atOrAfter: Date().addingTimeInterval(-Double(averagingMinutes) * 60))...]
        let consumption = samples.compactMap { point -> Double? in
            let value = point.systemWatts ?? abs(point.batteryWatts)
            return value > 0.1 ? value : nil
        }
        let watts = averagingMinutes == 0 || consumption.isEmpty ? abs(currentWatts) : consumption.reduce(0, +) / Double(consumption.count)
        guard watts > 0.1, capacity > 0, voltage > 0 else { return nil }
        let percent = points.last?.percent ?? 0
        return Double(capacity) / 1000 * voltage * percent / 100 / watts
    }
}
struct EnergyProcess: Decodable, Equatable {
    var pid: Int32
    var name: String
    var impact: Double
}
/// The "advanced" Sleep Behavior options that apply while ChargeGarden keeps the Mac awake
/// (Disable Sleep until Charge Limit, Sleep Control, Discharge with the lid closed, Calibration):
/// keep the display on ("Never"), mute while the display is off, lock when the lid closes.
/// Lid and display changes arrive as notifications, so nothing is polled for them.
@MainActor final class SleepExtras {
    private var muteSnapshot: (AudioObjectID, UInt32)?
    private var previousLidClosed = SleepExtras.lidClosed()
    private var clamshell: ClamshellMonitor?
    private var screenObservers: [NSObjectProtocol] = []
    /// Registers the lid and display observers only while one of the options is on.
    func configure(model: BatteryModel) {
        let p = model.state.preferences
        let wanted = p.muteDuringDisplaySleep || p.lockWhenLidClosed
        if wanted && clamshell == nil {
            clamshell = ClamshellMonitor { [weak model, weak self] in Task { @MainActor in if let model { self?.synchronize(model: model) } } }
            let workspace = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
                screenObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak model, weak self] _ in Task { @MainActor in if let model { self?.synchronize(model: model) } } })
            }
        } else if !wanted && clamshell != nil {
            clamshell = nil
            screenObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver); screenObservers = []
        }
    }
    func synchronize(model: BatteryModel) {
        let p = model.state.preferences
        guard p.muteDuringDisplaySleep || p.lockWhenLidClosed || muteSnapshot != nil else { return }
        let prevented = model.sleepPreventedByChargeGarden
        let displayAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0 || Self.lidClosed() && !Self.externalDisplayConnected()
        if p.muteDuringDisplaySleep && prevented && displayAsleep { muteIfNeeded() } else { restoreMute() }
        let closed = Self.lidClosed()
        if SleepPolicy.shouldLock(lidJustClosed: closed && !previousLidClosed, enabled: p.lockWhenLidClosed, sleepPrevented: prevented, pluggedIn: model.battery.physicalAdapter, externalDisplay: Self.externalDisplayConnected()) {
            if let library = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY) {
                defer { dlclose(library) }
                if let pointer = dlsym(library, "SACLockScreenImmediate") {
                    typealias LockScreen = @convention(c) () -> Int32
                    _ = unsafeBitCast(pointer, to: LockScreen.self)()
                    model.log("Lock Screen", "Locked because the lid closed while ChargeGarden kept the Mac awake.", success: true)
                } else { model.message = "Screen lock is unavailable on this macOS version." }
            } else { model.message = "Screen lock framework is unavailable." }
        }
        previousLidClosed = closed
    }
    static func lidClosed() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain")); guard service != 0 else { return false }; defer { IOObjectRelease(service) }
        return (IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool) ?? false
    }
    /// Any online display that isn't the built-in panel (clamshell mode needs one).
    static func externalDisplayConnected() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }
    private func muteIfNeeded() {
        guard muteSnapshot == nil else { return }
        var device = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return }
        address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var previous = UInt32(0); size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &previous) == noErr else { return }
        var muted = UInt32(1)
        if AudioObjectSetPropertyData(device, &address, 0, nil, size, &muted) == noErr { muteSnapshot = (device, previous) }
    }
    func restoreMute() {
        guard let (device, previous) = muteSnapshot else { return }
        var value = previous
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr { muteSnapshot = nil }
    }
}
enum SleepPolicy {
    /// Spec: lock when the lid closes while plugged in, sleep is disabled by ChargeGarden and no
    /// external display is connected.
    static func shouldLock(lidJustClosed: Bool, enabled: Bool, sleepPrevented: Bool, pluggedIn: Bool, externalDisplay: Bool) -> Bool {
        lidJustClosed && enabled && sleepPrevented && pluggedIn && !externalDisplay
    }
    /// "Allow Display Sleep and Screen Saver": Follow macOS lets the display sleep; Never holds it on
    /// while ChargeGarden keeps the system awake.
    static func holdDisplay(neverSleepDisplay: Bool, sleepPrevented: Bool) -> Bool { neverSleepDisplay && sleepPrevented }
}
/// Fires on lid open/close (IOPMrootDomain clamshell interest message) without polling.
final class ClamshellMonitor {
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private let handler: () -> Void
    init(handler: @escaping () -> Void) {
        self.handler = handler
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        defer { IOObjectRelease(root) }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { context, _, messageType, _ in
            // kIOPMMessageClamshellStateChange
            guard messageType == 0xE003_4100, let context else { return }
            Unmanaged<ClamshellMonitor>.fromOpaque(context).takeUnretainedValue().handler()
        }, context, &notifier)
    }
    deinit {
        if notifier != 0 { IOObjectRelease(notifier) }
        if let port { IONotificationPortDestroy(port) }
    }
}
