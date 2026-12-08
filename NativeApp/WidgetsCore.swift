import SwiftUI
import Charts
import AppKit

struct WidgetDefinition: Identifiable {
    let id: String
    let title: String
    let symbol: String
    static let all: [Self] = [
        .init(id: "charge", title: "Charge control", symbol: "battery.75percent"),
        .init(id: "status", title: "Status", symbol: "leaf"),
        .init(id: "specs", title: "Specifications", symbol: "bolt"),
        .init(id: "health", title: "Battery Health", symbol: "heart"),
        .init(id: "healthGauge", title: "Health Gauge", symbol: "heart.circle"),
        .init(id: "adapter", title: "Power Adapter Specs", symbol: "powerplug"),
        .init(id: "flow", title: "Power Flow", symbol: "arrow.triangle.branch"),
        .init(id: "powerMode", title: "Energy Mode", symbol: "leaf"),
        .init(id: "levelGraph", title: "Battery Level", symbol: "battery.75percent"),
        .init(id: "cyclesGraph", title: "Battery Cycles", symbol: "clock.arrow.circlepath"),
        .init(id: "temperatureGraph", title: "Battery Temperature", symbol: "thermometer.medium"),
        .init(id: "powerGraph", title: "Power Consumption", symbol: "bolt"),
        .init(id: "healthGraph", title: "Maximum Capacity", symbol: "heart.fill"),
        .init(id: "activity", title: "High Usage Apps", symbol: "waveform.path.ecg"),
        .init(id: "calibration", title: "Calibration Mode", symbol: "slider.vertical.3"),
        .init(id: "sleep", title: "Sleep Control", symbol: "moon")
    ]
}


enum WidgetOrder {
    enum Placement { case before, atDestinationIndex }

    static func visible(_ order: [String], allowed: Set<String>) -> [String] {
        var seen = Set<String>()
        return order.filter { allowed.contains($0) && seen.insert($0).inserted }
    }

    static func moving(_ source: String, relativeTo target: String, in order: [String], placement: Placement) -> [String]? {
        guard source != target, let from = order.firstIndex(of: source), let to = order.firstIndex(of: target) else { return nil }
        var result = order.filter { $0 != source }
        guard let index = result.firstIndex(of: target) else { return nil }
        // Dropping onto a later card takes its original slot, including the last slot.
        let insertion = placement == .atDestinationIndex && from < to ? index + 1 : index
        result.insert(source, at: insertion)
        return result == order ? nil : result
    }
}


struct WidgetEditRow: View {
    @Environment(\.cardDensity) private var density
    @Environment(\.colorScheme) private var colorScheme
    let id: String
    let title: String
    let order: [String]
    let move: (String, String) -> Void
    let remove: () -> Void

    var body: some View {
        let index = order.firstIndex(of: id)
        let previous = index.flatMap { $0 > 0 ? order[$0 - 1] : nil }
        let next = index.flatMap { $0 + 1 < order.count ? order[$0 + 1] : nil }
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .padding(DS.Inset.badge)
                .contentShape(Rectangle())
                .draggable(id)
                .help("Drag to reorder")
                .accessibilityLabel("Drag to reorder")
            Text(title)
                .dsFont(size: DS.Font.captionSize, weight: .medium)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { if let previous { move(id, previous) } } label: { Image(systemName: "chevron.up") }
                .disabled(previous == nil)
                .accessibilityLabel("Move \(title) up")
                .help("Move up")
            Button { if let next { move(next, id) } } label: { Image(systemName: "chevron.down") }
                .disabled(next == nil)
                .accessibilityLabel("Move \(title) down")
                .help("Move down")
            Button(action: remove) { Image(systemName: "minus.circle") }
                .accessibilityLabel("Remove \(title)")
                .help("Remove widget")
        }
        .buttonStyle(.borderless)
        .controlSize(density == .compact ? .small : .regular)
        .foregroundStyle(.secondary)
        .padding(.horizontal, density == .compact ? DS.Space.s : DS.Space.none)
        .padding(.vertical, density == .compact ? DS.Space.xs : DS.Inset.badgeCompact)
        .frame(minHeight: density == .compact ? PopoverLayout.editRowHeight : 0)
        .background {
            if density == .compact {
                RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous)
                    .fill(DS.insetFill(dark: colorScheme == .dark))
            }
        }
    }
}


struct WidgetDashboard: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing = false
    /// Charge control and status live in the hero card above the grid, so they aren't grid widgets.
    static let heroIDs: Set<String> = ["charge", "status"]
    private static let editable = WidgetDefinition.all.filter { $0.id != "calibration" && !heroIDs.contains($0.id) }
    private static let editableIDs = Set(editable.map(\.id))
    private var widgetOrder: [String] {
        WidgetOrder.visible(model.state.preferences.widgetOrder, allowed: Self.editableIDs)
            .filter { !model.state.preferences.hiddenWidgets.contains($0) }
    }
    /// Calibration is shown above the hero while it runs, so the grid never repeats it.
    var shown: [String] { widgetOrder.filter { $0 != "calibration" } }
    var body: some View {
        let available = Self.editable.filter { !widgetOrder.contains($0.id) }
        VStack(alignment: .leading, spacing: DS.Space.l) {
            PageHeader(title: "Dashboard", subtitle: nil) {
                Menu {
                    ForEach(available) { item in
                        Button { show(item.id) } label: { Label(item.title, systemImage: item.symbol) }
                    }
                } label: { Label("Add Widget", systemImage: "plus") }
                .disabled(available.isEmpty)
                .fixedSize()
                if editing {
                    Button("Done") { toggleEditing() }.buttonStyle(.borderedProminent)
                } else {
                    Button { toggleEditing() } label: { Label("Edit Layout", systemImage: "slider.horizontal.3") }
                }
            }
            HelperMissingBanner(model: model)
            NoticeBanners(model: model)
            if model.calibrationActive { CalibrationWidget(model: model) }
            ChargeWidget(model: model, hero: true)
            PowerFlowBar(model: model)
            if !shown.isEmpty {
                HeroSectionLabel(title: "Widgets", onWindow: true).padding(.top, DS.Space.xs)
            }
            if shown.isEmpty {
                CareCard(title: "Your dashboard is empty", symbol: "square.grid.2x2") {
                    Text("Use Add Widget to choose what to show.").foregroundStyle(.secondary)
                }
            }
            MasonryLayout(columns: 2, spacing: DS.Space.l) {
                ForEach(shown, id: \.self) { id in
                    VStack(alignment: .leading, spacing: 5) {
                        if editing && id != "calibration" {
                            WidgetEditRow(id: id, title: PopoverCatalog.title(id), order: widgetOrder,
                                          move: { model.moveWidget($0, relativeTo: $1) },
                                          remove: { model.customize { $0.hiddenWidgets.append(id) } })
                            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        }
                        Self.widget(id, model: model)
                    }
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
                    .dropDestination(for: String.self) { items, _ in
                        guard editing, let source = items.first, widgetOrder.contains(source), widgetOrder.contains(id) else { return false }
                        return model.moveWidget(source, relativeTo: id, placement: .atDestinationIndex)
                    }
                }
            }
            .animation(reduceMotion ? nil : Motion.tab, value: editing)
            .animation(reduceMotion ? nil : Motion.tab, value: shown)
        }
    }
    private func toggleEditing() { Motion.run(reduceMotion) { editing.toggle() } }
    func show(_ id: String) { Motion.run(reduceMotion) { model.customize { if !$0.widgetOrder.contains(id) { $0.widgetOrder.append(id) }; $0.hiddenWidgets.removeAll { $0 == id } } } }
    @ViewBuilder static func widget(_ id: String, model: BatteryModel) -> some View {
        switch id {
        case "charge": ChargeWidget(model: model)
        case "status": StatusWidget(model: model)
        case "flow": PowerFlowView(model: model)
        case "specs": SpecificationsWidget(model: model, type: "specs")
        case "health": SpecificationsWidget(model: model, type: "health")
        case "healthGauge": BatteryHealthGauge(model: model)
        case "adapter": SpecificationsWidget(model: model, type: "adapter")
        case "powerMode": PowerModeWidget(model: model)
        case "activity": EnergyWidget(model: model)
        case "sleep": ManualSleepWidget(model: model)
        case "calibration": CalibrationWidget(model: model)
        default: TelemetryGraph(model: model, history: model.telemetry, kind: id, endTime: TelemetryGraph.productionEndTime(model.now(), updateInterval: model.state.preferences.updateInterval))
        }
    }
}

extension BatteryModel {
    /// Presentation-only view of the battery level against the configured target. It uses the
    /// same availability flag as the header and menu bar, so the zeroed cold-start snapshot is
    /// never presented as a real 0%; a retained sample stays available through a later failure.
    var chargeLevelReadout: ChargeLevelReadout {
        ChargeLevelReadout(percent: battery.percent, target: currentLimit, available: battery.available,
                           sailingLower: activeSailingBand.map { Int($0.lowerBound) })
    }
}
