import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Timed telemetry export

/// The graph's own windows, reused so a CSV covers the interval the user was looking at.
enum TelemetryExportRange: Int, CaseIterable, Identifiable {
    case fifteenMinutes = 15
    case oneHour = 60
    case sixHours = 360
    case day = 1440

    var id: Int { rawValue }
    var minutes: Int { rawValue }
    var title: String {
        switch self {
        case .fifteenMinutes: return "15 minutes"
        case .oneHour: return "1 hour"
        case .sixHours: return "6 hours"
        case .day: return "24 hours"
        }
    }
    var shortTitle: String {
        switch self {
        case .fifteenMinutes: return "15m"
        case .oneHour: return "1h"
        case .sixHours: return "6h"
        case .day: return "24h"
        }
    }
    var fileToken: String { shortTitle }
}

struct TelemetryExportSelection {
    var range: TelemetryExportRange
    var start: Date
    var end: Date
    var points: [TelemetryPoint]
    var isEmpty: Bool { points.isEmpty }
}

enum TelemetryExportOutcome: Equatable {
    case cancelled
    case empty(TelemetryExportRange)
    case saved(String)
    case failed(String)
}

enum TelemetryExportCopy {
    static let pickerLabel = "Telemetry export range"
    static let pickerHint = "Chooses how far back the raw telemetry export goes."
    static let exportHint = "Exports every raw sample in the selected range as CSV. Opens a Save panel."
    static let dailyHint = "Exports one measured row per day as CSV. Opens a Save panel."

    static func preview(count: Int, range: TelemetryExportRange) -> String {
        "\(count) raw sample\(count == 1 ? "" : "s") in the last \(range.title) — no chart thinning."
    }
    static func empty(range: TelemetryExportRange) -> String {
        "No recorded samples in the last \(range.title). Nothing will be exported."
    }
    static func dailyCount(_ entries: [DailyStat]) -> String {
        entries.isEmpty ? "No daily rows recorded yet." : "\(entries.count) daily row\(entries.count == 1 ? "" : "s") recorded."
    }
}

extension InsightsMath {
    /// A cancelled Save panel clears any earlier success instead of leaving a file name that was
    /// never written on screen.
    static func telemetryExportMessage(_ outcome: TelemetryExportOutcome) -> String {
        switch outcome {
        case .cancelled: return ""
        case .empty(let range): return "No recorded samples in the last \(range.title). Nothing was exported."
        case .saved(let name): return "Saved " + name
        case .failed(let reason): return "Could not save: " + reason
        }
    }
}
