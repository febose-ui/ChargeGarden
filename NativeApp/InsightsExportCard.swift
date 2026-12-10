import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

struct TelemetryExportCard: View {
    var points: [TelemetryPoint]
    var dailyEntries: [DailyStat]
    @Binding var range: TelemetryExportRange
    /// Captured once per render for the preview only; the export itself captures its own clock
    /// when the button is pressed.
    var previewNow: Date = Date()
    var message: String = ""
    var onExportTelemetry: (TelemetryExportRange) -> Void = { _ in }
    var onExportDaily: () -> Void = {}

    private var preview: TelemetryExportSelection {
        InsightsMath.telemetryExportSelection(points, range: range, now: previewNow)
    }

    var body: some View {
        CareCard(title: AppText.Insights.export, symbol: "square.and.arrow.up") {
            Text(AppText.Insights.yourRecordedDataAsPlainCsv).dsFont(style: .caption).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text(AppText.Insights.telemetry).dsFont(style: .subheadline, weight: .semibold)
                HStack(spacing: DS.Space.xs) {
                    ForEach(TelemetryExportRange.allCases) { option in
                        Button(option.shortTitle) { range = option }
                            .buttonStyle(PillButtonStyle(prominent: range == option))
                            .controlSize(.small)
                            .accessibilityLabel(option.title)
                            .accessibilityAddTraits(range == option ? .isSelected : [])
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(TelemetryExportCopy.pickerLabel)
                .accessibilityHint(TelemetryExportCopy.pickerHint)
                let preview = preview
                if preview.isEmpty {
                    Text(TelemetryExportCopy.empty(range: range)).dsFont(style: .caption).foregroundStyle(.secondary)
                } else {
                    Text(TelemetryExportCopy.preview(count: preview.points.count, range: range)).dsFont(style: .caption).foregroundStyle(.secondary)
                }
                Button(AppText.Insights.exportTelemetry) { onExportTelemetry(range) }
                    .accessibilityHint(TelemetryExportCopy.exportHint)
            }
            if !message.isEmpty { Text(message).dsFont(style: .caption).foregroundStyle(.secondary) }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text(AppText.Insights.dailyHistory).dsFont(style: .subheadline, weight: .semibold)
                Text(AppText.Insights.oneRowPerDayIndependentOfThe).dsFont(style: .caption).foregroundStyle(.secondary)
                Text(TelemetryExportCopy.dailyCount(dailyEntries)).dsFont(style: .caption).foregroundStyle(.secondary)
                Button(AppText.Insights.exportDailyHistory) { onExportDaily() }
                    .accessibilityHint(TelemetryExportCopy.dailyHint)
            }
        }
    }
}

// MARK: - Insights page

