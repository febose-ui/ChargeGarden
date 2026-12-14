import Foundation

/// Dead-preference audit: every key declared in Preferences must be read by behaviour or display
/// somewhere in the app sources. Writes (settings bindings, persistence, migration, longevity
/// profiles) do not count — a key only written is a zombie toggle like the removed Compact
/// Spacing, which users could flip without anything ever changing.
@MainActor func deadPreferenceKeyAudit() {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: #file).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let native = root.appendingPathComponent("NativeApp")
    guard let core = try? String(contentsOf: native.appendingPathComponent("StateStore.swift"), encoding: .utf8) else { expect(false, "dead settings audit: StateStore.swift readable"); return }
    guard let prefsRange = core.range(of: "struct Preferences: Codable") else { expect(false, "dead settings audit: Preferences struct found"); return }
    let tail = core[prefsRange.upperBound...]
    guard let close = tail.range(of: "\n}") else { expect(false, "dead settings audit: Preferences struct end found"); return }
    let body = String(tail[..<close.lowerBound])
    var keys: [String] = []
    for line in body.split(separator: "\n") {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("var "), let name = trimmed.dropFirst(4).split(whereSeparator: { $0 == " " || $0 == "=" || $0 == ":" }).first {
            keys.append(String(name))
        }
    }
    expect(keys.count >= 35, "dead settings audit: Preferences still declares a full settings surface (\(keys.count) keys)")
    var sources: [(String, String)] = []
    if let files = try? fm.contentsOfDirectory(atPath: native.path) {
        for file in files where file.hasSuffix(".swift") && !file.hasPrefix("Checks") && !file.hasPrefix("ParityChecks") {
            if let text = try? String(contentsOf: native.appendingPathComponent(file), encoding: .utf8) { sources.append((file, text)) }
        }
    }
    expect(!sources.isEmpty, "dead settings audit: app sources scanned")
    var dead: [String] = []
    for key in keys {
        var reads = 0
        for (file, text) in sources {
            if file == "StateStore.swift" { continue } // declaration site, persistence plumbing and migration
            for line in text.split(separator: "\n") {
                let s = String(line)
                // Any member access spelled .key counts — reads commonly go through a local
                // alias (`let p = state.preferences`). Exclusions keep this honest:
                var scan = s
                while let range = scan.range(of: "." + key) {
                    let after = scan[range.upperBound...]
                    // Word boundary: .keys must not match .keysuffix.
                    if let first = after.first, first.isLetter || first.isNumber || first == "_" {
                        scan = String(after); continue
                    }
                    let trimmed = after.drop(while: { $0 == " " })
                    // Assignment writes (".key =" but not "==") are not reads.
                    if trimmed.first == "=", !trimmed.dropFirst().hasPrefix("=") {
                        scan = String(after); continue
                    }
                    // KeyPath writes/bindings — preference(\.key), customize { $0.key … } plumbing —
                    // echo the value back into the control that set it; they are not behavioural reads.
                    let before = scan[..<range.lowerBound]
                    if before.hasSuffix("preference(\\") || before.hasSuffix("$0") {
                        scan = String(after); continue
                    }
                    reads += 1
                    scan = String(after)
                }
            }
        }
        if reads == 0 { dead.append(key) }
    }
    expect(dead.isEmpty, "dead settings audit: every Preferences key is read by behaviour or display (dead: \(dead.joined(separator: ", ")))")
}
