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
    /// nil in history saved before this field existed; the insights fall back to inferring
    /// plug state from charge power instead of guessing.
    var plugged: Bool?
    // The identifier is display-only; leaving it out of the file shrinks history by about 60%.
    private enum CodingKeys: String, CodingKey { case time, percent, temperature, batteryWatts, systemWatts, health, cycles, plugged }
    /// Consumption for battery-only estimates and the power graph: macOS system load when it is
    /// reported, otherwise the cell's discharge power. Positive batteryWatts is charge power and
    /// must never be shown as consumption. Missing readings stay unavailable.
    var consumptionWatts: Double? {
        if let system = systemWatts, system > 0.1 { return system }
        let discharge = -batteryWatts
        return discharge > 0.1 ? discharge : nil
    }
}
@MainActor final class TelemetryHistory: ObservableObject {
    /// Not @Published: graphs are only told about new samples while they are on screen.
    var points: [TelemetryPoint] = [] { willSet { if publishesChanges { objectWillChange.send() } else { changedWhileHidden = true } } }
    private var changedWhileHidden = false
    var publishesChanges = true { didSet { if publishesChanges && !oldValue && changedWhileHidden { changedWhileHidden = false; objectWillChange.send() } } }
    private let file: URL
    private var lastSave = Date()
    private var lastPrune = Date.distantPast
    var dirty = false
    private var revision = 0
    private static let writer = DispatchQueue(label: "local.chargegarden.telemetry-writer", qos: .background)
    init(file: URL? = nil) {
        self.file = file ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ChargeGarden/telemetry.json")
        // Decode the saved day of history off the main thread so launch is not blocked by it.
        let file = self.file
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
        points.append(.init(percent: Double(snapshot.percent), temperature: snapshot.temperature, batteryWatts: snapshot.watts, systemWatts: snapshot.systemWatts, health: Double(snapshot.maximumHealth), cycles: snapshot.cycles, plugged: snapshot.plugged))
        dirty = true; revision += 1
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
        let snapshot = points, file = file, revision = revision
        // Throttle from the attempt, not the success: a failing disk (or a sample landing while
        // the write runs) would otherwise re-encode and rewrite the whole day on every sample.
        // A failed batch stays dirty and is retried at the next interval, sleep or quit.
        lastSave = Date()
        Self.writer.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
                // Only retire the dirty bit if nothing newer was appended while the write ran;
                // a failed write leaves it set so the next save (or flush) retries the batch.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.revision == revision else { return }
                    self.dirty = false
                }
            } catch { /* Leave dirty set: no sample is lost to a transient I/O failure. */ }
        }
    }
    /// Blocks until the pending history is written; used when the app quits. A failed write keeps
    /// the data dirty so a later call can retry instead of silently dropping the batch.
    func flush() {
        guard dirty else { return }
        let snapshot = points, file = file
        var succeeded = false
        Self.writer.sync {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
                succeeded = true
            } catch { /* Keep dirty so the next save retries. */ }
        }
        if succeeded { dirty = false; lastSave = Date() }
    }
    /// Battery-only runtime estimate (hours). `currentWatts` is a *positive consumption* figure
    /// supplied by the caller: macOS system load when available, otherwise the battery's discharge
    /// power. Pass 0 when there is no trustworthy consumption reading (e.g. charging on a Mac that
    /// does not report SystemLoad) so an unknown rate is shown as "—" instead of a wrong number.
    func remainingHours(capacity: Int, voltage: Double, currentWatts: Double, averagingMinutes: Int) -> Double? {
        guard !points.isEmpty, capacity > 0, voltage > 0 else { return nil }
        let samples = points[firstIndex(atOrAfter: Date().addingTimeInterval(-Double(averagingMinutes) * 60))...]
        let watts: Double
        let percent: Double
        if averagingMinutes == 0 {
            // "Current" uses the caller's instantaneous rate and the latest state of charge.
            watts = currentWatts
            percent = points.last?.percent ?? 0
        } else {
            // An average needs readings inside the window and a state of charge from that same
            // window; a stale point plus one current wattage would be a mislabelled "Current".
            let consumption = samples.compactMap(\.consumptionWatts)
            guard !consumption.isEmpty, let samplePercent = samples.last?.percent else { return nil }
            watts = consumption.reduce(0, +) / Double(consumption.count)
            percent = samplePercent
        }
        guard watts > 0.1, percent > 0 else { return nil }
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
