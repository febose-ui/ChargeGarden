import Foundation
import AppKit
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
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: CommandResult(code: process.terminationStatus, output: String(decoding: data, as: UTF8.self)))
            } catch { continuation.resume(returning: CommandResult(code: -1, output: error.localizedDescription)) }
        }
    }
}

struct BatterySnapshot: Equatable {
    var percent = 0
    var hardwarePercent: Double?
    var charging = false
    var plugged = false
    var physicalAdapter = false
    var full = false
    var cycles = 0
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
    var minutesRemaining: Int?
    var rawMaximumCapacity = 0
    /// The fields that drive the menu bar icon, title and charging logic.
    var menuFingerprint: [Int] { [percent, charging ? 1 : 0, plugged ? 1 : 0, physicalAdapter ? 1 : 0, full ? 1 : 0, available ? 1 : 0] }
    var maximumHealth: Int { design > 0 && rawMaximumCapacity > 0 ? min(100, Int((Double(rawMaximumCapacity) / Double(design) * 100).rounded())) : health }
    static func temperatureCelsius(raw: Double) -> Double? {
        guard raw > 0 else { return nil }
        let value = raw / 10 - 273.15
        return (-20...100).contains(value) ? value : nil
    }
    static func read() -> Self {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return Self() }; defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let values = properties?.takeRetainedValue() as? [String: Any] else { return Self() }
        var snapshot = parse(values)
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                if let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] {
                    let condition = description["BatteryHealthCondition"] as? String ?? ""
                    let health = description["BatteryHealth"] as? String ?? ""
                    if !condition.isEmpty { snapshot.condition = condition }
                    else if !health.isEmpty { snapshot.condition = health }
                }
            }
        }
        return snapshot
    }
    static func parse(_ values: [String: Any]) -> Self {
        func n(_ key: String) -> Double { (values[key] as? NSNumber)?.doubleValue ?? 0 }
        var s = Self(); s.available = true
        s.percent = min(100, max(0, Int(n("CurrentCapacity"))))
        s.charging = (values["IsCharging"] as? Bool) ?? false
        s.plugged = (values["ExternalConnected"] as? Bool) ?? false
        s.physicalAdapter = (values["AppleRawExternalConnected"] as? Bool) ?? s.plugged
        s.full = (values["FullyCharged"] as? Bool) ?? false
        s.cycles = Int(n("CycleCount")); s.capacity = Int(n("NominalChargeCapacity")); s.design = Int(n("DesignCapacity"))
        s.health = s.design > 0 ? min(100, Int((Double(s.capacity) / Double(s.design) * 100).rounded())) : 0
        let rawMax = n("AppleRawMaxCapacity")
        if rawMax > 0 { s.hardwarePercent = min(100, max(0, n("AppleRawCurrentCapacity") / rawMax * 100)) }
        s.rawMaximumCapacity = Int(rawMax)
        s.condition = values["BatteryHealth"] as? String ?? "Unknown"
        let minutes = Int(s.charging ? n("AvgTimeToFull") : n("AvgTimeToEmpty"))
        if minutes > 0 && minutes < 65535 { s.minutesRemaining = minutes }
        s.temperature = temperatureCelsius(raw: n("Temperature"))
        s.voltage = n("Voltage") / 1000
        let amps = (values["Amperage"] as? NSNumber)?.int64Value ?? 0
        s.watts = Double(amps) * n("Voltage") / 1_000_000
        if let telemetry = values["PowerTelemetryData"] as? [String: Any] {
            if let mw = telemetry["SystemPowerIn"] as? NSNumber { s.adapterWatts = max(0, mw.doubleValue / 1000) }
            if let mw = telemetry["SystemLoad"] as? NSNumber { s.systemWatts = max(0, mw.doubleValue / 1000) }
            if let mw = telemetry["AdapterEfficiencyLoss"] as? NSNumber, s.adapterWatts ?? 0 > 0 { s.adapterLossWatts = max(0, mw.doubleValue / 1000) }
        }
        if let adapter = values["AdapterDetails"] as? [String: Any] {
            s.adapterFirmware = adapter["FwVersion"] as? String
            s.adapterName = adapter["Name"] as? String ?? "Power adapter"
            s.adapterManufacturer = adapter["Manufacturer"] as? String ?? "—"
            s.adapterVoltage = (adapter["AdapterVoltage"] as? NSNumber)?.doubleValue ?? 0; s.adapterVoltage /= 1000
            s.adapterCurrent = (adapter["Current"] as? NSNumber)?.doubleValue ?? 0; s.adapterCurrent /= 1000
            s.adapterMaxWatts = (adapter["Watts"] as? NSNumber)?.doubleValue ?? 0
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
    var executable: String { FileManager.default.isExecutableFile(atPath: Self.installed) ? Self.installed : Bundle.main.path(forResource: "batt", ofType: nil)! }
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
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = recv(fd, &buffer, buffer.count, 0)
            if count == 0 { break }
            if count < 0 { if errno == EINTR { continue }; throw failure(errno == EAGAIN ? "timed out" : "read failed") }
            response.append(buffer, count: count)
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
struct ActiveProcess: Identifiable {
    var id: Int32
    var name: String
    var cpu: Double
    var canQuit: Bool
}
func activeProcesses(threshold: Double, includeBackground: Bool) async -> [ActiveProcess] {
    let result = await execute("/bin/ps", ["-A", "-o", "pid=,pcpu=,comm="])
    guard result.code == 0 else { return [] }
    return await MainActor.run {
        let apps = Dictionary(uniqueKeysWithValues: NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) })
        return result.output.split(separator: "\n").compactMap { line -> ActiveProcess? in
            let parts = line.split(maxSplits: 2, whereSeparator: { $0.isWhitespace })
            guard parts.count == 3, let pid = Int32(parts[0]), let cpu = Double(parts[1]), cpu >= threshold, pid != ProcessInfo.processInfo.processIdentifier else { return nil }
            let app = apps[pid]
            guard includeBackground || app?.activationPolicy == .regular else { return nil }
            return ActiveProcess(id: pid, name: app?.localizedName ?? URL(fileURLWithPath: String(parts[2])).lastPathComponent, cpu: cpu, canQuit: app?.activationPolicy == .regular)
        }.sorted { $0.cpu > $1.cpu }.prefix(8).map { $0 }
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
    for pid in pids.prefix(Int(filled)) where pid > 0 {
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0, String(cString: buffer).contains(fragment) { return true }
    }
    return false
}
