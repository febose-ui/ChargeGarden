import Foundation

/// European Portuguese copy. Keys are exact English copy-table strings or `{name}` templates.
/// English remains the fallback for brand names, technical terms and allow-listed shared words.
enum PortugueseCopy {
    static let copySurfaces: [(name: String, table: [String: String])] = [
        ("popover", popoverTable),
        ("settings", settingsTable),
        ("insights", insightsTable),
        ("charts", chartsTable),
        ("guidance", guidanceTable),
        ("intents", intentsTable),
        ("errors", errorsTable),
        ("common", commonTable),
    ]

    static let table: [String: String] = {
        var merged: [String: String] = [:]
        for (_, surfaceTable) in copySurfaces {
            for (key, value) in surfaceTable {
                merged[key] = value
            }
        }
        return merged
    }()


    /// Strings whose correct Portuguese form is the English/product spelling or a language endonym.
    static let identicalAllowed: Set<String> = [
        "ChargeGarden",
        "ChargeGarden · ",
        "English",
        "{mAh} · {percent}",
        "Mac",
        "Normal",
        "Popover",
        "Português (Portugal)",
        "SoC",
        "SoC {watts}",
        "USB",
        "Widgets",
    ]
}