import SwiftUI
import Charts
import AppKit

struct ChartInspectionBar: View {
    /// What the bar describes. Each state has its own glyph and weight, matching the chart mark:
    /// a filled point for a measured value (including a real zero), a dashed circle for a sample
    /// that did not report the metric, and a slashed circle where no sample was recorded.
    enum State: Equatable { case measured, notReported, noSample }
    var valueText: String
    var detailText: String
    var accessibilityText: String
    var canPrevious: Bool
    var canNext: Bool
    var onPrevious: () -> Void
    var onNext: () -> Void
    var onEnd: () -> Void
    var state: State = .measured
    var accent: Color = .accentColor
    var glyph: String {
        switch state {
        case .measured: return "circle.fill"
        case .notReported: return "circle.dashed"
        case .noSample: return "circle.slash"
        }
    }
    var body: some View {
        // Arrow keys and Escape are handled by the focused chart (TelemetryGraph), not by
        // window-wide shortcuts here, so they only ever act on the chart the user is focused on.
        HStack(spacing: 6) {
            Button(action: onPrevious) { Image(systemName: "chevron.left").frame(width: 14, height: 14) }
                .buttonStyle(.borderless)
                .disabled(!canPrevious)
                .help(AppText.WidgetsChartsInspection.previousSampleLeftArrowWhileTheChart)
                .accessibilityLabel(AppText.WidgetsChartsInspection.previousSample)
            Button(action: onNext) { Image(systemName: "chevron.right").frame(width: 14, height: 14) }
                .buttonStyle(.borderless)
                .disabled(!canNext)
                .help(AppText.WidgetsChartsInspection.nextSampleRightArrowWhileTheChart)
                .accessibilityLabel(AppText.WidgetsChartsInspection.nextSample)
            Image(systemName: glyph)
                .dsFont(style: .caption)
                .foregroundStyle(state == .measured ? AnyShapeStyle(accent) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(valueText).dsFont(style: .caption, weight: state == .measured ? .semibold : nil).italic(state != .measured)
                    .foregroundStyle(state == .measured ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .lineLimit(2)
                Text(detailText).dsFont(style: .caption2).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppText.WidgetsChartsInspection.sampleInspection)
            .accessibilityValue(accessibilityText)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: onNext()
                case .decrement: onPrevious()
                @unknown default: break
                }
            }
            Spacer(minLength: 4)
            Button(action: onEnd) { Image(systemName: "xmark.circle.fill").frame(width: 14, height: 14) }
                .buttonStyle(.borderless)
                .help(AppText.WidgetsChartsInspection.stopInspectingEscapeWhileTheChartIs)
                .accessibilityLabel(AppText.WidgetsChartsInspection.stopInspectingSamples)
        }
    }
}
/// Exact wording for the power graph's battery-only estimate. An unavailable result names the
/// missing input instead of presenting a blank or a guessed rate. Averaging is labelled as a
/// historical average, and a retained current value carries its exact accepted sample time, so
/// neither can be read as fresh telemetry. Every result keeps the battery-only label.
