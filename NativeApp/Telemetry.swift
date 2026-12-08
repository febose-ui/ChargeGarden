import Foundation
import AppKit
import CoreAudio
import IOKit

/// One rule for measured consumption, shared by the power graph, telemetry history and the
/// battery-only runtime estimate.
///
/// A finite positive SystemLoad is a direct measurement and is used even while charging.
/// Otherwise only a finite, genuinely negative cell wattage is a discharge reading. Positive
/// battery watts are charge power, and an asserted charging state makes a negative reading
/// contradictory rather than a discharge. Anything else is unavailable; callers must show "—"
/// rather than guess a rate.
enum MeasuredConsumption {
    /// The existing noise floor: below this, neither SystemLoad nor a discharge is a usable rate.
    static let minimumWatts = 0.1

    static func watts(systemWatts: Double?, batteryWatts: Double, available: Bool = true, charging: Bool? = nil) -> Double? {
        guard available else { return nil }
        if let systemWatts, systemWatts.isFinite, systemWatts > minimumWatts { return systemWatts }
        guard batteryWatts.isFinite, charging != true else { return nil }
        let discharge = -batteryWatts
        return discharge > minimumWatts ? discharge : nil
    }
}

struct TelemetryPoint: Codable, Identifiable {
    var time = Date()
    var percent: Double
    var temperature: Double?
    var batteryWatts: Double
    var systemWatts: Double?
    /// nil when the snapshot did not carry enough operands for a real health calculation.
    var health: Double?
    var cycles: Int?
    /// Explicit availability written beside the two legacy numeric keys. nil means the row
    /// predates these keys or was re-saved by an older build; those rows are decoded by the
    /// legacy policy in `init(from:)`. New rows always write both flags.
    var healthAvailable: Bool?
    var cyclesAvailable: Bool?
    /// nil in history saved before this field existed; the insights fall back to inferring
    /// plug state from charge power instead of guessing.
    var plugged: Bool?
    var id: Date { time }
    /// Presentation-only marker set on a sampled copy when the raw history has a recording gap
    /// immediately before this point. It never enters the file or the in-memory history; the
    /// chart uses it to end the previous line at the last real sample before the gap.
    var breakBefore = false
    private enum CodingKeys: String, CodingKey { case time, percent, temperature, batteryWatts, systemWatts, health, cycles, healthAvailable, cyclesAvailable, plugged }
    /// Consumption for battery-only estimates and the power graph, using the shared
    /// `MeasuredConsumption` rule. History rows do not store the charging flag, so a negative
    /// cell wattage is the only signed-discharge evidence they carry.
    var consumptionWatts: Double? {
        MeasuredConsumption.watts(systemWatts: systemWatts, batteryWatts: batteryWatts)
    }
}
extension BatterySnapshot {
    /// Live-snapshot form of the same rule. Unlike a history row, the snapshot carries the
    /// charging flag, so a negative wattage while charging is rejected as contradictory.
    var consumptionWatts: Double? {
        MeasuredConsumption.watts(systemWatts: systemWatts, batteryWatts: watts, available: available, charging: charging)
    }
}
extension TelemetryPoint {
    /// History compatibility, in place and without a migration or a file rewrite:
    ///
    /// * New rows always write a numeric `health` — 0 when nothing was measured — plus an
    ///   explicit `healthAvailable` flag. The previous committed reader has a non-optional
    ///   `health` and would reject a row whose key was omitted. `cycles` remains optional and
    ///   is written only when measured, with `cyclesAvailable` beside it.
    /// * The previous committed reader decodes every row of new history. Measured values are
    ///   unchanged; an absent health sample appears as the old 0 placeholder (exactly what
    ///   that build wrote for missing operands), and an absent cycle count as nil/no point.
    /// * If a downgraded build re-saves the file it drops the two availability flags.
    ///   Re-upgrading applies the legacy policy below: health 0 is absence, health > 0 is
    ///   measured, cycles present (including 0) is measured and cycles missing is absence.
    ///   No row or measured value is lost. The one unavoidable ambiguity is that an old build
    ///   recording a missing CycleCount writes 0, which re-upgrades as a measured zero.
    /// * Legacy files, and rows re-saved by an old build, have no flags: health 0 is absence
    ///   because a measured 0% maximum capacity is not plausible on a working battery; cycles 0
    ///   stays measured because a real 0-cycle battery is valid and the old file cannot
    ///   distinguish it from a missing key.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        time = try container.decode(Date.self, forKey: .time)
        percent = try container.decode(Double.self, forKey: .percent)
        temperature = try container.decodeIfPresent(Double.self, forKey: .temperature)
        batteryWatts = try container.decode(Double.self, forKey: .batteryWatts)
        systemWatts = try container.decodeIfPresent(Double.self, forKey: .systemWatts)
        let storedHealth = try container.decodeIfPresent(Double.self, forKey: .health)
        if let available = try container.decodeIfPresent(Bool.self, forKey: .healthAvailable) {
            healthAvailable = available
            health = available ? storedHealth : nil
        } else {
            healthAvailable = nil
            health = storedHealth.flatMap { $0 > 0 ? $0 : nil }
        }
        let storedCycles = try container.decodeIfPresent(Int.self, forKey: .cycles)
        if let available = try container.decodeIfPresent(Bool.self, forKey: .cyclesAvailable) {
            cyclesAvailable = available
            cycles = available ? storedCycles : nil
        } else {
            cyclesAvailable = nil
            cycles = storedCycles
        }
        plugged = try container.decodeIfPresent(Bool.self, forKey: .plugged)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(time, forKey: .time)
        try container.encode(percent, forKey: .percent)
        try container.encodeIfPresent(temperature, forKey: .temperature)
        try container.encode(batteryWatts, forKey: .batteryWatts)
        try container.encodeIfPresent(systemWatts, forKey: .systemWatts)
        // The previous committed reader requires this key. 0 is that reader's own placeholder
        // for missing operands; the flag, which it ignores, tells this build it is absence.
        try container.encode(health ?? 0, forKey: .health)
        try container.encodeIfPresent(cycles, forKey: .cycles)
        try container.encodeIfPresent(healthAvailable, forKey: .healthAvailable)
        try container.encodeIfPresent(cyclesAvailable, forKey: .cyclesAvailable)
        try container.encodeIfPresent(plugged, forKey: .plugged)
    }
}
/// A battery-only runtime estimate, or the explicit reason one cannot be computed.
///
/// It is deliberately not a prediction of wall-clock runtime under a charger: it divides the
/// present state of charge by a measured consumption rate. Current mode uses the latest battery
/// snapshot's percent/capacity/voltage and never a historical percentage; the averaging modes
/// keep the existing last-15-minute/last-hour window and take the state of charge from the newest
/// sample inside that same window.
enum BatteryRuntimeEstimate: Equatable {
    enum Basis: Equatable {
        case currentSnapshot
        case average(minutes: Int)
    }
    enum Unavailable: String, Equatable {
        case noBatteryReading = "no current battery reading"
        case incompleteBatteryReading = "current battery reading is incomplete"
        case noCurrentStateOfCharge = "no current state of charge"
        case noMeasuredConsumption = "no measured consumption"
        case noSamplesInWindow = "no samples in the averaging window"
        case noMeasuredConsumptionInWindow = "no measured consumption in the averaging window"
        case noStateOfChargeInWindow = "no state of charge in the averaging window"
    }

    case hours(Double, basis: Basis)
    case unavailable(Unavailable, basis: Basis)

    var hours: Double? {
        if case .hours(let hours, _) = self { return hours }
        return nil
    }
    var basis: Basis {
        switch self {
        case .hours(_, let basis), .unavailable(_, let basis): return basis
        }
    }
    var unavailable: Unavailable? {
        if case .unavailable(let reason, _) = self { return reason }
        return nil
    }
    /// The result is always derived from battery capacity and a measured rate; it is never a
    /// prediction of runtime under a charger.
    var isBatteryOnly: Bool { true }
}

@MainActor final class TelemetryHistory: ObservableObject {
    /// The slowest spacing the writer itself leaves between adjacent stored samples: background
    /// polling runs once a minute and history older than an hour is compacted to one point per
    /// minute. Visible sampling is faster. A much longer raw interval is a recording gap (the Mac
    /// slept or sampling stopped), not a sampling cadence.
    static let storedSampleSpacing: TimeInterval = 60
    /// Not @Published: graphs are only told about new samples while they are on screen.
    var points: [TelemetryPoint] = [] {
        willSet { if publishesChanges { objectWillChange.send() } else { changedWhileHidden = true } }
        didSet { contentRevision += 1 }
    }
    /// Monotonic mutation count for memoized derived presentation. Unlike count+last-time it
    /// changes for compaction, restoration prepends and same-shape rewrites, so no stale chart
    /// series can survive any history edit.
    private(set) var contentRevision = 0
    private var changedWhileHidden = false
    var publishesChanges = true { didSet { if publishesChanges && !oldValue && changedWhileHidden { changedWhileHidden = false; objectWillChange.send() } } }
    private let file: URL
    private var lastSave = Date()
    private var lastPrune = Date.distantPast
    var dirty = false
    private var saveRevision = 0
    private static let writer = DispatchQueue(label: "local.chargegarden.telemetry-writer", qos: .background)
    init(file: URL? = nil) {
        self.file = file ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ChargeGarden/telemetry.json")
        // Decode and compact the saved day of history off the main thread so launch stays lean.
        let file = self.file
        Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: file) else { return }
            let compacted = Self.savedPoints(from: data, now: Date())
            await MainActor.run { [weak self, compacted] in
                guard let self, !compacted.isEmpty else { return }
                // Keep samples taken while loading; only prepend older saved ones.
                let firstLive = self.points.first?.time ?? .distantFuture
                self.points = compacted.filter { $0.time < firstLive } + self.points
            }
        }
    }
    /// Decodes and bounds persisted history. A crash can only leave the old atomic file or a
    /// truncated new one; for the truncated case, keep every complete row before the damaged
    /// tail instead of discarding a whole day. Corruption inside an earlier row still fails the
    /// file honestly because guessing object boundaries there could resurrect malformed data.
    nonisolated static func savedPoints(from data: Data, now: Date) -> [TelemetryPoint] {
        let decoder = JSONDecoder()
        let saved = (try? decoder.decode([TelemetryPoint].self, from: data)) ?? repairedTail(data).flatMap { try? decoder.decode([TelemetryPoint].self, from: $0) } ?? []
        let cutoff = now.addingTimeInterval(-86400)
        let compactCutoff = now.addingTimeInterval(-3600)
        let sorted = saved.filter { $0.time > cutoff }.sorted { $0.time < $1.time }
        var recent: [TelemetryPoint] = []
        recent.reserveCapacity(min(sorted.count, 2200))
        for point in sorted {
            if point.time >= compactCutoff || recent.last.map({ point.time.timeIntervalSince($0.time) >= 60 }) ?? true { recent.append(point) }
        }
        return recent
    }
    /// Removes an incomplete final JSON object and closes the array. Only the tail is repaired:
    /// the last complete object's closing brace is unambiguous, while damage in the middle is not.
    nonisolated static func repairedTail(_ data: Data) -> Data? {
        guard var text = String(data: data, encoding: .utf8), text.first == "[", text.last != "]" else { return nil }
        guard let close = text.lastIndex(of: "}") else { return nil }
        text = String(text[...close])
        while text.last?.isWhitespace == true { text.removeLast() }
        if text.last == "," { text.removeLast() }
        return Data((text + "]").utf8)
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
    /// Binary search: index of the first point after `date` (points are time-ordered). Used to
    /// close the averaging window at the caller's clock instead of including future timestamps.
    func firstIndex(after date: Date) -> Int {
        var low = 0, high = points.count
        while low < high { let mid = (low + high) / 2; if points[mid].time <= date { low = mid + 1 } else { high = mid } }
        return low
    }
    func append(_ snapshot: BatterySnapshot, minimumSpacing: TimeInterval = 5) {
        let now = Date()
        guard snapshot.available, points.last.map({ now.timeIntervalSince($0.time) >= minimumSpacing }) ?? true else { return }
        // A level-only sample is available but has no health operands or CycleCount. Store that
        // as absence, not the model's 0 defaults: a zero would plot a false 0% health or
        // 0-cycle dip. A CycleCount IOKit actually reported as 0 is kept as a real zero.
        // The explicit flags keep that distinction; the encoder still writes the old numeric
        // health key so a previous build can decode the file (see TelemetryPoint's extension).
        points.append(.init(percent: Double(snapshot.percent), temperature: snapshot.temperature, batteryWatts: snapshot.watts, systemWatts: snapshot.systemWatts,
                            health: snapshot.healthAvailable ? Double(snapshot.maximumHealth) : nil,
                            cycles: snapshot.cycleCountReported ? snapshot.cycles : nil,
                            healthAvailable: snapshot.healthAvailable, cyclesAvailable: snapshot.cycleCountReported,
                            plugged: snapshot.plugged))
        dirty = true; saveRevision += 1
        // Points are time-ordered: drop expired ones from the front once a minute instead of
        // filtering the whole day on every sample.
        if now.timeIntervalSince(lastPrune) >= 60 {
            lastPrune = now
            let cutoff = now.addingTimeInterval(-86400)
            if let first = points.firstIndex(where: { $0.time > cutoff }), first > 0 { points.removeFirst(first) }
            compact(before: now.addingTimeInterval(-3600), spacing: Self.storedSampleSpacing)
        }
        // Persist every 10 minutes (and on sleep/quit) rather than rewriting the file each minute.
        if now.timeIntervalSince(lastSave) >= 600 { save() }
    }
    func save() {
        guard dirty else { return }
        let snapshot = points, file = file, revision = saveRevision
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
                    guard let self, self.saveRevision == revision else { return }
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
    /// Battery-only runtime estimate (hours). "Current" uses the latest snapshot's own
    /// percent/capacity/voltage; the averaging modes keep the existing window semantics and take
    /// the state of charge from the newest sample inside that window. Timestamps after `now` are
    /// outside the window, so a clock jump or a corrupt future row cannot contribute. Missing or
    /// contradictory readings return an explicit unavailable case instead of a guessed rate.
    func runtimeEstimate(snapshot: BatterySnapshot, averagingMinutes: Int, now: Date = Date()) -> BatteryRuntimeEstimate {
        let basis: BatteryRuntimeEstimate.Basis = averagingMinutes == 0 ? .currentSnapshot : .average(minutes: averagingMinutes)
        guard snapshot.available else { return .unavailable(.noBatteryReading, basis: basis) }
        guard snapshot.capacity > 0, snapshot.voltage.isFinite, snapshot.voltage > 0 else {
            return .unavailable(.incompleteBatteryReading, basis: basis)
        }
        let watts: Double
        let percent: Double
        if averagingMinutes == 0 {
            guard (1...100).contains(snapshot.percent) else { return .unavailable(.noCurrentStateOfCharge, basis: basis) }
            guard let current = snapshot.consumptionWatts else { return .unavailable(.noMeasuredConsumption, basis: basis) }
            watts = current
            percent = Double(snapshot.percent)
        } else {
            // An average needs readings inside the window and a state of charge from that same
            // window; a stale point plus one current wattage would be a mislabelled "Current".
            let start = firstIndex(atOrAfter: now.addingTimeInterval(-Double(averagingMinutes) * 60))
            let end = firstIndex(after: now)
            guard start < end else { return .unavailable(.noSamplesInWindow, basis: basis) }
            let samples = points[start..<end]
            let consumption = samples.compactMap(\.consumptionWatts)
            guard !consumption.isEmpty else { return .unavailable(.noMeasuredConsumptionInWindow, basis: basis) }
            guard let latest = samples.last, latest.percent.isFinite, (1...100).contains(latest.percent) else {
                return .unavailable(.noStateOfChargeInWindow, basis: basis)
            }
            watts = consumption.reduce(0, +) / Double(consumption.count)
            percent = latest.percent
        }
        let hours = Double(snapshot.capacity) / 1000 * snapshot.voltage * percent / 100 / watts
        guard watts.isFinite, watts > MeasuredConsumption.minimumWatts, hours.isFinite, hours > 0 else {
            return .unavailable(.noMeasuredConsumption, basis: basis)
        }
        return .hours(hours, basis: basis)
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
