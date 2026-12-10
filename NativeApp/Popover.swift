import SwiftUI
import AppKit

/// Widgets and graphs the popover can show (spec: Popover Customization → Available widgets).
enum PopoverCatalog {
    static let widgets: [(id: String, title: String)] = [
        ("status", "Status"), ("flow", "Power Flow"), ("specs", "Specifications"), ("activity", "High Usage Apps"),
        ("powerMode", "Power Mode"), ("sleep", "Sleep Control"), ("health", "Battery Health"), ("healthGauge", "Health Gauge"), ("adapter", "Power Adapter")
    ]
    static let graphs: [(id: String, title: String)] = [
        ("levelGraph", "Battery Level"), ("temperatureGraph", "Battery Temperature"), ("powerGraph", "Power Consumption"),
        ("healthGraph", "Maximum Capacity"), ("cyclesGraph", "Cycle Count")
    ]
    static let availableIDs = Set((widgets + graphs).map(\.id)).union(["calibration"])
    static func title(_ id: String) -> String { (widgets + graphs).first { $0.id == id }?.title ?? WidgetDefinition.all.first { $0.id == id }?.title ?? id }
    /// The popover list shown while calibration runs: the Calibration widget is added automatically.
    static func visible(_ list: [String], calibrating: Bool) -> [String] {
        calibrating && !list.contains("calibration") ? ["calibration"] + list : list
    }
}

enum PopoverLayout {
    static let preferredSize = CGSize(width: 344, height: 320)

    static func size(on visibleSize: CGSize) -> CGSize {
        CGSize(width: min(preferredSize.width, max(1, visibleSize.width - 24)),
               height: min(preferredSize.height, max(1, floor(visibleSize.height * 0.48))))
    }

    static func preferredEdge(isFlipped: Bool) -> NSRectEdge {
        isFlipped ? .maxY : .minY
    }
}

/// The popover renders at the size chosen for its display.
struct PopoverRoot: View {
    @ObservedObject var model: BatteryModel
    var size = PopoverLayout.preferredSize
    var body: some View { PopoverView(model: model).frame(width: size.width, height: size.height) }
}

/// The popover's always-visible header. Its percentage is the same shared readout the menu
/// bar shows: before the first successful sample it is an explicit placeholder, not the
/// zeroed default snapshot, while a real 0% still renders as "0%".
struct PopoverHeader: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.staticRendering) private var staticRendering
    @Environment(\.colorScheme) private var colorScheme
    private var editing: Bool { model.popoverEditing }
    var showMain: () -> Void
    var percentageText: String {
        BatteryReadoutCopy.percentageText(percent: model.battery.percent, available: model.battery.available)
    }
    var percentageAccessibility: String {
        BatteryReadoutCopy.percentageAccessibility(percent: model.battery.percent, available: model.battery.available)
    }
    var body: some View {
        let powerSource = model.powerSourceReadout
        let livePulse = model.uiVisible && !reduce && !staticRendering && !powerSource.isNeutral
            && (model.liveState == .charging || model.care?.topUp == true || model.calibrationActive)
        let headerSymbol = StatusIcon.symbol(for: model.liveState, powerSource: powerSource).base
        let watts = model.battery.watts
        let showPercentage = model.state.preferences.popoverShowPercentage
        let dark = colorScheme == .dark
        let tile = Contrast.tile(model.stateHue)
        // The watt badge is coloured text on its own tint, so it reads the same ink the other
        // tinted pills use instead of the raw accent at small sizes.
        let wattColor: Color = watts > 0 ? model.accentColor : Hue.heat
        let wattBackground = Contrast.RGB(wattColor).over(Contrast.window(dark: dark), alpha: dark ? 0.22 : 0.13)
        let wattInk = Contrast.ink(wattColor, on: wattBackground, dark: dark)
        HStack(alignment: .center, spacing: DS.Space.s + 2) {
            Image(systemName: headerSymbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tile.ink)
                .symbolEffect(.pulse, options: .repeating, isActive: livePulse)
                .frame(width: 36, height: 36)
                .background(LinearGradient(colors: [tile.top, tile.bottom], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .center, spacing: DS.Space.s) {
                    if showPercentage {
                        Text(percentageText)
                            .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                            .lineLimit(1)
                            .fixedSize()
                            .contentTransition(.numericText())
                            .accessibilityLabel(percentageAccessibility)
                    } else {
                        statusText
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(2)
                    }
                    if watts.isFinite && abs(watts) >= 0.5 && !powerSource.isNeutral {
                        Text(String(format: abs(watts) >= 100 ? "%+.0f W" : "%+.1f W", watts))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(wattInk.color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(wattBackground.color, in: Capsule())
                            .overlay(Capsule().strokeBorder(wattColor.opacity(dark ? 0.38 : 0.28), lineWidth: 1))
                            .contentTransition(.numericText())
                    }
                }
                if showPercentage {
                    statusText
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.85)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: DS.Space.xs)
            if editing {
                Button("Done") { Motion.run(reduce) { model.popoverEditing = false } }
                    .buttonStyle(PillButtonStyle(color: model.stateHue, prominent: true))
                    .controlSize(.small)
            } else {
                HStack(spacing: 0) {
                    PopoverHeaderButton(symbol: "slider.horizontal.3", label: "Edit popover", help: "Edit popover") {
                        Motion.run(reduce) { model.popoverEditing = true }
                    }
                    Rectangle().fill(DS.hairline(dark: dark)).frame(width: 1, height: 14)
                        .accessibilityHidden(true)
                    PopoverHeaderButton(symbol: "gearshape", label: "Open Dashboard and Settings", help: "Open Dashboard and Settings") {
                        showMain()
                    }
                }
                .background(DS.insetFill(dark: dark), in: Capsule())
                .overlay(Capsule().strokeBorder(DS.hairline(dark: dark), lineWidth: 1))
            }
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.top, DS.Space.m)
        .padding(.bottom, DS.Space.s)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DS.hairline(dark: dark)).frame(height: 1).accessibilityHidden(true)
        }
        .animation(reduce ? nil : Motion.tab, value: editing)
    }
    private var statusText: some View {
        Text(model.statusTitle)
            .accessibilityLabel(model.statusAccessibilityTitle)
    }
}

/// One icon in the header's edit/settings cluster. The shared capsule and the hover disc read as
/// a single toolbar, while each button keeps its own name for VoiceOver.
private struct PopoverHeaderButton: View {
    var symbol: String
    var label: String
    var help: String
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(hovered ? Color.primary : Color.secondary)
                .frame(width: 28, height: 26)
                .background(hovered ? Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06) : Color.clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(SpringButtonStyle())
        .onHover { hovered = $0 }
        .animation(reduce ? nil : Motion.gentle, value: hovered)
        .help(help)
        .accessibilityLabel(label)
    }
}

struct PopoverView: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var colorScheme
    @State private var holdProgress = false
    @State private var editHovered = false
    var editing: Bool { model.popoverEditing }
    private var widgetOrder: [String] {
        WidgetOrder.visible(model.state.preferences.popoverWidgets, allowed: PopoverCatalog.availableIDs)
    }
    var list: [String] { PopoverCatalog.visible(widgetOrder, calibrating: model.calibrationActive) }
    private var readoutNeedsAttention: Bool {
        let now = model.now()
        return model.readoutStatus(now: now) != .current || model.readoutAttemptFailed || model.readoutNeedsRetry(now: now)
    }
    var body: some View {
        VStack(spacing: 0) {
            PopoverHeader(model: model, showMain: showMain)
            // A current reading is implied by the header itself; the freshness line appears only
            // when there is something to say (delayed, unavailable, failed or offering Retry).
            if readoutNeedsAttention {
                BatteryReadoutLine(model: model)
                    .padding(.horizontal, DS.Space.m)
                    .padding(.top, DS.Space.s)
                    .padding(.bottom, DS.Space.s)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Space.s) {
                    HelperMissingBanner(model: model, compact: true)
                    NoticeBanners(model: model)
                    ActiveModesStrip(model: model)
                    ChargeWidget(model: model, compact: true)
                    ForEach(list, id: \.self) { id in
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            if editing && widgetOrder.contains(id) {
                                // The row draws its own inset rail; only align it with the cards.
                                WidgetEditRow(id: id, title: PopoverCatalog.title(id), order: widgetOrder,
                                              move: { model.movePopoverWidget($0, relativeTo: $1) },
                                              remove: { model.customize { $0.popoverWidgets.removeAll { $0 == id } } })
                                .padding(.horizontal, DS.Space.m)
                                .transition(reduce ? .opacity : .move(edge: .top).combined(with: .opacity))
                            }
                            WidgetDashboard.widget(id, model: model)
                            if editing && id == "specs" {
                                SpecificationRowsEditor(model: model)
                                    .transition(reduce ? .opacity : .move(edge: .top).combined(with: .opacity))
                            }
                            if editing && id == "powerMode" {
                                Picker("Style", selection: model.preference(\.compactPowerMode)) { Text("Full").tag(false); Text("Compact").tag(true) }.pickerStyle(.segmented).font(.caption)
                                    .transition(reduce ? .opacity : .move(edge: .top).combined(with: .opacity))
                            }
                        }
                        .transition(reduce ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
                        .dropDestination(for: String.self) { items, _ in
                            guard editing, let source = items.first, widgetOrder.contains(source), widgetOrder.contains(id) else { return false }
                            return model.movePopoverWidget(source, relativeTo: id, placement: .atDestinationIndex)
                        }
                    }
                    if editing {
                        PopoverAddSection(model: model)
                            .transition(reduce ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, DS.Space.m)
                .padding(.top, DS.Space.s)
                .padding(.bottom, DS.Space.s)
                .environment(\.cardDensity, .compact)
                .animation(reduce ? nil : Motion.tab, value: editing)
                .animation(reduce ? nil : Motion.tab, value: list)
            }
            // Press and hold the bottom edge to enter edit mode.
            ZStack {
                Rectangle().fill(Color.primary.opacity(holdProgress ? 0.10 : editHovered ? 0.035 : 0.001))
                Capsule()
                    .fill(holdProgress ? model.accentColor : Color.secondary.opacity(editHovered ? 0.55 : 0.35))
                    .frame(width: holdProgress ? 56 : 30, height: 4)
                    .animation(reduce ? nil : .snappy(duration: 0.25), value: holdProgress)
                    .accessibilityHidden(true)
            }
            .frame(height: 18)
            .overlay(alignment: .top) {
                Rectangle().fill(DS.hairline(dark: colorScheme == .dark)).frame(height: 1)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .onHover { editHovered = $0 }
            .animation(reduce ? nil : Motion.gentle, value: editHovered)
            .onLongPressGesture(minimumDuration: 0.6, perform: { Motion.run(reduce) { model.popoverEditing = true } }, onPressingChanged: { holdProgress = $0 })
            .help("Press and hold to edit the popover")
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Edit popover")
            .accessibilityAction { Motion.run(reduce) { model.popoverEditing = true } }
        }
        .background(ThemedBackdrop())
        .preferredColorScheme(model.state.preferences.theme == "system" ? nil : model.state.preferences.theme == "light" ? .light : .dark)
        .tint(model.accentColor)
        .environment(\.cardAccent, model.accentColor)
    }
    func showMain() { DashboardWindowController.shared.show(model: model) }
}

struct PopoverAddSection: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Add Widgets", symbol: "plus.square.on.square") {
            chips(PopoverCatalog.widgets)
            HeroSectionLabel(title: "Add Graphs")
            chips(PopoverCatalog.graphs)
            Picker("Start from a style", selection: Binding(get: { "" }, set: { id in if let preset = PopoverPreset.all.first(where: { $0.id == id }) { model.customize { $0.popoverWidgets = preset.widgets; $0.popoverPreset = preset.id } } })) {
                Text("Choose…").tag(""); ForEach(PopoverPreset.all) { Text($0.title).tag($0.id) }
            }
            .controlSize(.small)
        }
    }
    func chips(_ items: [(id: String, title: String)]) -> some View {
        let missing = items.filter { !model.state.preferences.popoverWidgets.contains($0.id) }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(missing, id: \.id) { item in
                Button { model.customize { $0.popoverWidgets.append(item.id) } } label: { Label(item.title, systemImage: "plus") }
                    .buttonStyle(PillButtonStyle(color: Hue.charge))
                    .controlSize(.small)
            }
            if missing.isEmpty { Text("All added").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct SpecificationRowsEditor: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        DisclosureGroup("Rows shown") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(MenuMetric.catalog.filter { !["topUp", "heat", "sailing", "calibration"].contains($0.id) }) { item in
                    Toggle(item.title, isOn: Binding(get: { model.state.preferences.specificationFields.contains(item.id) }, set: { value in model.customize { if value { $0.specificationFields.append(item.id) } else { $0.specificationFields.removeAll { $0 == item.id } } } })).toggleStyle(.checkbox)
                }
            }
            .padding(.top, 2)
        }
        .font(.caption)
        .tint(model.stateHue)
    }
}

/// The shared readout-freshness line. The model invalidates visible SwiftUI through
/// readoutRevision whenever a read starts or finishes, and while the shared flight is pending
/// both this line and the menu tooltip describe the same "refreshing now" state.
struct BatteryReadoutLine: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let now = model.now()
        let status = model.readoutStatus(now: now)
        let refreshing = model.readoutRefreshing
        let failed = model.readoutAttemptFailed
        let needsRetry = model.readoutNeedsRetry(now: now)
        let line = model.readoutLine(now: now)
        let dark = colorScheme == .dark
        let hue: Color = failed || status == .unavailable ? Hue.automation : status == .delayed ? Hue.heat : Hue.settings
        let background = Contrast.RGB(hue).over(Contrast.window(dark: dark), alpha: dark ? 0.18 : 0.10)
        let ink = Contrast.ink(hue, on: background, dark: dark)
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: failed ? BatteryReadoutStatus.unavailable.symbol : status.symbol)
                .font(.caption2)
                .foregroundStyle(ink.color)
                .accessibilityHidden(true)
            Text(line)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(line)
            Spacer(minLength: 4)
            if needsRetry {
                Button {
                    _ = model.requestBatteryRetry()
                } label: {
                    Text(BatteryReadoutCopy.buttonTitle(refreshing: refreshing))
                }
                .buttonStyle(PillButtonStyle(color: hue))
                .controlSize(.small)
                .fixedSize()
                .disabled(refreshing)
                .help(BatteryReadoutCopy.accessibilityHint(refreshing: refreshing))
                .accessibilityLabel(BatteryReadoutCopy.accessibilityLabel(refreshing: refreshing))
                .accessibilityHint(BatteryReadoutCopy.accessibilityHint(refreshing: refreshing))
                .accessibilityValue(refreshing ? "Read in progress" : failed ? "Latest refresh failed" : status.title)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(background.color, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
            .strokeBorder(hue.opacity(dark ? 0.35 : 0.22), lineWidth: 1))
    }
}

/// Plain-words description of what ChargeGarden is doing right now.
struct StatusWidget: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.staticRendering) private var staticRendering
    @Environment(\.cardDensity) private var density
    var body: some View {
        if density == .compact { compactBody } else { regularBody }
    }
    /// The popover header already names the state, so the compact card leads with the reason.
    private var compactBody: some View {
        let status = model.statusReadout
        let symbols = StatusIcon.symbol(for: model.liveState, powerSource: model.powerSourceReadout)
        return HStack(alignment: .top, spacing: DS.Space.m) {
            SymbolTile(symbol: symbols.base, size: 24, color: model.stateHue)
            VStack(alignment: .leading, spacing: 3) {
                Text(status.title).font(DS.Font.compactCardTitle)
                Text(status.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineSpacing(1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(hue: model.stateHue)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status. \(status.title). \(status.explanation)")
    }
    @ViewBuilder private var regularBody: some View {
        let state = model.liveState
        let powerSource = model.powerSourceReadout
        let status = model.statusReadout
        let symbols = StatusIcon.symbol(for: state, powerSource: powerSource)
        let activePulse = model.uiVisible && !reduce && !staticRendering && !powerSource.isNeutral && (state == .charging || model.care?.topUp == true || model.calibrationActive)
        CareCard(title: "Status", symbol: "leaf") {
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    ZStack {
                        if activePulse && !ProcessInfo.processInfo.isLowPowerModeEnabled {
                            TimelineView(.animation(minimumInterval: 1 / 12, paused: !activePulse)) { timeline in
                                let t = timeline.date.timeIntervalSinceReferenceDate
                                let wave = (t * 0.7).truncatingRemainder(dividingBy: 1)
                                Circle()
                                    .stroke(model.accentColor.opacity((1 - wave) * 0.55), lineWidth: 1.5)
                                    .frame(width: 30 + CGFloat(wave) * 14, height: 30 + CGFloat(wave) * 14)
                            }
                            Circle()
                                .fill(model.accentColor.opacity(0.14))
                                .frame(width: 32, height: 32)
                        }
                        Image(systemName: symbols.base)
                            .font(.title)
                            .foregroundStyle(model.accentColor)
                            .symbolEffect(.pulse, options: .repeating, isActive: activePulse)
                    }
                    if let badge = StatusIcon.badge(heat: model.care?.heatHeld == true, topUp: model.care?.topUp == true, calibrating: model.calibrationActive, freshness: model.readoutStatus(), attemptFailed: model.readoutAttemptFailed, hasSample: model.battery.available) ?? symbols.badge {
                        Image(systemName: badge).font(.caption.bold()).padding(2).background(Circle().fill(.background))
                    }
                }.frame(width: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(status.title).font(.headline)
                    Text(status.explanation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status. \(status.title). \(status.explanation)")
    }
}

extension BatteryModel {
    @discardableResult
    func movePopoverWidget(_ source: String, relativeTo target: String, placement: WidgetOrder.Placement = .before) -> Bool {
        guard let order = WidgetOrder.moving(source, relativeTo: target, in: state.preferences.popoverWidgets, placement: placement) else { return false }
        customize { $0.popoverWidgets = order }
        return true
    }
}
