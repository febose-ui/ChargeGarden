import SwiftUI
import AppKit

/// Widgets and graphs the popover can show (spec: Popover Customization → Available widgets).
enum PopoverCatalog {
    static var widgets: [(id: String, title: String)] { AppText.Popover.widgets }
    static var graphs: [(id: String, title: String)] { AppText.Popover.graphs }
    static let availableIDs = Set((widgets + graphs).map(\.id)).union(["calibration"])
    static func title(_ id: String) -> String { (widgets + graphs).first { $0.id == id }?.title ?? WidgetDefinition.all.first { $0.id == id }?.title ?? id }
    /// The popover list shown while calibration runs: the Calibration widget is added automatically.
    static func visible(_ list: [String], calibrating: Bool) -> [String] {
        calibrating && !list.contains("calibration") ? ["calibration"] + list : list
    }
}

enum PopoverLayout {
    static let preferredSize = CGSize(width: 344, height: 320)
    static let horizontalPadding = DS.Space.m
    static let sectionSpacing = DS.Space.s
    static let rowSpacing = DS.Space.s
    static let controlRowHeight: CGFloat = 28
    static let meterRowHeight: CGFloat = 24
    static let editRowHeight: CGFloat = 28

    /// Accessibility text sizes move narrow control clusters onto separate rows instead of
    /// squeezing or truncating them. At the default macOS size the compact row layout is unchanged.
    static func stacksControls(for typeSize: DynamicTypeSize) -> Bool { typeSize.isAccessibilitySize }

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
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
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
        let livePulse = model.uiVisible && !reduce && !powerSource.isNeutral
            && (model.liveState == .charging || model.care?.topUp == true || model.calibrationActive)
        let headerSymbol = StatusIcon.symbol(for: model.liveState, powerSource: powerSource).base
        let watts = model.battery.watts
        let showPercentage = model.state.preferences.popoverShowPercentage
        HStack(alignment: .center, spacing: DS.Space.m) {
            Image(systemName: headerSymbol)
                .font(DS.Font.cardHeadline)
                .foregroundStyle(Contrast.tile(model.stateHue).ink)
                .symbolEffect(.pulse, options: .repeating, isActive: livePulse)
                .frame(width: 34, height: 34)
                .background(LinearGradient(colors: [Contrast.tile(model.stateHue).top, Contrast.tile(model.stateHue).bottom], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
                .shadow(color: model.stateHue.opacity(0.35), radius: 4, y: 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if showPercentage {
                        Text(percentageText)
                            .dsFont(size: DS.Font.popoverValueSize, weight: .bold, design: .rounded)
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize()
                            .contentTransition(.numericText())
                            .accessibilityLabel(percentageAccessibility)
                    } else {
                        statusText
                    }
                    if watts.isFinite && abs(watts) >= 0.5 && !powerSource.isNeutral {
                        Text(DisplayFormat.watts(watts, digits: abs(watts) >= 100 ? 0 : 1, signed: true))
                            .dsFont(size: DS.Font.caption2Size, weight: .semibold)
                            .monospacedDigit()
                            .foregroundStyle(Contrast.ink(watts > 0 ? model.accentColor : .orange, on: Contrast.tinted(watts > 0 ? model.accentColor : .orange, alpha: Contrast.pillAlpha, context: nil, dark: colorScheme == .dark), dark: colorScheme == .dark).color)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, DS.Inset.miniChipHorizontal)
                            .padding(.vertical, DS.Inset.miniChipVertical)
                            .background(Contrast.tinted(watts > 0 ? model.accentColor : .orange, alpha: Contrast.pillAlpha, context: nil, dark: colorScheme == .dark).color, in: Capsule())
                            .contentTransition(.numericText())
                    }
                }
                if showPercentage {
                    statusText.foregroundStyle(.secondary)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: DS.Space.xs)
            if editing {
                Button(AppText.Common.done) { Motion.run(reduce) { model.popoverEditing = false } }
                    .buttonStyle(PillButtonStyle(color: Hue.settings))
                    .frame(minHeight: PopoverLayout.controlRowHeight)
            } else {
                Button { Motion.run(reduce) { model.popoverEditing = true } } label: {
                    Image(systemName: "slider.horizontal.3")
                        .dsFont(size: DS.Font.popoverRowSize, weight: .semibold)
                        .frame(width: PopoverLayout.controlRowHeight, height: PopoverLayout.controlRowHeight)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                }
                .buttonStyle(SpringButtonStyle())
                .accessibilityLabel(AppText.Popover.edit)
                .help(AppText.Popover.edit)
                Button { showMain() } label: {
                    Image(systemName: "gearshape")
                        .dsFont(size: DS.Font.popoverRowSize, weight: .semibold)
                        .frame(width: PopoverLayout.controlRowHeight, height: PopoverLayout.controlRowHeight)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                }
                .buttonStyle(SpringButtonStyle())
                .accessibilityLabel(AppText.Popover.openDashboard)
                .help(AppText.Popover.openDashboard)
            }
        }
        .padding(.horizontal, PopoverLayout.horizontalPadding)
        .padding(.top, DS.Space.m)
        .padding(.bottom, DS.Space.s)
    }
    private var statusText: some View {
        let showPercentage = model.state.preferences.popoverShowPercentage
        return Text(model.statusTitle)
            .dsFont(size: showPercentage ? DS.Font.captionSize : DS.Font.cardHeadlineSize,
                    weight: showPercentage ? .medium : .semibold)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(model.statusAccessibilityTitle)
    }
}

struct PopoverView: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var colorScheme
    @State private var holdProgress = false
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
            Rectangle()
                .fill(DS.hairline(dark: colorScheme == .dark))
                .frame(height: 1)
                .accessibilityHidden(true)
            // A current reading is implied by the header itself; the freshness line appears only
            // when there is something to say (delayed, unavailable, failed or offering Retry).
            if readoutNeedsAttention {
                BatteryReadoutLine(model: model)
                    .padding(.horizontal, DS.Space.s)
                    .padding(.vertical, DS.Inset.rowVertical)
                    .background(DS.insetFill(dark: colorScheme == .dark), in: RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous))
                    .padding(.horizontal, PopoverLayout.horizontalPadding)
                    .padding(.vertical, DS.Space.xs)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: PopoverLayout.sectionSpacing) {
                    HelperMissingBanner(model: model, compact: true)
                    NoticeBanners(model: model)
                    ActiveModesStrip(model: model)
                    ChargeWidget(model: model, compact: true)
                    ForEach(list, id: \.self) { id in
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            if editing && widgetOrder.contains(id) {
                                WidgetEditRow(id: id, title: PopoverCatalog.title(id), order: widgetOrder,
                                              move: { model.movePopoverWidget($0, relativeTo: $1) },
                                              remove: { model.customize { $0.popoverWidgets.removeAll { $0 == id } } })
                                .transition(reduce ? .opacity : .move(edge: .top).combined(with: .opacity))
                            }
                            WidgetDashboard.widget(id, model: model)
                            if editing && id == "specs" {
                                SpecificationRowsEditor(model: model)
                                    .transition(reduce ? .opacity : .move(edge: .top).combined(with: .opacity))
                            }
                            if editing && id == "powerMode" {
                                Picker(AppText.Common.style, selection: model.preference(\.compactPowerMode)) { Text(AppText.Common.full).tag(false); Text(AppText.Common.compact).tag(true) }.pickerStyle(.segmented).font(.caption)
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
                .padding(.horizontal, PopoverLayout.horizontalPadding).padding(.bottom, DS.Space.s)
                .environment(\.cardDensity, .compact)
                .animation(reduce ? nil : Motion.tab, value: editing)
                .animation(reduce ? nil : Motion.tab, value: list)
            }
            // Press and hold the bottom edge to enter edit mode.
            ZStack {
                Rectangle().fill(Color.primary.opacity(holdProgress ? 0.12 : 0.001))
                Capsule()
                    .fill(holdProgress ? model.accentColor : Color.secondary.opacity(0.35))
                    .frame(width: holdProgress ? 60 : 36, height: 4)
                    .animation(reduce ? nil : Motion.handle, value: holdProgress)
            }
            .frame(height: DS.Space.m).contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.6, perform: { Motion.run(reduce) { model.popoverEditing = true } }, onPressingChanged: { holdProgress = $0 })
            .help(AppText.Popover.holdToEdit)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(AppText.Popover.edit)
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
                }
                .controlSize(.small)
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

/// The shared readout-freshness line. The model invalidates visible SwiftUI through
/// readoutRevision whenever a read starts or finishes, and while the shared flight is pending
/// both this line and the menu tooltip describe the same "refreshing now" state.
struct BatteryReadoutLine: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        let now = model.now()
        let status = model.readoutStatus(now: now)
        let refreshing = model.readoutRefreshing
        let failed = model.readoutAttemptFailed
        let needsRetry = model.readoutNeedsRetry(now: now)
        let line = model.readoutLine(now: now)
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: failed ? BatteryReadoutStatus.unavailable.symbol : status.symbol)
                .dsFont(size: DS.Font.caption2Size)
                .foregroundStyle(failed ? .red : color(status))
                .accessibilityHidden(true)
            Text(line)
                .dsFont(size: DS.Font.caption2Size)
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
                .controlSize(.small)
                .fixedSize()
                .disabled(refreshing)
                .help(BatteryReadoutCopy.accessibilityHint(refreshing: refreshing))
                .accessibilityLabel(BatteryReadoutCopy.accessibilityLabel(refreshing: refreshing))
                .accessibilityHint(BatteryReadoutCopy.accessibilityHint(refreshing: refreshing))
                .accessibilityValue(refreshing ? AppText.Popover.readInProgress : failed ? AppText.Popover.latestRefreshFailed : status.title)
            }
        }
    }
    private func color(_ status: BatteryReadoutStatus) -> Color {
        switch status {
        case .current: return .secondary
        case .delayed: return .orange
        case .unavailable: return .red
        }
    }
}

/// Plain-words description of what ChargeGarden is doing right now.
struct StatusWidget: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotion) private var reduce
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
            VStack(alignment: .leading, spacing: 2) {
                Text(status.title).dsFont(size: DS.Font.compactCardTitleSize, weight: .semibold)
                Text(status.explanation).dsFont(size: DS.Font.captionSize).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(hue: model.stateHue)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(AppText.Popover.statusAccessibility(title: status.title, explanation: status.explanation))
    }
    @ViewBuilder private var regularBody: some View {
        let state = model.liveState
        let powerSource = model.powerSourceReadout
        let status = model.statusReadout
        let symbols = StatusIcon.symbol(for: state, powerSource: powerSource)
        let activePulse = model.uiVisible && !reduce && !powerSource.isNeutral && (state == .charging || model.care?.topUp == true || model.calibrationActive)
        CareCard(title: AppText.Popover.status, symbol: "leaf") {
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
                        Image(systemName: badge).font(.caption.bold()).padding(DS.Inset.badgeCompact).background(Circle().fill(.background))
                    }
                }.frame(width: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(status.title).font(.headline)
                    Text(status.explanation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(AppText.Popover.statusAccessibility(title: status.title, explanation: status.explanation))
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
