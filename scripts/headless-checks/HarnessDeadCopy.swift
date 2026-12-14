import Foundation

/// Dead-copy audit: every static string declared in the AppText copy tables must be referenced
/// somewhere — either as a member access (`.key`) anywhere in the app, harness or renderer
/// sources, or unqualified inside its own copy file, where sibling copy composes it. A key
/// nothing references is dead weight: it dilutes wording review and future translation, and it
/// usually means a view hard-codes the same sentence instead. The `idle` calibration key was the
/// first of these; this audit keeps the class dead.
@MainActor func deadCopyKeyAudit() {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: #file).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let native = root.appendingPathComponent("NativeApp")
    let copyFiles = ((try? fm.contentsOfDirectory(atPath: native.path)) ?? []).filter { $0.hasPrefix("AppTextCopy") && $0.hasSuffix(".swift") }.sorted() + ["AppTextDynamic.swift"]
    var declarations: [(key: String, file: String, line: Int)] = []
    for file in copyFiles {
        guard let text = try? String(contentsOf: native.appendingPathComponent(file), encoding: .utf8) else {
            expect(false, "dead copy audit: \(file) readable")
            continue
        }
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("static let ") || trimmed.hasPrefix("static var ") || trimmed.hasPrefix("static func ") else { continue }
            let rest = trimmed.dropFirst(trimmed.hasPrefix("static func ") ? 12 : 11)
            guard let name = rest.split(whereSeparator: { $0 == " " || $0 == "=" || $0 == ":" || $0 == "(" }).first else { continue }
            declarations.append((String(name), file, index + 1))
        }
    }
    expect(declarations.count >= 200, "dead copy audit: copy tables still declare a full surface (\(declarations.count) keys)")

    var corpus: [String] = []
    var sameFileText: [String: String] = [:]
    if let files = try? fm.contentsOfDirectory(atPath: native.path) {
        for file in files where file.hasSuffix(".swift") && !file.hasPrefix("Checks") && !file.hasPrefix("ParityChecks") {
            if let text = try? String(contentsOf: native.appendingPathComponent(file), encoding: .utf8) {
                corpus.append(text)
                if copyFiles.contains(file) { sameFileText[file] = text }
            }
        }
    }
    for extraRoot in ["scripts/headless-checks", "scripts/offscreen-render"] {
        let directory = root.appendingPathComponent(extraRoot)
        if let files = try? fm.contentsOfDirectory(atPath: directory.path) {
            for file in files where file.hasSuffix(".swift") {
                if let text = try? String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8) { corpus.append(text) }
            }
        }
    }
    expect(!corpus.isEmpty, "dead copy audit: sources scanned")

    /// True when `needle` occurs with a non-identifier character (or nothing) on each side.
    /// A dotted needle only needs its trailing boundary checked: whatever precedes the dot is
    /// the receiver, letters included.
    func wordBounded(_ needle: String, in text: String, dotted: Bool) -> Bool {
        var scan = Substring(text)
        while let range = scan.range(of: needle) {
            let after = scan[range.upperBound...].first ?? " "
            let trailingClear = !(after.isLetter || after.isNumber || after == "_")
            var leadingClear = true
            if !dotted, range.lowerBound > scan.startIndex {
                let before = scan[scan.index(before: range.lowerBound)]
                leadingClear = !(before.isLetter || before.isNumber || before == "_" || before == ".")
            }
            if trailingClear && leadingClear { return true }
            scan = scan[range.upperBound...]
        }
        return false
    }

    /// Replaces simple string literals with spaces so words inside copy text cannot pose as
    /// code references. Literals containing interpolation are kept: their \\(…) segments are code.
    func blankingPlainStringLiterals(_ line: String) -> String {
        var result = ""
        var rest = Substring(line)
        while let start = rest.firstIndex(of: "\"") {
            result += rest[..<start]
            let tail = rest[start...].dropFirst()
            var endIndex: String.Index?
            var index = tail.startIndex
            while index < tail.endIndex {
                if tail[index] == "\\" { index = tail.index(index, offsetBy: 2, limitedBy: tail.endIndex) ?? tail.endIndex; continue }
                if tail[index] == "\"" { endIndex = index; break }
                index = tail.index(after: index)
            }
            guard let close = endIndex else { result += " "; rest = ""; break }
            let literal = tail[..<close]
            if literal.contains("\\(") {
                result += "\"" + literal + "\""
            } else {
                result += String(repeating: " ", count: literal.count + 2)
            }
            rest = tail[close...].dropFirst()
        }
        result += rest
        return result
    }

    var dead: [String] = []
    for declaration in declarations {
        let key = declaration.key
        if key.count < 3 { continue }
        // Member access anywhere, including inside the copy files themselves.
        if corpus.contains(where: { wordBounded("." + key, in: $0, dotted: true) }) { continue }
        // Unqualified sibling references inside the declaring copy file, beyond the declaration
        // line itself (dynamic copy composes neighbouring keys without a type prefix).
        if let text = sameFileText[declaration.file] {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            let referenced = lines.contains { lineNumber, line in
                // Sibling references are code (`?? capacityUnavailable`); a coincidental word
                // inside a string literal is not a reference. Literals are blanked before the
                // scan, except interpolated ones whose code segments can carry a reference.
                lineNumber + 1 != declaration.line && wordBounded(key, in: blankingPlainStringLiterals(String(line)), dotted: false)
            }
            if referenced { continue }
        }
        dead.append("\(declaration.file):\(declaration.line) \(key)")
    }
    expect(dead.isEmpty, "dead copy audit: every copy key is referenced (dead: \(dead.prefix(10).joined(separator: ", ")))")
}
