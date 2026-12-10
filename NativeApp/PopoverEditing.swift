import SwiftUI
import AppKit

struct PopoverAddSection: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        CareCard(title: AppText.Popover.addWidgets, symbol: "plus.square.on.square") {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                PopoverEditorSection(title: AppText.Popover.widgetsSection) { chips(PopoverCatalog.widgets) }
                PopoverEditorSection(title: AppText.Popover.graphsSection) { chips(PopoverCatalog.graphs) }
                PopoverEditorSection(title: AppText.Popover.startFromStyle) {
                    Picker(AppText.Popover.startFromStyle, selection: Binding(get: { "" }, set: { id in
                        if let preset = PopoverPreset.all.first(where: { $0.id == id }) {
                            model.customize { $0.popoverWidgets = preset.widgets }
                        }
                    })) {
                        Text(AppText.Popover.choose).tag(""); ForEach(PopoverPreset.all) { Text($0.title).tag($0.id) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityLabel(AppText.Popover.startFromAStyle)
                }
            }
        }
    }
    func chips(_ items: [(id: String, title: String)]) -> some View {
        let missing = items.filter { !model.state.preferences.popoverWidgets.contains($0.id) }
        let columns = PopoverLayout.stacksControls(for: dynamicTypeSize)
            ? [GridItem(.flexible(), alignment: .leading)]
            : [GridItem(.adaptive(minimum: 136), alignment: .leading)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: DS.Space.s) {
            ForEach(missing, id: \.id) { item in
                Button { model.customize { $0.popoverWidgets.append(item.id) } } label: {
                    Label(item.title, systemImage: "plus")
                        .dsFont(size: DS.Font.captionSize)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, DS.Inset.chipHorizontal)
                        .padding(.vertical, DS.Inset.chipVertical)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint(AppText.Popover.addsWidget)
            }
            if missing.isEmpty { Text(AppText.Popover.allAdded).dsFont(size: DS.Font.captionSize).foregroundStyle(.secondary) }
        }
    }
}

/// One titled cluster inside the popover's add-section editor.
private struct PopoverEditorSection<Content: View>: View {
    var title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(title)
                .dsFont(size: DS.Font.captionSize, weight: .semibold)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

struct SpecificationRowsEditor: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        DisclosureGroup(AppText.Popover.rowsShown) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading) {
                ForEach(MenuMetric.catalog.filter { !["topUp", "heat", "sailing", "calibration"].contains($0.id) }) { item in
                    Toggle(item.title, isOn: Binding(get: { model.state.preferences.specificationFields.contains(item.id) }, set: { value in model.customize { if value { $0.specificationFields.append(item.id) } else { $0.specificationFields.removeAll { $0 == item.id } } } })).toggleStyle(.checkbox)
                }
            }
        }.dsFont(size: DS.Font.captionSize)
    }
}
