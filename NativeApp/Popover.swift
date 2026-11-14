import SwiftUI
import AppKit

/// Widgets and graphs the popover can show (spec: Popover Customization → Available widgets).
enum PopoverCatalog {
    static let widgets: [(id: String, title: String)] = [
        ("status", "Status"), ("flow", "Power Flow"), ("specs", "Specifications"), ("activity", "High Usage Apps"),
        ("powerMode", "Power Mode"), ("sleep", "Sleep Control"), ("health", "Battery Health"), ("adapter", "Power Adapter")
    ]
    static let graphs: [(id: String, title: String)] = [
        ("levelGraph", "Battery Level"), ("temperatureGraph", "Battery Temperature"), ("powerGraph", "Power Consumption"),
        ("healthGraph", "Maximum Capacity"), ("cyclesGraph", "Cycle Count")
    ]
    static func title(_ id: String) -> String { (widgets + graphs).first { $0.id == id }?.title ?? WidgetDefinition.all.first { $0.id == id }?.title ?? id }
    /// The popover list shown while calibration runs: the Calibration widget is added automatically.
    static func visible(_ list: [String], calibrating: Bool) -> [String] {
        calibrating && !list.contains("calibration") ? ["calibration"] + list : list
    }
}

/// The popover's SwiftUI tree stays mounted at its final size, so opening it only has to put an
/// already laid-out view on screen. While it is closed the hosting view is in no window (nothing is
/// drawn) and the model stops publishing live readings (`visibleUI`), so it costs nothing at idle.
struct PopoverRoot: View {
    @ObservedObject var model: BatteryModel
    var body: some View { PopoverView(model: model).frame(width: 440, height: 720) }
}

struct PopoverView: View {
    @ObservedObject var model: BatteryModel
    @State private var holdProgress = false
    var editing: Bool { model.popoverEditing }
    var list: [String] { PopoverCatalog.visible(model.state.preferences.popoverWidgets, calibrating: model.calibrationActive) }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "leaf.fill").foregroundStyle(model.accentColor)
                Text("ChargeGarden").font(.headline)
                if model.state.preferences.popoverShowPercentage { Text("\(model.battery.percent)%").font(.headline.monospacedDigit()).foregroundStyle(.secondary) }
                Spacer()
                if editing { Button("Done") { model.popoverEditing = false }.buttonStyle(.borderedProminent) }
                else {
                    Button { model.popoverEditing = true } label: { Image(systemName: "slider.horizontal.3") }.help("Edit popover")
                    Button { showMain() } label: { Image(systemName: "gearshape") }.help("Open Dashboard and Settings")
                }
            }.padding(.horizontal, 16).padding(.vertical, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    NoticeBanners(model: model)
                    ChargeWidget(model: model)
                    ForEach(list, id: \.self) { id in
                        VStack(alignment: .leading, spacing: 4) {
                            if editing && id != "calibration" || editing && model.state.preferences.popoverWidgets.contains(id) {
                                HStack {
                                    Image(systemName: "line.3.horizontal"); Text(PopoverCatalog.title(id)).font(.caption.weight(.semibold)); Spacer()
                                    Button { model.customize { $0.popoverWidgets.removeAll { $0 == id } } } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }.buttonStyle(.borderless).help("Remove")
                                }.foregroundStyle(.secondary)
                            }
                            WidgetDashboard.widget(id, model: model)
                            if editing && id == "specs" { SpecificationRowsEditor(model: model) }
                            if editing && id == "powerMode" {
                                Picker("Style", selection: model.preference(\.compactPowerMode)) { Text("Full").tag(false); Text("Compact").tag(true) }.pickerStyle(.segmented).font(.caption)
                            }
                        }
                        .draggable(id)
                        .dropDestination(for: String.self) { items, _ in
                            guard editing, let source = items.first else { return false }
                            model.movePopoverWidget(source, before: id); return true
                        }
                    }
                    if editing { PopoverAddSection(model: model) }
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }
            // Press and hold the bottom edge to enter edit mode.
            ZStack {
                Rectangle().fill(Color.primary.opacity(holdProgress ? 0.12 : 0.001))
                Capsule().fill(Color.secondary.opacity(0.35)).frame(width: 36, height: 4)
            }
            .frame(height: 18).contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.6, perform: { model.popoverEditing = true }, onPressingChanged: { holdProgress = $0 })
            .help("Press and hold to edit the popover")
            .accessibilityAddTraits(.isButton).accessibilityLabel("Edit popover")
        }
        .background(model.state.preferences.theme == "dark" ? Color(white: 0.12) : Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(model.state.preferences.theme == "system" ? nil : model.state.preferences.theme == "light" ? .light : .dark)
        .tint(model.accentColor)
    }
    func showMain() { NSApplication.shared.activate(ignoringOtherApps: true); NSApplication.shared.windows.first(where: { $0.title == "ChargeGarden" })?.makeKeyAndOrderFront(nil) }
}

struct PopoverAddSection: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Add Widgets", symbol: "plus.square.on.square") {
            chips(PopoverCatalog.widgets)
            Text("Add Graphs").font(.subheadline.weight(.semibold))
            chips(PopoverCatalog.graphs)
            Picker("Start from a style", selection: Binding(get: { "" }, set: { id in if let preset = PopoverPreset.all.first(where: { $0.id == id }) { model.customize { $0.popoverWidgets = preset.widgets; $0.popoverPreset = preset.id } } })) {
                Text("Choose…").tag(""); ForEach(PopoverPreset.all) { Text($0.title).tag($0.id) }
            }
        }
    }
    func chips(_ items: [(id: String, title: String)]) -> some View {
        let missing = items.filter { !model.state.preferences.popoverWidgets.contains($0.id) }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(missing, id: \.id) { item in
                Button { model.customize { $0.popoverWidgets.append(item.id) } } label: { Label(item.title, systemImage: "plus") }.controlSize(.small)
            }
            if missing.isEmpty { Text("All added").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct SpecificationRowsEditor: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        DisclosureGroup("Rows shown") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading) {
                ForEach(MenuMetric.catalog.filter { !["topUp", "heat", "sailing", "calibration"].contains($0.id) }) { item in
                    Toggle(item.title, isOn: Binding(get: { model.state.preferences.specificationFields.contains(item.id) }, set: { value in model.customize { if value { $0.specificationFields.append(item.id) } else { $0.specificationFields.removeAll { $0 == item.id } } } })).toggleStyle(.checkbox)
                }
            }
        }.font(.caption)
    }
}

/// Plain-words description of what ChargeGarden is doing right now.
struct StatusWidget: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        let state = model.liveState
        let symbols = StatusIcon.symbol(for: state)
        CareCard(title: "Status", symbol: "leaf") {
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: symbols.base).font(.title).foregroundStyle(model.accentColor)
                    if let badge = StatusIcon.badge(heat: model.care?.heatHeld == true, topUp: model.care?.topUp == true, calibrating: model.calibrationActive) ?? symbols.badge {
                        Image(systemName: badge).font(.caption.bold()).padding(2).background(Circle().fill(.background))
                    }
                }.frame(width: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.statusTitle).font(.headline)
                    Text(model.statusExplanation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

extension BatteryModel {
    func movePopoverWidget(_ source: String, before target: String) {
        guard source != target else { return }
        customize { p in
            if let from = p.popoverWidgets.firstIndex(of: source) { p.popoverWidgets.remove(at: from) }
            p.popoverWidgets.insert(source, at: p.popoverWidgets.firstIndex(of: target) ?? p.popoverWidgets.endIndex)
        }
    }
}
