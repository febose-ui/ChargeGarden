import Foundation

func copyInventoryPlaceholders(_ text: String) -> [String] {
    guard let regex = try? NSRegularExpression(pattern: "\\{([^{}]+)\\}") else { return [] }
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
        guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

func writeCopyInventoryReport(to path: String) throws {
    func encoded(_ text: String) -> String { Data(text.utf8).base64EncodedString() }
    var lines = ["copy-inventory-v1\tentries=\(PortugueseCopy.table.count)"]
    for key in PortugueseCopy.table.keys.sorted() {
        let values = Dictionary(uniqueKeysWithValues: copyInventoryPlaceholders(key).sorted().map { ($0, "<\($0)>") })
        CopyText.setPreference("english")
        let englishTemplate = CopyText.tr(key)
        let englishRendered = CopyText.format(key, values: values)
        CopyText.setPreference("portuguese")
        let portugueseTemplate = CopyText.tr(key)
        let portugueseRendered = CopyText.format(key, values: values)
        lines.append([key, englishTemplate, portugueseTemplate, englishRendered, portugueseRendered].map(encoded).joined(separator: "\t"))
    }
    CopyText.setPreference("system")
    try (lines.joined(separator: "\n") + "\n").write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
}
