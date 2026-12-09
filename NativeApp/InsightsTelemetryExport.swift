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
        case .fifteenMinutes: return CopyText.tr("15 minutes")
        case .oneHour: return CopyText.tr("1 hour")
        case .sixHours: return CopyText.tr("6 hours")
        case .day: return CopyText.tr("24 hours")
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
    static var pickerLabel: String { CopyText.tr("Telemetry export range") }
    static var pickerHint: String { CopyText.tr("Chooses how far back the raw telemetry export goes.") }
    static var exportHint: String { CopyText.tr("Exports every raw sample in the selected range as CSV. Opens a Save panel.") }
    static var dailyHint: String { CopyText.tr("Exports one measured row per day as CSV. Opens a Save panel.") }

    static func preview(count: Int, range: TelemetryExportRange) -> String {
        let template = count == 1
            ? "{count} raw sample in the last {range} — no chart thinning."
            : "{count} raw samples in the last {range} — no chart thinning."
        return CopyText.format(template, values: [
            "count": DisplayFormat.decimal(Double(count), digits: 0, grouped: true),
            "range": range.title
        ])
    }
    static func empty(range: TelemetryExportRange) -> String {
        CopyText.format("No recorded samples in the last {range}. Nothing will be exported.", values: ["range": range.title])
    }
    static func dailyCount(_ entries: [DailyStat]) -> String {
        if entries.isEmpty { return CopyText.tr("No daily rows recorded yet.") }
        let template = entries.count == 1 ? "{count} daily row recorded." : "{count} daily rows recorded."
        return CopyText.format(template, values: ["count": DisplayFormat.decimal(Double(entries.count), digits: 0, grouped: true)])
    }
}

extension InsightsMath {
    /// A cancelled Save panel clears any earlier success instead of leaving a file name that was
    /// never written on screen.
    static func telemetryExportMessage(_ outcome: TelemetryExportOutcome) -> String {
        switch outcome {
        case .cancelled: return ""
        case .empty(let range):
            return CopyText.format("No recorded samples in the last {range}. Nothing was exported.", values: ["range": range.title])
        case .saved(let name):
            return CopyText.format("Saved {name}", values: ["name": name])
        case .failed(let reason):
            return CopyText.format("Could not save: {error}", values: ["error": reason])
        }
    }
}
