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

    /// Circular header buttons follow the same manual Dynamic Type scale as their glyphs. At the
    /// default size this is exactly `controlRowHeight`; at accessibility sizes both the hit target
    /// and visible circle grow instead of leaving a small fixed control beside enlarged text.
    static func scaledControlRowHeight(for typeSize: DynamicTypeSize) -> CGFloat {
        max(24, controlRowHeight * DS.Font.typeScale(typeSize))
    }

    /// Largest popover height used at accessibility text sizes. The cap is deliberately finite:
    /// scrolling remains part of the design for long widget lists, while ordinary compact content
    /// no longer has to fit the same 320 pt box as the default text size.
    static let accessibilityMaximumHeight: CGFloat = 560

    /// The default-size contract is exact and unchanged: 344x320, capped at 48% of the visible
    /// display height. Accessibility text sizes are allowed to grow proportionally with the app's
    /// measured type scale, up to 72% of the display and `accessibilityMaximumHeight`. Width never
    /// grows; narrow rows already reflow, and a wider popover would be a redesign rather than an
    /// accessibility accommodation.
    static func size(on visibleSize: CGSize, typeSize: DynamicTypeSize = .large) -> CGSize {
        let width = min(preferredSize.width, max(1, visibleSize.width - 24))
        guard typeSize.isAccessibilitySize else {
            return CGSize(width: width, height: min(preferredSize.height, max(1, floor(visibleSize.height * 0.48))))
        }
        let proportionalHeight = preferredSize.height * DS.Font.typeScale(typeSize)
        let desiredHeight = min(accessibilityMaximumHeight, proportionalHeight)
        let displayCap = max(1, floor(visibleSize.height * 0.72))
        return CGSize(width: width, height: min(desiredHeight, displayCap))
    }

    static func preferredEdge(isFlipped: Bool) -> NSRectEdge {
        isFlipped ? .maxY : .minY
    }
}

/// The popover renders at the size chosen for its display.
struct PopoverRoot: View {
    @ObservedObject var model: BatteryModel
    var size = PopoverLayout.preferredSize
    /// Real-popover-only display bounds. When present the root resolves its height from the actual
    /// Dynamic Type environment; offscreen deterministic snapshots that pass only `size` remain fixed.
    var visibleSize: CGSize? = nil
    var preferredSizeChange: ((CGSize) -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var resolvedSize: CGSize {
        guard let visibleSize else { return size }
        return PopoverLayout.size(on: visibleSize, typeSize: dynamicTypeSize)
    }

    var body: some View {
        PopoverView(model: model)
            .frame(width: resolvedSize.width, height: resolvedSize.height)
            .copyLanguageEnvironment()
            .onAppear { preferredSizeChange?(resolvedSize) }
            .onChange(of: dynamicTypeSize) { _, _ in preferredSizeChange?(resolvedSize) }
    }
}

/// The popover's always-visible header. Its percentage is the same shared readout the menu
/// bar shows: before the first successful sample it is an explicit placeholder, not the
/// zeroed default snapshot, while a real 0% still renders as "0%".
enum PopoverHeaderActionFocus: Hashable { case edit, done }

struct PopoverHeader: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var headerActionFocus: PopoverHeaderActionFocus?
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
        let controlSide = PopoverLayout.scaledControlRowHeight(for: dynamicTypeSize)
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
                            .contentTransition(.numericTextUnlessReduced(reduce))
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
                            .contentTransition(.numericTextUnlessReduced(reduce))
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
                    .frame(minHeight: controlSide)
                    .focused($headerActionFocus, equals: .done)
            } else {
                Button { Motion.run(reduce) { model.popoverEditing = true } } label: {
                    Image(systemName: "slider.horizontal.3")
                        .dsFont(size: DS.Font.popoverRowSize, weight: .semibold)
                        .frame(width: controlSide, height: controlSide)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                }
                .buttonStyle(SpringButtonStyle())
                .accessibilityLabel(AppText.Popover.edit)
                .help(AppText.Popover.edit)
                .focused($headerActionFocus, equals: .edit)
                Button { showMain() } label: {
                    Image(systemName: "gearshape")
                        .dsFont(size: DS.Font.popoverRowSize, weight: .semibold)
                        .frame(width: controlSide, height: controlSide)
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
        // Entering edit mode puts focus on the control that leaves it; leaving puts it back on
        // the edit control, so replacing one button with the other never drops keyboard focus.
        .onChange(of: editing) { _, _ in headerActionFocus = editing ? .done : .edit }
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
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
    @Environment(\.colorScheme) private var colorScheme
    @State private var holdProgress = false
    @FocusState private var editHandleFocused: Bool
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
        VStack(spacing: DS.Space.none) {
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
            FillingLayout {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: PopoverLayout.sectionSpacing) {
                        NoBatteryBanner(model: model, compact: true)
                        HelperMissingBanner(model: model, compact: true)
                        NoticeBanners(model: model)
                        ActiveModesStrip(model: model).equatable()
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
                                    ScaledChoiceChips(title: AppText.Common.style, selection: model.preference(\.compactPowerMode), options: [
                                        (title: AppText.Common.full, value: false),
                                        (title: AppText.Common.compact, value: true)
                                    ])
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
            }
            // Press and hold the bottom edge to enter edit mode. While editing is already active
            // the strip keeps the same visual footprint but is inert and outside the focus chain;
            // otherwise it was a keyboard stop whose Space/Return action did nothing.
            if !editing { editHandle } else { inactiveEditHandle }
        }
        .background(ThemedBackdrop())
        .preferredColorScheme(model.state.preferences.theme == "system" ? nil : model.state.preferences.theme == "light" ? .light : .dark)
        .readableAccentTint(model.accentColor)
        .environment(\.cardAccent, model.accentColor)
        .onKeyPress(keys: [.escape]) { _ in
            guard editing else { return .ignored }
            Motion.run(reduce) { model.popoverEditing = false }
            return .handled
        }
    }
    private var editHandle: some View {
        ZStack {
            Rectangle().fill(Color.primary.opacity(holdProgress ? 0.12 : 0.001))
            Capsule()
                .fill(holdProgress ? model.accentColor : Color.secondary.opacity(0.35))
                .frame(width: holdProgress ? 60 : 36, height: 4)
                .animation(reduce ? nil : Motion.handle, value: holdProgress)
        }
        .frame(height: DS.Space.m).contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.6, perform: { Motion.run(reduce) { model.popoverEditing = true } }, onPressingChanged: { holdProgress = $0 })
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                .strokeBorder(editHandleFocused ? model.accentColor : Color.clear, lineWidth: 1.5)
                .padding(.horizontal, DS.Space.xs)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .focusable()
        .focused($editHandleFocused)
        .onKeyPress(keys: [.space, .return]) { _ in
            Motion.run(reduce) { model.popoverEditing = true }
            return .handled
        }
        .help(AppText.Popover.holdToEdit)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(AppText.Popover.edit)
        .accessibilityHint(AppText.Popover.holdToEdit)
        .accessibilityAction { Motion.run(reduce) { model.popoverEditing = true } }
    }

    private var inactiveEditHandle: some View {
        ZStack {
            Rectangle().fill(Color.clear)
            Capsule()
                .fill(Color.secondary.opacity(0.35))
                .frame(width: 36, height: 4)
        }
        .frame(height: DS.Space.m)
        .accessibilityHidden(true)
    }

    func showMain() { DashboardWindowController.shared.show(model: model) }
}


extension BatteryModel {
    @discardableResult
    func movePopoverWidget(_ source: String, relativeTo target: String, placement: WidgetOrder.Placement = .before) -> Bool {
        guard let order = WidgetOrder.moving(source, relativeTo: target, in: state.preferences.popoverWidgets, placement: placement) else { return false }
        customize { $0.popoverWidgets = order }
        return true
    }
}
