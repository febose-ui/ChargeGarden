import Foundation
import AppKit
import CoreFoundation
import IOKit
import IOKit.pwr_mgt
import IOKit.ps

struct CommandResult { let code: Int32; let output: String }
func execute(_ executable: String, _ arguments: [String], timeout: Double = 15) async -> CommandResult {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardOutput = pipe; process.standardError = pipe
            do {
                try process.run()
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning {
                        process.terminate()
                        // A child that ignores SIGTERM would leave readDataToEndOfFile blocked and
                        // both callers (helper install/remove) hold `busy` across this await.
                        // Escalate after a grace period so the caller always resumes.
                        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                        }
                    }
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: CommandResult(code: process.terminationStatus, output: String(decoding: data, as: UTF8.self)))
            } catch { continuation.resume(returning: CommandResult(code: -1, output: error.localizedDescription)) }
        }
    }
}

/// The OS's own time estimate, with the direction and the observed fact that made it applicable.
/// Time-to-full and time-to-empty are different values for different conditions; keeping the
/// direction in the value prevents a stale `AvgTimeToEmpty` from being presented as time to full
/// (or the reverse) just because `IsCharging` was false or missing.
struct BatterySystemTimeEstimate: Equatable {
    enum Direction: String, Equatable { case toFull, toEmpty }
    /// Why the OS minutes describe this reading. `charging` and `unplugged` are explicit source
    /// facts; `signedDischarge` is a confirmed negative cell current, used when the source is
    /// plugged in or its key is missing. It keeps a time-to-empty valid without asserting that
    /// the Mac is on battery (the copy only says "while plugged in" when that was observed).
    enum Basis: String, Equatable { case charging, unplugged, signedDischarge }
    var direction: Direction
    var minutes: Int
    var basis: Basis
}

struct BatterySnapshot: Equatable {
    var percent = 0
    var hardwarePercent: Double?
    var charging = false
    /// Whether IOKit actually reported `IsCharging`. A missing key is not "not charging".
    var chargingKnown = false
    var plugged = false
    /// Whether IOKit actually reported `ExternalConnected`. A missing key is not "unplugged".
    var sourceKnown = false
    var physicalAdapter = false
    var full = false
    var cycles = 0
    /// Whether IOKit actually reported CycleCount. `cycles` remains 0 when the key is absent,
    /// so presentation must use this flag to tell a real 0-cycle battery from a missing field.
    var cycleCountAvailable = false
    var health = 0
    var temperature: Double?
    var watts = 0.0
    var adapterWatts: Double?
    var systemWatts: Double?
    /// Power lost converting adapter input for the Mac (charger/regulator inefficiency).
    var adapterLossWatts: Double?
    var available = false
    var adapterName = "Power adapter"
    var voltage = 0.0
    var capacity = 0
    var design = 0
    var condition = "Unknown"
    var adapterVoltage = 0.0
    var adapterCurrent = 0.0
    var adapterMaxWatts = 0.0
    var adapterManufacturer = "—"
    var adapterFirmware: String?
    /// The OS estimate accepted for this reading, already matched to the observed condition.
    var systemTimeEstimate: BatterySystemTimeEstimate?
    var rawMaximumCapacity = 0
    /// The fields that drive the menu bar icon, title and charging logic. The watt sign is
    /// included because a plugged-in Mac running from its battery is a different live state
    /// even when the plug and charging booleans do not change.
    var menuFingerprint: [Int] {
        [percent, charging ? 1 : 0, chargingKnown ? 1 : 0, plugged ? 1 : 0, sourceKnown ? 1 : 0,
         physicalAdapter ? 1 : 0, full ? 1 : 0, available ? 1 : 0, watts < -0.5 ? 1 : 0]
    }
    var maximumHealth: Int { design > 0 && rawMaximumCapacity > 0 ? Self.clampedPercent(Double(rawMaximumCapacity) / Double(design) * 100) : health }
    /// A ratio as a 0...100 percentage. Corrupt operands can make the ratio non-finite or
    /// larger than `Int` can hold, and `Int(_:)` traps on both; a missing value is 0 and an
    /// overflowing one is capped at 100.
    static func clampedPercent(_ ratio: Double) -> Int {
        guard ratio.isFinite else { return 0 }
        return min(100, max(0, Int(exactly: ratio.rounded()) ?? 100))
    }
    /// IOKit omits health keys rather than reporting measured zeros, so the model's 0/"Unknown"
    /// defaults mean "not reported". These gates keep presentation from turning a missing key into
    /// a real 0 mAh capacity, an Unknown condition, or a 0% health reading.
    var designCapacityAvailable: Bool { available && design > 0 }
    var maximumCapacityAvailable: Bool { available && rawMaximumCapacity > 0 }
    var nominalCapacityAvailable: Bool { available && capacity > 0 }
    var conditionReported: Bool {
        guard available else { return false }
        let text = condition.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && text.caseInsensitiveCompare("Unknown") != .orderedSame
    }
    var healthAvailable: Bool { available && maximumHealth > 0 }
    var cycleCountReported: Bool { available && cycleCountAvailable }
    static func temperatureCelsius(raw: Double) -> Double? {
        guard raw > 0 else { return nil }
        let value = raw / 10 - 273.15
        return (-20...100).contains(value) ? value : nil
    }
    private static var cachedCondition: (value: String, readAt: Date)?
    private static let conditionLock = NSLock()

    /// CoreFoundation numbers and booleans both bridge in surprising ways: `NSNumber(value: 1)`
    /// casts to `true`, and `true` casts to `NSNumber`. IOKit uses real CFBoolean values for its
    /// boolean keys, so accepting numeric zero/one would turn wrong types into power-source facts.
    private static func booleanValue(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        let object = value as CFTypeRef
        guard CFGetTypeID(object) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue((object as! CFBoolean))
    }
    private static func numberValue(_ value: Any?) -> NSNumber? {
        guard let value else { return nil }
        let object = value as CFTypeRef
        guard CFGetTypeID(object) == CFNumberGetTypeID() else { return nil }
        return value as? NSNumber
    }
    private static func finiteNumber(_ value: Any?) -> Double? {
        guard let number = numberValue(value)?.doubleValue, number.isFinite else { return nil }
        return number
    }
    private static func number(_ value: Any?, in range: ClosedRange<Double>) -> Double? {
        guard let number = finiteNumber(value), range.contains(number) else { return nil }
        return number
    }
    private static func integer(_ value: Any?, in range: ClosedRange<Int>) -> Int? {
        guard let raw = finiteNumber(value),
              raw >= Double(range.lowerBound), raw <= Double(range.upperBound),
              let integer = Int(exactly: raw.rounded(.towardZero)) else { return nil }
        return integer
    }

    /// IOKit reports 65535 (and sometimes 0) for "unknown". Reject non-finite values before
    /// converting to `Int`, which would trap; only a positive, non-sentinel number is a real
    /// estimate the UI may show.
    static func validEstimateMinutes(_ raw: Double) -> Int? {
        guard raw.isFinite, raw > 0, raw < 65535 else { return nil }
        let minutes = Int(raw)
        return minutes > 0 ? minutes : nil
    }
    /// Match each OS estimate to the condition it describes. `AvgTimeToEmpty` is only meaningful
    /// when the Mac is actually on battery or is confirmed to be discharging; a plugged, paused
    /// reading must not borrow it. `AvgTimeToFull` is only meaningful while charging is explicitly
    /// reported and the source is not explicitly unplugged. A missing source or charging key is
    /// not evidence for either direction, except that a confirmed negative cell current is real
    /// signed-discharge evidence on its own.
    static func systemTimeEstimate(values: [String: Any], charging: Bool, chargingKnown: Bool,
                                   plugged: Bool, sourceKnown: Bool, watts: Double) -> BatterySystemTimeEstimate? {
        func n(_ key: String) -> Double { finiteNumber(values[key]) ?? 0 }
        let explicitlyCharging = chargingKnown && charging
        let explicitlyUnplugged = sourceKnown && !plugged
        if explicitlyCharging {
            guard !explicitlyUnplugged, let minutes = validEstimateMinutes(n("AvgTimeToFull")) else { return nil }
            return .init(direction: .toFull, minutes: minutes, basis: .charging)
        }
        guard let minutes = validEstimateMinutes(n("AvgTimeToEmpty")) else { return nil }
        if explicitlyUnplugged { return .init(direction: .toEmpty, minutes: minutes, basis: .unplugged) }
        if watts < -0.5 { return .init(direction: .toEmpty, minutes: minutes, basis: .signedDischarge) }
        return nil
    }
    static func read() -> Self {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return Self() }; defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let values = properties?.takeRetainedValue() as? [String: Any] else { return Self() }
        var snapshot = parse(values)
        snapshot.condition = conditionLock.withLock { batteryCondition(fallback: snapshot.condition) }
        return snapshot
    }

    private static func batteryCondition(fallback: String) -> String {
        let now = Date()
        if let cached = cachedCondition, now.timeIntervalSince(cached.readAt) < 300 {
            return cached.value
        }
        var condition = fallback
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                if let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] {
                    let reportedCondition = description["BatteryHealthCondition"] as? String ?? ""
                    let health = description["BatteryHealth"] as? String ?? ""
                    if !reportedCondition.isEmpty { condition = reportedCondition }
                    else if !health.isEmpty { condition = health }
                }
            }
            if condition != "Unknown" { cachedCondition = (condition, now) }
        }
        return condition
    }
    static func parse(_ values: [String: Any]) -> Self {
        func n(_ key: String) -> Double { finiteNumber(values[key]) ?? 0 }
        func i(_ key: String, in range: ClosedRange<Int>) -> Int { integer(values[key], in: range) ?? 0 }
        var s = Self(); s.available = true
        s.percent = i("CurrentCapacity", in: 0...100)
        if let chargingValue = booleanValue(values["IsCharging"]) {
            s.chargingKnown = true
            s.charging = chargingValue
        }
        if let sourceValue = booleanValue(values["ExternalConnected"]) {
            s.sourceKnown = true
            s.plugged = sourceValue
        }
        s.physicalAdapter = booleanValue(values["AppleRawExternalConnected"]) ?? s.plugged
        s.full = booleanValue(values["FullyCharged"]) ?? false
        // Mac notebook capacities are far below 30 Ah. The generous upper bound still rejects
        // the 65,535 sentinel and other impossible values instead of presenting them as measured.
        s.capacity = i("NominalChargeCapacity", in: 0...30_000)
        s.design = i("DesignCapacity", in: 0...30_000)
        if let cycles = integer(values["CycleCount"], in: 0...10_000) {
            s.cycles = cycles
            s.cycleCountAvailable = true
        }
        s.health = s.design > 0 ? Self.clampedPercent(Double(s.capacity) / Double(s.design) * 100) : 0
        s.rawMaximumCapacity = i("AppleRawMaxCapacity", in: 0...30_000)
        if s.rawMaximumCapacity > 0, let rawCurrent = number(values["AppleRawCurrentCapacity"], in: 0...30_000) {
            let percent = rawCurrent / Double(s.rawMaximumCapacity) * 100
            if percent.isFinite { s.hardwarePercent = min(100, max(0, percent)) }
        }
        s.condition = values["BatteryHealth"] as? String ?? "Unknown"
        s.temperature = temperatureCelsius(raw: n("Temperature"))
        // Battery terminal voltage is millivolts and current is signed milliamps: negative current
        // is a real discharge, but negative/implausible voltage cannot produce a meaningful wattage.
        let millivolts = number(values["Voltage"], in: 0...30_000)
        s.voltage = (millivolts ?? 0) / 1000
        if let millivolts, millivolts > 0, let milliamps = number(values["Amperage"], in: -30_000...30_000) {
            s.watts = milliamps * millivolts / 1_000_000
        }
        s.systemTimeEstimate = systemTimeEstimate(values: values, charging: s.charging, chargingKnown: s.chargingKnown,
                                                  plugged: s.plugged, sourceKnown: s.sourceKnown, watts: s.watts)
        if let telemetry = values["PowerTelemetryData"] as? [String: Any] {
            // Telemetry is milliwatts. Negative, non-finite and absurdly large values mean the
            // measurement is unavailable; they must not become a displayed zero.
            if let mw = number(telemetry["SystemPowerIn"], in: 0...1_000_000) { s.adapterWatts = mw / 1000 }
            if let mw = number(telemetry["SystemLoad"], in: 0...1_000_000) { s.systemWatts = mw / 1000 }
            if let mw = number(telemetry["AdapterEfficiencyLoss"], in: 0...1_000_000), s.adapterWatts ?? 0 > 0 { s.adapterLossWatts = mw / 1000 }
        }
        if let adapter = values["AdapterDetails"] as? [String: Any] {
            s.adapterFirmware = adapter["FwVersion"] as? String
            s.adapterName = adapter["Name"] as? String ?? "Power adapter"
            s.adapterManufacturer = adapter["Manufacturer"] as? String ?? "—"
            s.adapterVoltage = (number(adapter["AdapterVoltage"], in: 0...60_000) ?? 0) / 1000
            s.adapterCurrent = (number(adapter["Current"], in: 0...30_000) ?? 0) / 1000
            s.adapterMaxWatts = number(adapter["Watts"], in: 0...500) ?? 0
            s.physicalAdapter = s.physicalAdapter || s.adapterMaxWatts > 0
        }
        return s
    }
}
protocol ChargingBackend {
    func request(_ endpoint: String, payload: [String: Any]?) async throws -> Data
    func cli(_ arguments: [String]) async throws -> String
}
struct LiveBackend: ChargingBackend {
    static let installed = "/Library/Application Support/ChargeGarden/batt"
    var executable: String {
        if FileManager.default.isExecutableFile(atPath: Self.installed) { return Self.installed }
        // The bundled resource is missing only in a broken build. Returning the installed path
        // (whose launch then fails with a readable error) beats force-unwrapping into a crash.
        return Bundle.main.path(forResource: "batt", ofType: nil) ?? Self.installed
    }
    func request(_ endpoint: String, payload: [String: Any]? = nil) async throws -> Data {
        // In-process HTTP over the helper's Unix socket. This used to spawn /usr/bin/curl for every
        // request (5–8 processes per refresh), which was the app's largest battery cost.
        let body = try payload.map { try JSONSerialization.data(withJSONObject: $0) }
        let result = try await UnixSocketHTTP.send(socket: "/var/run/batt.sock", method: body == nil ? "GET" : "PUT", path: endpoint, body: body, timeout: 8)
        guard (200..<300).contains(result.status) else { throw AutomationError.command(String(String(decoding: result.body, as: UTF8.self).suffix(1400))) }
        return result.body
    }
    func cli(_ arguments: [String]) async throws -> String {
        let result = await execute(executable, arguments)
        guard result.code == 0 else { throw AutomationError.command(String(result.output.suffix(1400))) }
        return result.output
    }
}
/// Minimal HTTP/1.0 client for a local Unix-domain socket. HTTP/1.0 makes the helper close the
/// connection after one response and never use chunked encoding; chunked bodies are still decoded
/// defensively.
enum UnixSocketHTTP {
    struct Response { let status: Int; let body: Data }
    private static let queue = DispatchQueue(label: "local.chargegarden.helper-socket", qos: .utility, attributes: .concurrent)
    static func send(socket path: String, method: String, path endpoint: String, body: Data?, timeout: Double) async throws -> Response {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try perform(socket: path, method: method, endpoint: endpoint, body: body, timeout: timeout)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }
    private static func failure(_ what: String) -> AutomationError {
        AutomationError.command("Helper socket \(what): " + String(cString: strerror(errno)))
    }
    private static func perform(socket path: String, method: String, endpoint: String, body: Data?, timeout: Double) throws -> Response {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw failure("unavailable") }
        defer { close(fd) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - timeout.rounded(.down)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw AutomationError.command("Helper socket path is too long.") }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: pathBytes); raw[pathBytes.count] = 0 }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard connected == 0 else { throw failure("connection failed") }
        var request = Data("\(method) \(endpoint) HTTP/1.0\r\nHost: localhost\r\nConnection: close\r\nAccept: application/json\r\n".utf8)
        if let body { request += Data("Content-Type: application/json\r\nContent-Length: \(body.count)\r\n".utf8) }
        request += Data("\r\n".utf8)
        if let body { request += body }
        try request.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let sent = Darwin.send(fd, raw.baseAddress! + offset, raw.count - offset, 0)
                if sent < 0 { if errno == EINTR { continue }; throw failure("write failed") }
                offset += sent
            }
        }
        var response = Data()
        var scratch = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = recv(fd, &scratch, scratch.count, 0)
            if count == 0 { break }
            if count < 0 { if errno == EINTR { continue }; throw failure(errno == EAGAIN ? "timed out" : "read failed") }
            response.append(scratch, count: count)
            if response.count > 32 << 20 { throw AutomationError.command("Helper response is too large.") }
        }
        return try parse(response)
    }
    static func parse(_ response: Data) throws -> Response {
        guard let split = response.range(of: Data("\r\n\r\n".utf8)) else { throw AutomationError.command("Helper returned an incomplete response.") }
        let head = String(decoding: response[..<split.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let statusParts = lines.first?.split(separator: " ") ?? []
        guard statusParts.count >= 2, let status = Int(statusParts[1]) else { throw AutomationError.command("Helper returned an invalid status line.") }
        var body = Data(response[split.upperBound...])
        if lines.dropFirst().contains(where: { $0.lowercased().hasPrefix("transfer-encoding:") && $0.lowercased().contains("chunked") }) { body = try dechunk(body) }
        return Response(status: status, body: body)
    }
    private static func dechunk(_ data: Data) throws -> Data {
        var output = Data(), index = data.startIndex
        let crlf = Data("\r\n".utf8)
        while index < data.endIndex {
            guard let line = data.range(of: crlf, in: index..<data.endIndex) else { break }
            let sizeText = String(decoding: data[index..<line.lowerBound], as: UTF8.self).split(separator: ";").first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16) else { throw AutomationError.command("Helper returned an invalid chunked response.") }
            if size == 0 { break }
            let start = line.upperBound, end = start + size
            guard end <= data.endIndex else { throw AutomationError.command("Helper returned a truncated response.") }
            output.append(data[start..<end]); index = min(data.endIndex, end + 2)
        }
        return output
    }
}
@MainActor final class AwakeController {
    private var systemID: IOPMAssertionID = 0
    private var displayID: IOPMAssertionID = 0
    func update(system: Bool, display: Bool) {
        updateAssertion(&systemID, enabled: system, type: kIOPMAssertionTypePreventUserIdleSystemSleep)
        updateAssertion(&displayID, enabled: display, type: kIOPMAssertionTypePreventUserIdleDisplaySleep)
    }
    private func updateAssertion(_ id: inout IOPMAssertionID, enabled: Bool, type: String) {
        if enabled && id == 0 { IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "ChargeGarden Sleep Control" as CFString, &id) }
        if !enabled && id != 0 { IOPMAssertionRelease(id); id = 0 }
    }
}
/// Delivers IOKit power-source change notifications (percentage, plug, charging state) on the main
/// run loop, so the app does not need to poll for them.
final class PowerSourceMonitor {
    private var source: CFRunLoopSource?
    private let handler: () -> Void
    init(handler: @escaping () -> Void) {
        self.handler = handler
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let created = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<PowerSourceMonitor>.fromOpaque(context).takeUnretainedValue().handler()
        }, context)?.takeRetainedValue() else { return }
        source = created
        CFRunLoopAddSource(CFRunLoopGetMain(), created, .defaultMode)
    }
    deinit { if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) } }
}

/// Whether any process's executable path contains `fragment`, read from the kernel process table
/// without involving LaunchServices.
func processRunning(executableContaining fragment: String) -> Bool {
    let estimate = proc_listallpids(nil, 0)
    guard estimate > 0 else { return false }
    var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
    let filled = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
    guard filled > 0 else { return false }
    var buffer = [CChar](repeating: 0, count: 4096)
    // Match directly against the C path buffer to avoid ~500 Swift String heap allocations per scan.
    return fragment.withCString { needle in
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0, strstr(&buffer, needle) != nil {
                return true
            }
        }
        return false
    }
}
