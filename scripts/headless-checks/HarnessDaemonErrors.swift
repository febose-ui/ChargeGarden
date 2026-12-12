import Foundation

/// Typed daemon-error contract (relay8b R8-1). These checks prove that the Go helper and the
/// Swift app expose the same machine codes, that response/state decoding never uses diagnostic
/// daemon prose as UI copy, and that the old raw-body/raw-CLI transport cannot creep back.
@MainActor func daemonTypedErrorChecks() {
    // Wire decoding: typed object envelope, legacy string envelope and legacy bare string all
    // collapse to codes. Diagnostic detail is deliberately unavailable to the UI layer.
    let typed = Data(#"{"error":{"code":"invalid_charge_target","detail":"raw English daemon detail"}}"#.utf8)
    expect(DaemonErrorWire.decodeCode(from: typed) == .invalidChargeTarget, "daemon errors: typed envelope decodes its code")
    let legacyObject = Data(#"{"error":"raw English daemon detail"}"#.utf8)
    expect(DaemonErrorWire.decodeCode(from: legacyObject) == .legacyDaemonError, "daemon errors: legacy object detail becomes the legacy code")
    let legacyBare = Data(#""raw English daemon detail""#.utf8)
    expect(DaemonErrorWire.decodeCode(from: legacyBare) == .legacyDaemonError, "daemon errors: legacy bare detail becomes the legacy code")
    let future = Data(#"{"error":{"code":"future_code","detail":"not UI copy"}}"#.utf8)
    expect(DaemonErrorWire.decodeCode(from: future) == .unexpectedResponse, "daemon errors: an unknown typed code is an unexpected response")
    expect(DaemonErrorWire.decodeCode(from: Data("not json".utf8)) == nil, "daemon errors: malformed bodies have no code")

    // Persisted care state: exact codes survive, older prose is quarantined as legacy, empty is absent.
    func garden(lastError: String) throws -> GardenStatus {
        try JSONDecoder().decode(GardenStatus.self, from: Data(#"{"version":4,"lastError":"\#(lastError)"}"#.utf8))
    }
    do {
        expect(try garden(lastError: "temperature_read_failed").lastError == .temperatureReadFailed,
               "daemon errors: typed care state decodes exactly")
        expect(try garden(lastError: "sensor unavailable").lastError == .legacyDaemonError,
               "daemon errors: old prose care state becomes the legacy code")
        expect(try garden(lastError: "").lastError == nil,
               "daemon errors: empty care error state is absent")
    } catch { expect(false, "daemon errors: GardenStatus fixture decodes — \(error)") }

    // Every code has non-empty localised copy in both languages. Reused action copy is already
    // translated; new daemon-specific strings are covered by the Portuguese contract below too.
    for code in DaemonErrorCode.allCases {
        CopyText.setPreference("english")
        let english = DaemonErrorCopy.text(code)
        CopyText.setPreference("portuguese")
        let portuguese = DaemonErrorCopy.text(code)
        expect(!english.isEmpty && !portuguese.isEmpty, "daemon errors: copy exists for \(code.rawValue)")
        expect(portuguese != english, "daemon errors: Portuguese copy is not English for \(code.rawValue)")
    }
    CopyText.setPreference("english")
    expect(DaemonErrorCopy.text(.invalidChargeTarget) == "Choose a target between 20% and 100%.",
           "daemon errors: English validation copy is exact")
    CopyText.setPreference("portuguese")
    expect(DaemonErrorCopy.text(.invalidChargeTarget) == "Escolha um objetivo entre 20% e 100%.",
           "daemon errors: Portuguese validation copy is exact")
    expect(DaemonErrorCopy.text(.temperatureReadFailed) == "O auxiliar de carregamento não conseguiu ler a temperatura da bateria. Tentará novamente automaticamente; não é necessária qualquer ação.",
           "daemon errors: Portuguese helper-state copy is exact")
    CopyText.setPreference("system")

    // Go/Swift wire parity. Parse only the constant block in pkg/apierror; IsCode repeats the
    // constant identifiers but not their wire strings, so string values here are the contract.
    let root = URL(fileURLWithPath: #file).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let goURL = root.appendingPathComponent("NativeApp/Backend/pkg/apierror/apierror.go")
    let swiftURL = root.appendingPathComponent("NativeApp/DaemonErrors.swift")
    guard let go = try? String(contentsOf: goURL, encoding: .utf8), let swift = try? String(contentsOf: swiftURL, encoding: .utf8) else {
        expect(false, "daemon errors: Go and Swift contract files are readable")
        return
    }
    let goBlock = go.components(separatedBy: "// IsCode")[0]
    let goValues = Set((try? NSRegularExpression(pattern: #"Code\s*=\s*"([a-z0-9_]+)""#)).map { regex in
        regex.matches(in: goBlock, range: NSRange(goBlock.startIndex..., in: goBlock)).compactMap { match in
            Range(match.range(at: 1), in: goBlock).map { String(goBlock[$0]) }
        }
    } ?? [])
    let swiftValues = Set((try? NSRegularExpression(pattern: #"case\s+[A-Za-z0-9]+\s*=\s*"([a-z0-9_]+)""#)).map { regex in
        regex.matches(in: swift, range: NSRange(swift.startIndex..., in: swift)).compactMap { match in
            Range(match.range(at: 1), in: swift).map { String(swift[$0]) }
        }
    } ?? [])
    expect(goValues.count == DaemonErrorCode.allCases.count, "daemon errors: Go publishes \(goValues.count) codes and Swift handles \(DaemonErrorCode.allCases.count)")
    expect(goValues == swiftValues, "daemon errors: Go and Swift wire codes match exactly (Go-only \(goValues.subtracting(swiftValues).sorted()), Swift-only \(swiftValues.subtracting(goValues).sorted()))")

    // Regression scanner: daemon response bodies and process output must never be wrapped as
    // raw AutomationError.command copy again, and production model/view code must not use a CLI
    // escape hatch around the typed socket transport.
    let native = root.appendingPathComponent("NativeApp")
    let files = ((try? FileManager.default.contentsOfDirectory(atPath: native.path)) ?? []).filter { $0.hasSuffix(".swift") && !$0.hasPrefix("Checks") && !$0.hasPrefix("ParityChecks") }
    var offenders: [String] = []
    for file in files {
        guard let text = try? String(contentsOf: native.appendingPathComponent(file), encoding: .utf8) else { continue }
        if text.contains("AutomationError.command(String(String(decoding: result.body") { offenders.append(file + ": raw response body throw") }
        if text.contains("AutomationError.command(String(result.output") { offenders.append(file + ": raw process output throw") }
        if file != "Services.swift", text.contains("backend.cli(") { offenders.append(file + ": helper CLI escape hatch") }
    }
    expect(offenders.isEmpty, "daemon errors: no raw daemon string transport remains — \(offenders.joined(separator: " | "))")

    // Scanner self-tests: the exact pre-relay8 shapes are caught.
    expect("throw AutomationError.command(String(String(decoding: result.body, as: UTF8.self).suffix(1400)))".contains("AutomationError.command(String(String(decoding: result.body"),
           "daemon errors: scanner self-test catches raw response-body throw")
    expect("throw AutomationError.command(String(result.output.suffix(1400)))".contains("AutomationError.command(String(result.output"),
           "daemon errors: scanner self-test catches raw process-output throw")
}
