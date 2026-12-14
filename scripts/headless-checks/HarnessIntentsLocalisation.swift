import Foundation

/// App Intents metadata is extracted by the platform at build time, so CopyText cannot translate
/// it. These checks keep the bundle string tables exactly aligned with the literal keys that
/// appintentsmetadataprocessor will extract from Intents.swift.
@MainActor func appIntentsLocalisationChecks() {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    guard let source = try? String(contentsOf: root.appendingPathComponent("NativeApp/Intents.swift"), encoding: .utf8) else {
        expect(false, "app intents localisation: Intents.swift is readable")
        return
    }
    func literals(_ pattern: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return Set(regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap {
            Range($0.range(at: 1), in: source).map { String(source[$0]) }
        })
    }
    var metadataKeys = literals(#"static var title: LocalizedStringResource = "([^"]+)""#)
    metadataKeys.formUnion(literals(#"IntentDescription\("([^"]+)"\)"#))
    metadataKeys.formUnion(literals(#"@Parameter\(title: "([^"]+)""#))
    metadataKeys.formUnion(literals(#"TypeDisplayRepresentation\(name: "([^"]+)"\)"#))
    for line in source.split(separator: "\n") where line.contains("caseDisplayRepresentations") || (line.trimmingCharacters(in: .whitespaces).hasPrefix(".") && line.contains(": \"")) {
        let text = String(line)
        if let regex = try? NSRegularExpression(pattern: #"\.[A-Za-z]+:\s*"([^"]+)""#) {
            metadataKeys.formUnion(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
                Range($0.range(at: 1), in: text).map { String(text[$0]) }
            })
        }
    }
    metadataKeys.formUnion(literals(#"shortTitle: "([^"]+)""#))
    expect(metadataKeys.count == 43, "app intents localisation: source scan finds 43 metadata keys, got \(metadataKeys.count)")

    let shortcutKeys = Set(literals(#"phrases: \["([^"]+)""#).map {
        $0.replacingOccurrences(of: "\\(.applicationName)", with: "${applicationName}")
    })
    expect(shortcutKeys.count == 2, "app intents localisation: source scan finds two shortcut phrases, got \(shortcutKeys.count)")

    func table(_ locale: String, _ name: String) -> [String: String] {
        guard let text = try? String(contentsOf: root.appendingPathComponent("NativeApp/Resources/\(locale).lproj/\(name).strings"), encoding: .utf8),
              let regex = try? NSRegularExpression(pattern: #"(?m)^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$"#) else { return [:] }
        var result: [String: String] = [:]
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let keyRange = Range(match.range(at: 1), in: text), let valueRange = Range(match.range(at: 2), in: text) else { continue }
            result[String(text[keyRange])] = String(text[valueRange])
        }
        return result
    }
    for locale in ["en", "pt"] {
        let local = table(locale, "Localizable")
        let shortcuts = table(locale, "AppShortcuts")
        expect(Set(local.keys) == metadataKeys, "app intents localisation: \(locale) Localizable keys exactly match metadata (missing \(metadataKeys.subtracting(local.keys).sorted()), extra \(Set(local.keys).subtracting(metadataKeys).sorted()))")
        expect(Set(shortcuts.keys) == shortcutKeys, "app intents localisation: \(locale) AppShortcuts keys exactly match shortcut phrases")
        for key in shortcutKeys where key.contains("${applicationName}") {
            expect(shortcuts[key]?.contains("${applicationName}") == true, "app intents localisation: \(locale) preserves ${applicationName} in \(key)")
        }
    }
    let pt = table("pt", "Localizable")
    let ptShortcuts = table("pt", "AppShortcuts")
    for key in metadataKeys { expect(pt[key] != nil && pt[key] != key, "app intents localisation: Portuguese metadata is translated for \(key)") }
    for key in shortcutKeys { expect(ptShortcuts[key] != nil && ptShortcuts[key] != key, "app intents localisation: Portuguese shortcut text is translated for \(key)") }
    expect(pt["Control Battery"] == "Controlar bateria", "app intents localisation: exact Portuguese intent title")
    expect(pt["Automatic (follow ChargeGarden)"] == "Automático (seguir o ChargeGarden)", "app intents localisation: exact Portuguese enum case")
    expect(ptShortcuts["Top up my battery with ${applicationName}"] == "Carrega a minha bateria com o ${applicationName}", "app intents localisation: exact Portuguese trigger phrase")
}
