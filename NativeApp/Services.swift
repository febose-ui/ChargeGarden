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

enum DaemonHTTPMethod {
    static let get = "GET"
    static let put = "PUT"
    static let post = "POST"
}

protocol ChargingBackend {
    func request(_ endpoint: String, payload: [String: Any]?) async throws -> Data
    func rawRequest(_ endpoint: String, method: String, body: Data?) async throws -> Data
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
        let body = try payload.map { try JSONSerialization.data(withJSONObject: $0) }
        return try await rawRequest(endpoint, method: body == nil ? DaemonHTTPMethod.get : DaemonHTTPMethod.put, body: body)
    }
    func rawRequest(_ endpoint: String, method: String, body: Data?) async throws -> Data {
        // In-process HTTP over the helper's Unix socket. This used to spawn /usr/bin/curl for every
        // request (5–8 processes per refresh), which was the app's largest battery cost.
        let result = try await UnixSocketHTTP.send(socket: "/var/run/batt.sock", method: method, path: endpoint, body: body, timeout: 8)
        guard (200..<300).contains(result.status) else {
            if let code = DaemonErrorWire.decodeCode(from: result.body) { throw AutomationError.daemon(code) }
            throw AutomationError.daemon(.unexpectedResponse)
        }
        return result.body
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
        AutomationError.command(AppText.ActionCopy.helperSocket(operation: what, error: String(cString: strerror(errno))))
    }
    private static func perform(socket path: String, method: String, endpoint: String, body: Data?, timeout: Double) throws -> Response {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw failure(AppText.ActionCopy.helperSocketUnavailable) }
        defer { close(fd) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - timeout.rounded(.down)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw AutomationError.command(AppText.ActionCopy.helperSocketPathTooLong) }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: pathBytes); raw[pathBytes.count] = 0 }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard connected == 0 else { throw failure(AppText.ActionCopy.helperSocketConnectionFailed) }
        var request = Data("\(method) \(endpoint) HTTP/1.0\r\nHost: localhost\r\nConnection: close\r\nAccept: application/json\r\n".utf8)
        if let body { request += Data("Content-Type: application/json\r\nContent-Length: \(body.count)\r\n".utf8) }
        request += Data("\r\n".utf8)
        if let body { request += body }
        try request.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let sent = Darwin.send(fd, raw.baseAddress! + offset, raw.count - offset, 0)
                if sent < 0 { if errno == EINTR { continue }; throw failure(AppText.ActionCopy.helperSocketWriteFailed) }
                offset += sent
            }
        }
        var response = Data()
        var scratch = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = recv(fd, &scratch, scratch.count, 0)
            if count == 0 { break }
            if count < 0 { if errno == EINTR { continue }; throw failure(errno == EAGAIN ? AppText.ActionCopy.helperSocketTimedOut : AppText.ActionCopy.helperSocketReadFailed) }
            response.append(scratch, count: count)
            if response.count > 32 << 20 { throw AutomationError.command(AppText.ActionCopy.helperResponseTooLarge) }
        }
        return try parse(response)
    }
    static func parse(_ response: Data) throws -> Response {
        guard let split = response.range(of: Data("\r\n\r\n".utf8)) else { throw AutomationError.command(AppText.ActionCopy.helperIncompleteResponse) }
        let head = String(decoding: response[..<split.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let statusParts = lines.first?.split(separator: " ") ?? []
        guard statusParts.count >= 2, let status = Int(statusParts[1]) else { throw AutomationError.command(AppText.ActionCopy.helperInvalidStatusLine) }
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
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16) else { throw AutomationError.command(AppText.ActionCopy.helperInvalidChunkedResponse) }
            if size == 0 { break }
            let start = line.upperBound, end = start + size
            guard end <= data.endIndex else { throw AutomationError.command(AppText.ActionCopy.helperTruncatedResponse) }
            output.append(data[start..<end]); index = min(data.endIndex, end + 2)
        }
        return output
    }
}
