import SwiftUI
import Charts
import AppKit

struct WidgetDefinition: Identifiable {
    let id: String
    let title: String
    let symbol: String
    /// Memoised per copy language like `NavSection.all` (relay5 R5-9): every chart resolved its
    /// definition by rebuilding this whole localised catalogue, 0.57–0.81 ms per lookup.
    private static let catalogue = CopyCatalogCache<[WidgetDefinition]>()
    static var all: [Self] { catalogue.value { build() } }
    private static func build() -> [Self] { [
        .init(id: "charge", title: AppText.WidgetsCore.chargeControl, symbol: "battery.75percent"),
        .init(id: "status", title: AppText.WidgetsCore.status, symbol: "leaf"),
        .init(id: "specs", title: AppText.WidgetsCore.specifications, symbol: "bolt"),
        .init(id: "health", title: AppText.WidgetsCore.batteryHealth, symbol: "heart"),
        .init(id: "healthGauge", title: AppText.WidgetsCore.healthGauge, symbol: "heart.circle"),
        .init(id: "adapter", title: AppText.WidgetsCore.powerAdapterSpecs, symbol: "powerplug"),
        .init(id: "flow", title: AppText.WidgetsCore.powerFlow, symbol: "arrow.triangle.branch"),
        .init(id: "powerMode", title: AppText.WidgetsCore.energyMode, symbol: "leaf"),
        .init(id: "levelGraph", title: AppText.WidgetsCore.batteryLevel, symbol: "battery.75percent"),
        .init(id: "cyclesGraph", title: AppText.WidgetsCore.batteryCycles, symbol: "clock.arrow.circlepath"),
        .init(id: "temperatureGraph", title: AppText.WidgetsCore.batteryTemperature, symbol: "thermometer.medium"),
        .init(id: "powerGraph", title: AppText.WidgetsCore.powerConsumption, symbol: "bolt"),
        .init(id: "healthGraph", title: AppText.WidgetsCore.maximumCapacity, symbol: "heart.fill"),
        .init(id: "activity", title: AppText.WidgetsCore.highUsageApps, symbol: "waveform.path.ecg"),
        .init(id: "calibration", title: AppText.WidgetsCore.calibrationMode, symbol: "slider.vertical.3"),
        .init(id: "sleep", title: AppText.WidgetsCore.sleepControl, symbol: "moon")
    ] }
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
        HStack(spacing: DS.Space.s) {
            Image(systemName: "line.3.horizontal")
                .padding(DS.Inset.badge)
                .contentShape(Rectangle())
                .draggable(id)
                .help(AppText.WidgetsCore.dragToReorder)
                // The grip itself is pointer-only; VoiceOver and keyboard users get explicit
                // Move Up/Move Down buttons beside it, so exposing the grip would be a dead stop.
                .accessibilityHidden(true)
            Text(title)
                .dsFont(size: DS.Font.captionSize, weight: .medium)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { if let previous { move(id, previous) } } label: { Image(systemName: "chevron.up") }
                .disabled(previous == nil)
                .accessibilityLabel(AppText.WidgetsCore.moveUp(title))
                .help(AppText.WidgetsCore.moveUp)
            Button { if let next { move(next, id) } } label: { Image(systemName: "chevron.down") }
                .disabled(next == nil)
                .accessibilityLabel(AppText.WidgetsCore.moveDown(title))
                .help(AppText.WidgetsCore.moveDown)
            Button(action: remove) { Image(systemName: "minus.circle") }
                .accessibilityLabel(AppText.WidgetsCore.remove(title))
                .help(AppText.WidgetsCore.removeWidget)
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
    @Environment(\.accessibilityReduceMotionEffective) private var reduceMotion
    private var editing: Bool { model.dashboardLayoutEditing }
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
            PageHeader(title: AppText.WidgetsCore.dashboard, subtitle: nil) {
                ScaledMenuButton(title: AppText.WidgetsCore.addWidget, symbol: "plus") {
                    ForEach(available) { item in
                        Button { show(item.id) } label: { Label(item.title, systemImage: item.symbol) }
                    }
                }
                .disabled(available.isEmpty)
                .fixedSize()
                if editing {
                    Button(AppText.Common.done) { toggleEditing() }.buttonStyle(.borderedProminent)
                } else {
                    Button { toggleEditing() } label: { Label(AppText.WidgetsCore.editLayout, systemImage: "slider.horizontal.3").dsFont(size: DS.Font.pageSubtitleSize) }
                }
            }
            NoBatteryBanner(model: model)
            HelperMissingBanner(model: model)
            NoticeBanners(model: model)
            if model.calibrationActive { CalibrationWidget(model: model) }
            ChargeWidget(model: model, hero: true)
            PowerFlowBar(model: model)
            if !shown.isEmpty {
                HeroSectionLabel(title: AppText.WidgetsCore.widgets, onWindow: true).padding(.top, DS.Space.xs)
            }
            if shown.isEmpty {
                CareCard(title: AppText.WidgetsCore.yourDashboardIsEmpty, symbol: "square.grid.2x2") {
                    Text(AppText.WidgetsCore.useAddWidgetToChooseWhatTo).foregroundStyle(.secondary)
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
    private func toggleEditing() { Motion.run(reduceMotion) { model.dashboardLayoutEditing.toggle() } }
    func show(_ id: String) { Motion.run(reduceMotion) { model.customize { if !$0.widgetOrder.contains(id) { $0.widgetOrder.append(id) }; $0.hiddenWidgets.removeAll { $0 == id } } } }
    @ViewBuilder static func widget(_ id: String, model: BatteryModel) -> some View {
        switch id {
        case "charge": ChargeWidget(model: model)
        case "status": StatusWidget(model: model)
        case "flow": PowerFlowView(model: model)
        case "specs": SpecificationsWidget(model: model, type: "specs").equatable()
        case "health": SpecificationsWidget(model: model, type: "health").equatable()
        case "healthGauge": BatteryHealthGauge(model: model).equatable()
        case "adapter": SpecificationsWidget(model: model, type: "adapter").equatable()
        case "powerMode": PowerModeWidget(model: model).equatable()
        case "activity": EnergyWidget(model: model).equatable()
        case "sleep": ManualSleepWidget(model: model).equatable()
        case "calibration": CalibrationWidget(model: model)
        default: TelemetryGraph(model: model, history: model.telemetry, kind: id, endTime: TelemetryGraph.productionEndTime(model.now(), updateInterval: model.state.preferences.updateInterval)).equatable()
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
