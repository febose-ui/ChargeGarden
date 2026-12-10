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
    let id: String
    let title: String
    let order: [String]
    let move: (String, String) -> Void
    let remove: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        let dark = colorScheme == .dark
        let index = order.firstIndex(of: id)
        let previous = index.flatMap { $0 > 0 ? order[$0 - 1] : nil }
        let next = index.flatMap { $0 + 1 < order.count ? order[$0 + 1] : nil }
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.vertical, 3)
                .padding(.horizontal, 2)
                .contentShape(Rectangle())
                .draggable(id)
                .help("Drag to reorder")
                .accessibilityLabel("Drag to reorder \(title)")
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: DS.Space.s)
            editButton("chevron.up", label: "Move \(title) up", disabled: previous == nil) {
                if let previous { move(id, previous) }
            }
            editButton("chevron.down", label: "Move \(title) down", disabled: next == nil) {
                if let next { move(next, id) }
            }
            editButton("minus.circle", label: "Remove \(title)", disabled: false, action: remove)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(DS.insetFill(dark: dark), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.hairline(dark: dark), lineWidth: 1))
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : Motion.gentle, value: hovered)
        .opacity(hovered ? 1 : 0.92)
    }
    private func editButton(_ symbol: String, label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 18, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(disabled)
        .accessibilityLabel(label)
        .help(label)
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
                .controlSize(.small)
                if editing {
                    Button("Done") { toggleEditing() }
                        .buttonStyle(PillButtonStyle(color: model.accentColor, prominent: true))
                        .controlSize(.small)
                } else {
                    Button { toggleEditing() } label: { Label("Edit Layout", systemImage: "slider.horizontal.3") }
                        .controlSize(.small)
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
                    EmptyState(symbol: "plus", message: "Use Add Widget to choose what to show.")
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
        default: TelemetryGraph(model: model, history: model.telemetry, kind: id, endTime: model.now())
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
struct ChargeWidget: View {
    @ObservedObject var model: BatteryModel
    var compact = false
    /// The Dashboard's lead card: status, headline numbers and the charge controls in one place.
    var hero = false
    @State private var enteredLimit: String?
    @State private var commandError: String?
    @State private var confirmingDischarge = false
    @State private var dischargeTarget = 0
    @FocusState private var targetFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var levelReadout: ChargeLevelReadout { model.chargeLevelReadout }
    var body: some View {
        Group {
            if compact {
                compactControls
            } else if hero {
                heroControls
            } else {
                fullControls
            }
        }
        .onChange(of: model.chargeLimitTarget) { _, target in
            if parsedTarget == target { enteredLimit = nil }
        }
        .alert("Discharge to \(dischargeTarget)%?", isPresented: $confirmingDischarge) {
            Button("Cancel", role: .cancel) {}
            Button("Discharge") { runChargeAction(.discharge, target: dischargeTarget) }
        } message: { Text("The helper restores adapter power when the target is reached.") }
    }

    private var targetText: String { enteredLimit ?? String(model.chargeLimitTarget) }
    private var parsedTarget: Int? { ChargePolicy.typedTarget(targetText, in: model.chargeLimitRange) }
    private var canApply: Bool {
        guard model.canSetChargeLimit, let parsedTarget else { return false }
        return parsedTarget != model.chargeLimitTarget
    }
    private var sailingLower: Double? { model.activeSailingBand?.lowerBound }
    private var mode: BatteryVisualMode {
        BatteryVisualMode.resolve(state: model.liveState, topUp: model.care?.topUp == true, calibrating: model.calibrationActive)
    }

    private var compactControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            batteryBar
            HStack(spacing: 8) {
                limitSlider
                targetControls
            }
            actions
            modeNotes
        }
        .controlSize(.small)
        .padding(12)
        .cardSurface(hue: model.stateHue)
    }

    private var fullControls: some View {
        CareCard(title: "Charge Limit", symbol: "battery.75percent") {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) {
                    chargeSummary.frame(minWidth: 185, idealWidth: 205, alignment: .leading)
                    Divider().frame(height: 78)
                    fullTargetControls.frame(minWidth: 330)
                }
                VStack(alignment: .leading, spacing: 12) {
                    chargeSummary
                    fullTargetControls
                }
            }
            modeNotes
        }
    }

    private var heroControls: some View {
        let status = model.statusReadout
        return VStack(alignment: .leading, spacing: DS.Space.l) {
            HStack(alignment: .center, spacing: DS.Space.xl) {
                ChargeRing(model: model, size: 116, tint: model.stateHue)
                    .background {
                        Circle()
                            .fill(RadialGradient(colors: [model.stateHue.opacity(0.30), model.stateHue.opacity(0)], center: .center, startRadius: 30, endRadius: 92))
                            .frame(width: 184, height: 184)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                VStack(alignment: .leading, spacing: 6) {
                    ActiveModesStrip(model: model)
                    Text(status.title)
                        .font(.system(size: 24, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(status.explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .contain)
            DashboardStats(model: model)
            Divider().opacity(0.7)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DS.Space.xl) {
                    VStack(alignment: .leading, spacing: 10) {
                        HeroSectionLabel(title: "Charge limit")
                        HStack(spacing: 10) { limitSlider; targetControls }
                    }
                    .frame(minWidth: 300)
                    VStack(alignment: .leading, spacing: 10) {
                        HeroSectionLabel(title: "Presets")
                        ChargePresetBar(model: model, apply: applyLimit)
                    }
                    .frame(minWidth: 260)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HeroSectionLabel(title: "Charge limit")
                    HStack(spacing: 10) { limitSlider; targetControls }
                    ChargePresetBar(model: model, apply: applyLimit)
                }
            }
            actions
            modeNotes
        }
        .environment(\.cardHue, model.stateHue)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.xl - 2)
        .background { HeroBackdrop(hue: model.stateHue) }
        .cardSurface(hue: model.stateHue)
        .animation(reduceMotion ? nil : Motion.gentle, value: model.liveState)
    }

    private var chargeSummary: some View {
        HStack(spacing: 12) {
            ChargeRing(model: model)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.statusTitle)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let sailingLower {
                    Text("Sailing \(Int(sailingLower))–\(model.currentLimit)%")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var fullTargetControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                limitSlider
                targetControls
            }
            ChargePresetBar(model: model, apply: applyLimit)
            actions
        }
    }

    private var batteryBar: some View {
        AnimatedBatteryBar(
            percent: model.battery.percent,
            limit: Double(model.currentLimit),
            sailingLower: sailingLower,
            mode: mode,
            color: model.accentColor,
            animate: model.uiVisible,
            height: 24,
            compact: true,
            available: levelReadout.available,
            powerSourceKnown: !model.powerSourceReadout.isNeutral
        )
    }

    private var limitSlider: some View {
        let lower = Double(model.chargeLimitRange.lowerBound)
        let upper = Double(model.chargeLimitRange.upperBound)
        let value = Binding(
            get: { min(upper, max(lower, Double(parsedTarget ?? model.chargeLimitTarget))) },
            set: { value in
                enteredLimit = String(Int(value.rounded()))
                commandError = nil
            }
        )
        return Slider(value: value, in: lower...upper, onEditingChanged: { editing in
            if !editing { applyTypedLimit() }
        })
        .disabled(!model.canSetChargeLimit)
        .accessibilityLabel("Charge limit slider")
        .accessibilityValue("\(Int(value.wrappedValue)) percent")
    }

    private var targetControls: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                TextField("Target", text: Binding(
                    get: { targetText },
                    set: {
                        enteredLimit = $0
                        commandError = nil
                    }
                ))
                .textFieldStyle(.plain)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: 26)
                .accessibilityLabel("Charge limit percentage")
                .focused($targetFocused)
                .onSubmit(applyTypedLimit)
                Text("%")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(targetFieldBorder)
                    .allowsHitTesting(false)
            }
            .disabled(!model.canSetChargeLimit)
            Button("Apply", action: applyTypedLimit)
                .buttonStyle(PillButtonStyle(color: model.stateHue, prominent: true))
                .controlSize(.small)
                .disabled(!canApply)
        }
        .fixedSize()
    }

    private var targetFieldBorder: Color {
        if enteredLimit != nil && parsedTarget == nil { return .orange }
        return targetFocused ? model.accentColor : Color.primary.opacity(0.14)
    }

    private func applyTypedLimit() {
        guard canApply, let parsedTarget else { return }
        applyLimit(parsedTarget)
    }

    private func applyLimit(_ target: Int) {
        guard model.canSetChargeLimit, model.chargeLimitRange.contains(target) else { return }
        commandError = nil
        guard target != model.chargeLimitTarget else { enteredLimit = nil; return }
        enteredLimit = String(target)
        Task {
            commandError = await model.run(.init(action: .setLimit, target: target))
            if commandError == nil && enteredLimit == String(target) { enteredLimit = nil }
        }
    }

    private func runChargeAction(_ action: CareAction, target: Int = 80) {
        commandError = nil
        Task { commandError = await model.run(.init(action: action, target: target)) }
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Space.s) { chargeActions }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: DS.Space.s) { chargeActions }
        }
    }

    @ViewBuilder private var chargeActions: some View {
        let discharging = (model.care?.dischargeTarget ?? 0) > 0 || model.care?.ownsAdapter == true
        let toppingUp = model.care?.topUp == true
        Button { runChargeAction(toppingUp ? .resume : .topUp) } label: {
            Label(toppingUp ? "Cancel Top Up" : "Top Up", systemImage: toppingUp ? "xmark" : "bolt.fill")
        }
            .buttonStyle(PillButtonStyle(color: toppingUp ? Hue.settings : Hue.charge, prominent: !toppingUp))
            .disabled(!model.canChangeChargeModes || (!toppingUp && !model.battery.physicalAdapter))
            .help(toppingUp ? "Restore your regular charge limit" : "Charge to 100% once")
        if discharging {
            Button {
                commandError = nil
                Task { commandError = await model.changeCare(["action": "cancel", "automaticDischarge": false]) }
            } label: { Label("Stop Discharge", systemImage: "stop.fill") }
            .buttonStyle(PillButtonStyle(color: Hue.power, prominent: true))
            .disabled(!model.canChangeChargeModes)
        } else {
            if model.care?.automaticDischarge != true {
                Button {
                    guard let parsedTarget else { return }
                    dischargeTarget = parsedTarget
                    confirmingDischarge = true
                } label: { Label("Discharge…", systemImage: "arrow.down.circle.fill") }
                .buttonStyle(PillButtonStyle(color: Hue.power))
                .disabled(!model.canSetChargeLimit || !model.capabilities.adapterControl || !model.battery.physicalAdapter
                          || (parsedTarget ?? 100) >= model.battery.percent)
            }
            if !toppingUp {
                let paused = model.care?.paused == true
                Button { runChargeAction(paused ? .resume : .stopCharging) } label: {
                    Label(paused ? "Resume Charging" : "Stop Charging", systemImage: paused ? "play.fill" : "pause.fill")
                }
                    .buttonStyle(PillButtonStyle(color: paused ? Hue.charge : Hue.automation))
                    .disabled(!model.canChangeChargeModes || !model.directControl)
            }
        }
    }

    @ViewBuilder private var modeNotes: some View {
        if enteredLimit != nil && parsedTarget == nil {
            Text("Enter a whole number from \(model.chargeLimitRange.lowerBound) to \(model.chargeLimitRange.upperBound).")
                .font(.caption).foregroundStyle(.secondary)
        } else if let commandError {
            Label(commandError, systemImage: "exclamationmark.circle")
                .font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if enteredLimit == nil && !model.chargeLimitRange.contains(model.chargeLimitTarget) {
            Text("New charge limits must be 80% or higher.").font(.caption).foregroundStyle(.secondary)
        }
        if model.care?.topUp == true { Text("Your \(model.chargeLimitTarget)% limit returns when you unplug.").font(.caption).foregroundStyle(.secondary) }
        if model.careValues["systemOverride"] as? Bool == true { Label("macOS is running a battery calibration", systemImage: "apple.logo").font(.caption).foregroundStyle(.orange) }
    }
}
extension BatteryModel {
    /// The colour of what the battery is doing right now, used by the hero, popover header and
    /// sidebar: green charging, teal holding, amber plugged-in drain, blue on battery.
    var stateHue: Color {
        if !battery.available { return Hue.settings }
        // Not the calm "holding" teal when nothing is applying the limit.
        if limitEnforcement == .notEnforced { return Hue.settings }
        if calibrationActive { return Hue.cycles }
        if care?.heatHeld == true { return Hue.heat }
        if care?.topUp == true { return Hue.charge }
        if powerSourceReadout.isNeutral { return Hue.settings }
        switch liveState {
        case .charging: return Hue.charge
        case .holding: return Hue.adapter
        case .pluggedDischarging: return Hue.power
        case .onBattery: return Hue.time
        }
    }
}

/// The hero's colour field: a diagonal wash of the state colour with a soft glow behind the ring.
struct HeroBackdrop: View {
    var hue: Color
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .fill(LinearGradient(colors: [hue.opacity(dark ? 0.30 : 0.20), Hue.deep(hue).opacity(dark ? 0.10 : 0.05), .clear],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .fill(RadialGradient(colors: [hue.opacity(dark ? 0.45 : 0.32), hue.opacity(0)], center: .center, startRadius: 4, endRadius: 150))
                .frame(width: 300, height: 300)
                .offset(x: -70, y: -90)
                .blur(radius: 6)
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Small-caps label over a group of controls; VoiceOver reads the plain title. Its grey is
/// chosen against the surface it sits on (the card's tint, or the window) to reach 4.5:1.
struct HeroSectionLabel: View {
    var title: String
    var onWindow = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    var body: some View {
        let dark = colorScheme == .dark
        let background = onWindow ? Contrast.window(dark: dark) : Contrast.cardBackground(hue: cardHue, dark: dark)
        Text(title.uppercased()).font(DS.Font.sectionLabel).kerning(0.6)
            .foregroundStyle(Contrast.muted(on: background, dark: dark).color)
            .accessibilityLabel(title).accessibilityAddTraits(.isHeader)
    }
}
/// The hero's headline numbers. Every value comes from the same readouts the menu bar uses, so
/// an unknown value is a dash, never a zero, and a retained time estimate is not shown as live.
struct DashboardStats: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        let battery = model.battery
        let sailing = model.activeSailingBand.map { Int($0.lowerBound) }
        let time = model.systemTimeEstimateReadout().menuText
        let pluggedIn = battery.available && battery.sourceKnown && battery.plugged
        let timeValue = time != "—" ? time : (pluggedIn ? "On power" : "—")
        let timeDetail: String? = time != "—" ? nil : (pluggedIn ? "No time estimate" : nil)
        let health = model.metric("health")
        let cycles = model.metric("cycles")
        let mac = model.metric("system")
        let adapter = model.metric("adapterPower")
        let heat = model.care?.heatEnabled == true ? "Heat limit \(model.temperatureText(model.care?.maxTemperature))" : nil
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 110), spacing: DS.Space.s), count: 5), spacing: DS.Space.s) {
            StatTile(label: "Limit", value: "\(model.currentLimit)%",
                     detail: model.limitEnforcement == .notEnforced ? "Not enforced" : sailing.map { "Sails from \($0)%" } ?? "Charging stops here",
                     symbol: "battery.75percent", color: Hue.charge)
            StatTile(label: "Time", value: timeValue, detail: timeDetail, symbol: "clock.fill", color: Hue.time)
            StatTile(label: "Health", value: health, detail: cycles == "—" ? nil : "\(cycles) cycles", symbol: "heart.fill", color: Hue.health)
            StatTile(label: "Temperature", value: model.metric("temperature"), detail: heat, symbol: "thermometer.medium", color: Hue.heat)
            StatTile(label: "Mac power", value: mac, detail: adapter == "—" ? nil : "Adapter \(adapter)", symbol: "bolt.fill", color: Hue.power)
        }
    }
}
extension BatteryModel {
    /// Presentation-only health rows from the last successful snapshot. A later failed refresh
    /// keeps those values and changes only the note to "Last known"; a valid level-only sample
    /// leaves each missing health field unavailable instead of showing its 0/"Unknown" default.
    var healthReadout: BatteryHealthReadout {
        BatteryHealthReadout(snapshot: battery, lastFullCharge: metric("lastFull"),
                             lastKnown: battery.available && readoutAttemptFailed)
    }
}
struct SpecificationsWidget: View {
    @ObservedObject var model: BatteryModel
    var type: String
    var healthReadout: BatteryHealthReadout { model.healthReadout }
    var fields: [(String, String)] {
        switch type {
        case "health": return healthReadout.fields
        case "adapter":
            // While unplugged the live adapter readings are not measurements — don't show 0.00 A /
            // 0 W as if they were. Keep cached identity, mark live values as unavailable.
            let available = model.battery.available
            let plugged = available && model.battery.plugged
            return [("Name", model.battery.adapterName), ("Manufacturer", model.battery.adapterManufacturer), ("Adapter Firmware", model.battery.adapterFirmware ?? "Unavailable"),
                    ("Current", plugged ? model.metric("adapterCurrent") : "—"), ("Voltage", plugged ? model.metric("adapterVoltage") : "—"), ("Power", plugged ? model.metric("adapterPower") : "—"),
                    ("Rated Power", model.battery.adapterMaxWatts > 0 ? String(format: "%.0f W", model.battery.adapterMaxWatts) : "—")]
        default: return model.state.preferences.specificationFields.map { key in (MenuMetric.catalog.first(where: { $0.id == key })?.title ?? key.capitalized, model.metric(key)) }
        }
    }
    var healthNote: String? { type == "health" ? healthReadout.note : nil }
    var adapterNote: String? {
        guard type == "adapter" else { return nil }
        if !model.battery.available { return "Power source not yet read — adapter readings will appear after the first battery reading." }
        if model.readoutAttemptFailed { return "Last known adapter readings — the latest refresh failed." }
        if !model.battery.plugged { return "Unplugged — connect a charger to see live adapter readings." }
        return nil
    }
    var cardNote: String? { healthNote ?? adapterNote }
    var body: some View {
        CareCard(title: type == "health" ? "Battery Health" : type == "adapter" ? "Power Adapter Specs" : "Battery Specs", symbol: type == "health" ? "heart" : type == "adapter" ? "powerplug" : "bolt") {
            SpecRows(rows: fields)
            if let note = cardNote { Text(note).font(.caption2).foregroundStyle(.secondary) }
        }
    }
}
/// Headline state above a telemetry chart. Health and cycles can be absent from an otherwise
/// valid sample, so their headline may describe the latest measured value inside the visible
/// window instead of the latest point. A missing value never becomes zero, and no sample outside
/// the selected window is consulted.
struct TelemetryGraphHeadline: Equatable {
    var value: Double?
    var measuredAt: Date?
    var lastKnown: Bool
    static let noMeasurement = TelemetryGraphHeadline(value: nil, measuredAt: nil, lastKnown: false)
}
/// One raw read of the selected window plus the recording gaps found before thinning. The
/// sampler and the chart note both consume this, so a render locates the window once instead
/// of scanning history separately for each output.
struct TelemetryGraphWindow {
    var points: ArraySlice<TelemetryPoint>
    var gapStarts: [Int]
}
/// A single quiet line explaining why a Health/Cycles chart is not continuous. Counts are
/// aggregated from the raw selected window; the note never enumerates individual gaps and
/// never guesses a cause such as sleep or a hardware fault.
struct TelemetryChartNote: Equatable {
    var text: String
    var accessibilityText: String
}
struct TelemetryGraph: View {
    @ObservedObject var model: BatteryModel
    @ObservedObject var history: TelemetryHistory
    var kind: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    /// Fixed end of the selected window. The view is recreated on each render, so the default is
    /// the render time; checks inject a fake-clock value so sampling, domain and headline all use
    /// the same instant instead of reading the wall clock at different moments.
    var endTime: Date = Date()
    /// Opt-in sample inspection. Production leaves this nil, so a chart renders exactly as it did
    /// before inspection existed. Checks inject a starting selection to exercise a window or
    /// metric transition without a pointer or a click.
    @State private var inspection: ChartInspectionSelection?
    /// The exact raw target under the pointer while inspection is active. nil when the pointer is
    /// away; the committed selection then decides the readout.
    @State private var pointerTarget: ChartInspectionTarget?
    /// Keyboard focus for this chart only. Arrow keys and Escape act on the focused chart, so
    /// several inspected charts on one page never respond to the same key press.
    @FocusState private var chartFocused: Bool
    /// `pointerTarget` is a check/snapshot seam like `inspection`: it renders what the pointer
    /// would show (for example a gap) without synthesizing hover events.
    init(model: BatteryModel, history: TelemetryHistory, kind: String, endTime: Date = Date(),
         inspection: ChartInspectionSelection? = nil, pointerTarget: ChartInspectionTarget? = nil) {
        _model = ObservedObject(wrappedValue: model)
        _history = ObservedObject(wrappedValue: history)
        self.kind = kind
        self.endTime = endTime
        _inspection = State(initialValue: inspection)
        _pointerTarget = State(initialValue: pointerTarget)
    }
    var definition: WidgetDefinition { WidgetDefinition.all.first(where: { $0.id == kind }) ?? WidgetDefinition.all.first(where: { $0.id == "levelGraph" })! }
    /// Ceiling for plotted points. Health/Cycles add absence markers on top of measured samples,
    /// so the bounded sampler spends this budget across measured runs and the gaps between them.
    static let chartPointBudget = 240
    /// The selected interval shared by sampling and, for Health/Cycles, the x-axis. Pinning the
    /// axis to this window keeps a long unknown tail visible instead of letting the marks shrink
    /// the axis to the measured samples.
    var selectedDomain: ClosedRange<Date> {
        let end = endTime
        return end.addingTimeInterval(-Double(model.state.preferences.graphMinutes) * 60)...end
    }
    /// Only the two metrics that can be absent opt into the fixed domain. Level, temperature and
    /// power keep their existing auto-scaled charts.
    var chartDomain: ClosedRange<Date>? { Self.breaksOnMissing(kind) ? selectedDomain : nil }
    /// The raw selected window and its recording gaps, read once per render. `points(in:)` and
    /// `chartNote` consume the same value so neither repeats the history lookup or slice.
    var selectedWindow: TelemetryGraphWindow {
        let domain = selectedDomain
        let all = history.points
        let start = history.firstIndex(atOrAfter: domain.lowerBound)
        let window = all[start...].prefix { $0.time <= domain.upperBound }
        let gapStarts = Self.breaksAtRecordingGaps(kind) ? Self.gapStartIndices(in: window) : []
        return TelemetryGraphWindow(points: window, gapStarts: gapStarts)
    }
    /// The committed selection revalidated against one raw window. Split out so a window or
    /// metric transition can be checked without a hosted view: a different metric, or a window
    /// that no longer contains the exact sample, deactivates inspection.
    static func activeSelection(_ selection: ChartInspectionSelection?, kind: String,
                                window: ArraySlice<TelemetryPoint>) -> ChartInspectionSelection? {
        guard let selection, selection.metric == kind,
              ChartInspection.sampleIndex(in: window, at: selection.time, occurrence: selection.occurrence) != nil else { return nil }
        return selection
    }
    /// Readout for one exact target. A sample that omitted the metric keeps its own timestamp and
    /// says so; no earlier measured value is substituted. A known no-sample gap carries no value.
    /// `occurrence` selects among samples stored at the same time; a pointer target uses 0.
    static func inspectionReadout(kind: String, target: ChartInspectionTarget,
                                  window: ArraySlice<TelemetryPoint>, occurrence: Int = 0,
                                  value: (TelemetryPoint) -> Double?) -> ChartInspectionReadout? {
        switch target {
        case .none:
            return nil
        case .gap(let start, let end):
            return ChartInspectionReadout(time: nil, ordinal: nil, count: window.count,
                                          content: .gap(start: start, end: end))
        case .beyondSamples(let edge, let after):
            return ChartInspectionReadout(time: nil, ordinal: nil, count: window.count,
                                          content: .noNearbySample(edge: edge, after: after))
        case .sample(let time):
            guard let index = ChartInspection.sampleIndex(in: window, at: time, occurrence: occurrence) else { return nil }
            let point = window[index]
            let content: ChartInspectionReadout.Content = value(point).map { .measured($0) }
                ?? .notReported(field: ChartInspection.fieldName(kind))
            let second = ChartInspection.sameSecond(of: index, in: window)
            return ChartInspectionReadout(time: time, ordinal: index - window.startIndex + 1,
                                          count: window.count, content: content,
                                          sameSecondPosition: second.position, sameSecondCount: second.count)
        }
    }
    static func inspectionMarker(target: ChartInspectionTarget, window: ArraySlice<TelemetryPoint>, occurrence: Int = 0,
                                 value: (TelemetryPoint) -> Double?) -> ChartInspectionMarker? {
        guard case .sample(let time) = target,
              let index = ChartInspection.sampleIndex(in: window, at: time, occurrence: occurrence) else { return nil }
        return ChartInspectionMarker(time: time, value: value(window[index]))
    }
    /// The no-sample interval to shade: a recording gap between its two real samples, or the
    /// open stretch before the oldest / after the newest sample. A sample target shades nothing.
    static func inspectionSpan(target: ChartInspectionTarget) -> ChartInspectionSpan? {
        switch target {
        case .gap(let start, let end): return ChartInspectionSpan(start: start, end: end)
        case .beyondSamples(let edge, let after): return after ? ChartInspectionSpan(start: edge, end: nil) : ChartInspectionSpan(start: nil, end: edge)
        case .sample, .none: return nil
        }
    }
    var activeInspection: ChartInspectionSelection? {
        Self.activeSelection(inspection, kind: kind, window: selectedWindow.points)
    }
    var isInspecting: Bool { activeInspection != nil }
    var inspectionReadout: ChartInspectionReadout? {
        guard let activeInspection else { return nil }
        return Self.inspectionReadout(kind: kind, target: .sample(time: activeInspection.time),
                                      window: selectedWindow.points, occurrence: activeInspection.occurrence, value: value)
    }
    var inspectionMarker: ChartInspectionMarker? {
        guard let activeInspection else { return nil }
        return Self.inspectionMarker(target: .sample(time: activeInspection.time),
                                     window: selectedWindow.points, occurrence: activeInspection.occurrence, value: value)
    }
    func beginInspection() {
        let window = selectedWindow.points
        guard !window.isEmpty else { return }
        inspection = ChartInspection.selection(at: window.endIndex - 1, in: window, metric: kind)
        pointerTarget = nil
    }
    func endInspection() {
        inspection = nil
        pointerTarget = nil
    }
    func stepInspection(_ direction: Int) {
        _ = handleInspectionKey(direction < 0 ? .previous : .next)
    }
    /// Applies a key to this chart's selection. Returns whether the key was consumed.
    func handleInspectionKey(_ key: ChartInspectionKey) -> Bool {
        let result = ChartInspection.handle(key, selection: inspection, metric: kind, window: selectedWindow.points)
        if result.selection != inspection { inspection = result.selection }
        if result.handled { pointerTarget = nil }
        return result.handled
    }
    /// The one battery-only estimate shown under the power graph. It uses the same snapshot and
    /// end time as the card, so a current rate cannot be paired with a stale percentage. The
    /// shared readout decides whether that sample is fresh or retained; no second timeout is
    /// applied here.
    var runtimeEstimate: BatteryRuntimeEstimate {
        history.runtimeEstimate(snapshot: model.battery, averagingMinutes: model.state.preferences.remainingAverageMinutes, now: endTime)
    }
    /// Freshness-aware presentation of the same estimate. A current value from a retained sample
    /// is labelled last known with its accepted sample time; an average is labelled historical.
    var runtimeEstimateReadout: BatteryRuntimeEstimateReadout {
        BatteryRuntimeEstimateReadout(estimate: runtimeEstimate, status: model.readoutStatus(now: endTime),
                                      lastSuccessfulAt: model.readout.lastSuccessfulAt, lastAttemptAt: model.readout.lastAttemptAt,
                                      attemptFailed: model.readoutAttemptFailed)
    }
    var runtimeEstimateText: String { runtimeEstimateReadout.text }
    /// The OS's own directional estimate, presented through the shared readout at the same clock
    /// as the chart. It is not the battery-only estimate above and never falls back to it.
    var systemTimeEstimateText: String { model.systemTimeEstimateReadout(now: endTime).text }
    /// A raw interval this many times the writer's slowest cadence is a recording gap. Three
    /// missed one-minute samples tolerate timer jitter and a single late refresh while still
    /// catching a short sleep or a stopped sampler. Chart downsampling happens later, so its
    /// wider sampled intervals must never be mistaken for gaps.
    static let samplingGapInterval: TimeInterval = TelemetryHistory.storedSampleSpacing * 3
    /// Absolute history indices whose raw predecessor is more than `samplingGapInterval` earlier.
    /// Computed on the unthinned window so smooth history stays smooth after the stride.
    static func gapStartIndices(in window: ArraySlice<TelemetryPoint>, maximumInterval: TimeInterval = samplingGapInterval) -> [Int] {
        guard window.count > 1 else { return [] }
        var starts: [Int] = []
        var previous = window[window.startIndex]
        for index in window.indices.dropFirst() {
            let point = window[index]
            if point.time.timeIntervalSince(previous.time) > maximumInterval { starts.append(index) }
            previous = point
        }
        return starts
    }
    /// Points in the visible window, thinned to the chart budget so each chart stays cheap to lay out.
    var points: [TelemetryPoint] { points(in: selectedWindow) }
    func points(in selected: TelemetryGraphWindow) -> [TelemetryPoint] {
        let window = selected.points
        let gapStarts = selected.gapStarts
        let breaks = Self.breaksOnMissing(kind)
        guard window.count > Self.chartPointBudget else {
            guard Self.breaksAtRecordingGaps(kind), !gapStarts.isEmpty else { return Array(window) }
            var flagged = Array(window)
            for index in gapStarts { flagged[index - window.startIndex].breakBefore = true }
            return flagged
        }
        let stride = (window.count + Self.chartPointBudget - 1) / Self.chartPointBudget
        // Anchor samples to absolute indices so that one point leaving the window does not shift
        // every sampled point (which would force a full chart re-layout).
        let first = (window.startIndex + stride - 1) / stride * stride
        guard breaks else {
            guard !gapStarts.isEmpty else {
                var sampled = Swift.stride(from: first, to: window.endIndex, by: stride).map { window[$0] }
                if let last = window.last, sampled.last?.time != last.time { sampled.append(last) }
                return sampled
            }
            return Self.strideWithGaps(window: window, first: first, stride: stride, gapStarts: gapStarts)
        }
        // Health/Cycles: mark every raw point the honest chart needs, count the union, and only
        // then emit it in window order. Building and sorting the whole extra set first (and
        // discarding it when it exceeded the budget) made alternating history an O(n log n)
        // sort on every render; the union is O(n) and allocates one flag per raw point.
        var wanted = [Bool](repeating: false, count: window.count)
        var wantedCount = 0
        func want(_ offset: Int) {
            if !wanted[offset] { wanted[offset] = true; wantedCount += 1 }
        }
        for index in Swift.stride(from: first, to: window.endIndex, by: stride) { want(index - window.startIndex) }
        if window.last != nil { want(window.count - 1) }
        // Thinning can otherwise skip the partial sample that separates two measured segments,
        // drawing a line across a real gap. Keep one absent sample per contiguous gap; absence
        // itself plots nothing, it only splits the line.
        var inGap = false
        var latestMeasured = -1
        for offset in 0..<window.count {
            if value(window[window.startIndex + offset]) == nil {
                if !inGap { want(offset) }
                inGap = true
            } else {
                inGap = false
                latestMeasured = offset
            }
        }
        // Keep the latest measured sample even when the stride skipped it: the headline must
        // name the same measured value the visible window actually contains.
        if latestMeasured >= 0 { want(latestMeasured) }
        // Keep both raw sides of every recording gap. The flagged first sample after the gap
        // ends the previous line at the exact last real sample before it, even when the stride
        // skipped one of the two.
        for index in gapStarts {
            want(index - 1 - window.startIndex)
            want(index - window.startIndex)
        }
        let gapOffsets = Set(gapStarts.map { $0 - window.startIndex })
        // Alternating measured/level-only history creates one gap per measured sample. The
        // honest set then exceeds the chart budget, so keep a bounded subset of measured runs
        // with one absent marker per kept boundary.
        guard wantedCount <= Self.chartPointBudget else {
            return Self.boundedBreakPoints(window: window, value: value, gapOffsets: gapOffsets)
        }
        // History is strictly time-ordered (the binary searches already rely on it), so the
        // union of offsets is exactly the deduplicated set the old sort produced.
        var out: [TelemetryPoint] = []
        out.reserveCapacity(wantedCount)
        for offset in 0..<window.count where wanted[offset] {
            var point = window[window.startIndex + offset]
            if gapOffsets.contains(offset) { point.breakBefore = true }
            if let last = out.last, last.time == point.time {
                if point.breakBefore { out[out.count - 1].breakBefore = true }
                continue
            }
            out.append(point)
        }
        return out
    }
    /// Level history thinned to the budget without bridging a recording gap. When both raw sides
    /// of every gap fit in the budget they are kept, so each line ends at the exact last sample
    /// before the gap. Otherwise only the stride is kept and the first kept sample after any gap
    /// is flagged, so the line still stops (at the last kept sample before it) instead of drawing
    /// readings that were never taken. O(n) in the window; never sorts.
    static func strideWithGaps(window: ArraySlice<TelemetryPoint>, first: Int, stride: Int, gapStarts: [Int]) -> [TelemetryPoint] {
        let base = window.startIndex
        var wanted = [Bool](repeating: false, count: window.count)
        var wantedCount = 0
        func want(_ offset: Int) { if offset >= 0, offset < wanted.count, !wanted[offset] { wanted[offset] = true; wantedCount += 1 } }
        for index in Swift.stride(from: first, to: window.endIndex, by: stride) { want(index - base) }
        want(window.count - 1)
        let strideOnly = wanted
        var isGapStart = [Bool](repeating: false, count: window.count)
        for index in gapStarts { isGapStart[index - base] = true; want(index - 1 - base); want(index - base) }
        let keep = wantedCount <= chartPointBudget + 1 ? wanted : strideOnly
        var out: [TelemetryPoint] = []
        out.reserveCapacity(min(window.count, chartPointBudget + 2))
        var gapSinceLastKept = false
        for offset in 0..<window.count {
            if isGapStart[offset] { gapSinceLastKept = true }
            guard keep[offset] else { continue }
            var point = window[base + offset]
            if gapSinceLastKept && !out.isEmpty { point.breakBefore = true }
            gapSinceLastKept = false
            if let last = out.last, last.time == point.time {
                if point.breakBefore { out[out.count - 1].breakBefore = true }
                continue
            }
            out.append(point)
        }
        return out
    }
    /// Bounded Health/Cycles sampler used when the honest gap markers no longer fit the chart
    /// budget. It keeps a subset of measured runs, samples each kept run evenly (including its
    /// newest sample), and inserts one absent marker between kept runs. A run that begins after
    /// a raw recording gap keeps both endpoints so the break stays exact. The marker is a real
    /// history point, so no line bridges an unknown gap; the newest measured sample and the
    /// newest window sample are always retained, and a real zero remains a measured value.
    static func boundedBreakPoints(window: ArraySlice<TelemetryPoint>, value: (TelemetryPoint) -> Double?, gapOffsets: Set<Int> = []) -> [TelemetryPoint] {
        let base = window.startIndex
        let count = window.count
        var runs: [Range<Int>] = []
        var runStart: Int?
        var missingCount = 0
        for offset in 0..<count {
            let point = window[base + offset]
            // A raw recording gap starts a new run even though both samples carry a value.
            let startsAfterGap = offset > 0 && gapOffsets.contains(offset)
            if value(point) != nil {
                if startsAfterGap, let start = runStart { runs.append(start..<offset); runStart = nil }
                if runStart == nil { runStart = offset }
            } else {
                missingCount += 1
                if let start = runStart { runs.append(start..<offset); runStart = nil }
            }
        }
        if let start = runStart { runs.append(start..<count) }
        guard !runs.isEmpty else { return [] }
        let measuredCount = count - missingCount
        let trailingAbsent = value(window[base + count - 1]) == nil
        // If every measured point plus one marker per gap already fits, keep all of them.
        if measuredCount + runs.count - 1 + (trailingAbsent ? 1 : 0) <= Self.chartPointBudget {
            var out: [TelemetryPoint] = []
            out.reserveCapacity(measuredCount + runs.count)
            for (index, run) in runs.enumerated() {
                for offset in run {
                    var point = window[base + offset]
                    if offset == run.lowerBound && index > 0 { point.breakBefore = true }
                    out.append(point)
                }
                if index < runs.count - 1 {
                    let separator = run.upperBound
                    if separator < count, value(window[base + separator]) == nil { out.append(window[base + separator]) }
                }
            }
            if trailingAbsent { out.append(window[base + count - 1]) }
            return out
        }
        // Each kept run costs at least one measured point plus one marker, except the last run.
        // A run starting after a recording gap also keeps its first point, so the line begins at
        // the exact sample that follows the unknown interval.
        let trailingReserve = trailingAbsent ? 1 : 0
        var keep = max(1, min(runs.count, (Self.chartPointBudget - trailingReserve + 1) / 2))
        while keep > 0 {
            var kept: [Int] = []
            kept.reserveCapacity(keep)
            for slot in 0..<keep {
                kept.append(keep == 1 ? runs.count - 1 : (slot * (runs.count - 1) + (keep - 1) / 2) / (keep - 1))
            }
            var allocations = [Int](repeating: 1, count: kept.count)
            for index in kept.indices where runs[kept[index]].count > 1 && gapOffsets.contains(runs[kept[index]].lowerBound) {
                allocations[index] = 2
            }
            var separators = 0
            for index in kept.indices.dropLast() {
                let separator = runs[kept[index]].upperBound
                if separator < count, value(window[base + separator]) == nil { separators += 1 }
            }
            var remaining = Self.chartPointBudget - trailingReserve - allocations.reduce(0, +) - separators
            guard remaining >= 0 else { keep -= 1; continue }
            while remaining > 0 {
                var best = -1
                var bestScore = 0.0
                for index in kept.indices {
                    let length = runs[kept[index]].count
                    guard allocations[index] < length else { continue }
                    let score = Double(length) / Double(allocations[index])
                    if score > bestScore { bestScore = score; best = index }
                }
                guard best >= 0 else { break }
                allocations[best] += 1
                remaining -= 1
            }
            var out: [TelemetryPoint] = []
            out.reserveCapacity(Self.chartPointBudget)
            for index in kept.indices {
                let run = runs[kept[index]]
                let allocation = allocations[index]
                for slot in 0..<allocation {
                    let offset = allocation == 1 ? run.upperBound - 1 : run.lowerBound + slot * (run.count - 1) / (allocation - 1)
                    var point = window[base + offset]
                    if slot == 0 && index > 0 { point.breakBefore = true }
                    out.append(point)
                }
                if index < kept.count - 1 {
                    let separator = run.upperBound
                    if separator < count, value(window[base + separator]) == nil { out.append(window[base + separator]) }
                }
            }
            if trailingAbsent { out.append(window[base + count - 1]) }
            return out
        }
        return []
    }
    func value(_ p: TelemetryPoint) -> Double? { switch kind { case "levelGraph": return p.percent; case "temperatureGraph": return p.temperature.map { model.state.preferences.temperatureFahrenheit ? $0 * 1.8 + 32 : $0 }; case "healthGraph": return p.health; case "cyclesGraph": return p.cycles.map(Double.init); default: return p.consumptionWatts } }
    /// Health and cycles are only known when the snapshot reported the field. Other metrics keep
    /// their existing single-series behavior.
    /// Each graph keeps its metric's colour on every surface.
    static func hue(_ kind: String) -> Color {
        switch kind {
        case "levelGraph": return Hue.charge
        case "temperatureGraph": return Hue.heat
        case "healthGraph": return Hue.health
        case "cyclesGraph": return Hue.cycles
        default: return Hue.power
        }
    }
    static func breaksOnMissing(_ kind: String) -> Bool { kind == "healthGraph" || kind == "cyclesGraph" }
    /// Charts whose line stops at a recording gap (no samples at all) instead of drawing a
    /// straight line through readings that were never taken. Level always has a value, so it
    /// splits only at recording gaps; Health and Cycles also split where a value is missing.
    static func breaksAtRecordingGaps(_ kind: String) -> Bool { breaksOnMissing(kind) || kind == "levelGraph" }
    /// Split health/cycle history at absence so the chart shows a real gap. No point is invented
    /// for the missing sample and no line is drawn across it; measured points on either side stay.
    static func plotSegments(kind: String, points: [TelemetryPoint], value: (TelemetryPoint) -> Double?) -> [[ChartSample]] {
        guard breaksOnMissing(kind) else {
            guard breaksAtRecordingGaps(kind) else {
                let samples = points.compactMap { point in value(point).map { ChartSample(time: point.time, value: $0) } }
                return samples.isEmpty ? [] : [samples]
            }
            var segments: [[ChartSample]] = []
            var current: [ChartSample] = []
            for point in points {
                if point.breakBefore, !current.isEmpty { segments.append(current); current = [] }
                if let value = value(point) { current.append(ChartSample(time: point.time, value: value)) }
            }
            if !current.isEmpty { segments.append(current) }
            return segments
        }
        var segments: [[ChartSample]] = []
        var current: [ChartSample] = []
        for point in points {
            // A recording gap is carried as a flag on the first real sample after it, so the
            // previous line ends at the last real sample before the unknown interval.
            if point.breakBefore, !current.isEmpty {
                segments.append(current); current = []
            }
            if let value = value(point) {
                current.append(ChartSample(time: point.time, value: value))
            } else if !current.isEmpty {
                segments.append(current); current = []
            }
        }
        if !current.isEmpty { segments.append(current) }
        return segments
    }
    /// One quiet line explaining why a Health/Cycles chart is not continuous, derived from the
    /// raw selected window before thinning. It counts two independent causes: a recording gap
    /// between raw samples (no samples at all) and a contiguous stretch of snapshots that did
    /// not report the field. A real zero is measured, so it never counts as a stretch. Counts
    /// are aggregated and the note is nil when there is no break, no measured value, or the
    /// metric does not opt into absence handling; the headline keeps the only no-data wording.
    static func chartNote(kind: String, window: TelemetryGraphWindow, value: (TelemetryPoint) -> Double?) -> TelemetryChartNote? {
        guard breaksAtRecordingGaps(kind), !window.points.isEmpty else { return nil }
        let raw = window.points
        var measuredCount = 0
        var missingRuns = 0
        var inMissingRun = false
        for point in raw {
            if value(point) == nil {
                if !inMissingRun { missingRuns += 1 }
                inMissingRun = true
            } else {
                measuredCount += 1
                inMissingRun = false
            }
        }
        // A window with no measured value is the existing "No measured … in this window"
        // state, not a broken line; a full window with no gap needs no note either.
        guard measuredCount > 0 else { return nil }
        let gaps = window.gapStarts.count
        guard gaps > 0 || missingRuns > 0 else { return nil }
        let field = kind == "healthGraph" ? "Health" : kind == "cyclesGraph" ? "Cycles" : "Level"
        var visible: [String] = []
        if gaps > 0 { visible.append("\(gaps) \(gaps == 1 ? "gap" : "gaps") with no recorded samples") }
        if missingRuns > 0 { visible.append("\(missingRuns) \(missingRuns == 1 ? "stretch" : "stretches") where snapshots didn't report \(field)") }
        return TelemetryChartNote(
            text: "Chart gaps: " + visible.joined(separator: "; ") + ".",
            accessibilityText: "The chart has " + visible.joined(separator: " and ") + ".")
    }
    var chartNote: TelemetryChartNote? { Self.chartNote(kind: kind, window: selectedWindow, value: value) }
    var headline: TelemetryGraphHeadline { Self.headlineState(kind: kind, points: points, value: value) }
    /// The latest measured value in the visible points. Other metrics keep the existing behavior:
    /// only the latest point counts. Health and cycles fall back to the latest earlier measured
    /// point in the same window and mark it last known; nothing outside the window is used.
    static func headlineState(kind: String, points: [TelemetryPoint], value: (TelemetryPoint) -> Double?) -> TelemetryGraphHeadline {
        if let last = points.last, let latest = value(last) { return TelemetryGraphHeadline(value: latest, measuredAt: last.time, lastKnown: false) }
        guard breaksOnMissing(kind), let measured = points.last(where: { value($0) != nil }), let measuredValue = value(measured) else { return .noMeasurement }
        return TelemetryGraphHeadline(value: measuredValue, measuredAt: measured.time, lastKnown: true)
    }
    func valueText(_ value: Double) -> String {
        String(format: kind == "temperatureGraph" || kind == "powerGraph" ? "%.1f " : "%.0f ", value) + unit
    }
    func headlineValueText(_ headline: TelemetryGraphHeadline) -> String? {
        headline.value.map(valueText)
    }
    /// Inspection copy. A measured sample shows its value; a sample that omitted the metric names
    /// the field instead of borrowing an earlier value; a gap never shows a value at all.
    func inspectionValueText(_ readout: ChartInspectionReadout) -> String {
        switch readout.content {
        case .measured(let value): return valueText(value)
        case .notReported(let field): return "Did not report \(field)"
        case .gap: return "No sample recorded"
        case .noNearbySample: return "No nearby sample"
        }
    }
    func inspectionDetailText(_ readout: ChartInspectionReadout) -> String {
        switch readout.content {
        case .measured, .notReported:
            guard let time = readout.time else { return "" }
            let position = readout.ordinal.map { "sample \($0) of \(readout.count)" } ?? "raw sample"
            return inspectionStamp(time) + " · " + position + sameSecondSuffix(readout)
        case .gap(let start, let end):
            return inspectionStamp(start) + " – " + inspectionStamp(end) + " · no recorded samples"
        case .noNearbySample(let edge, let after):
            return (after ? "No samples after " : "No samples before ") + inspectionStamp(edge)
        }
    }
    /// Names this sample's place when the displayed second holds more than one sample.
    func sameSecondSuffix(_ readout: ChartInspectionReadout) -> String {
        readout.sameSecondCount > 1 ? " · \(readout.sameSecondPosition) of \(readout.sameSecondCount) in this second" : ""
    }
    func inspectionAccessibilityText(_ readout: ChartInspectionReadout) -> String {
        switch readout.content {
        case .measured(let value):
            return "Sample at " + inspectionAccessibilityStamp(readout.time) + " measured " + valueText(value) + "."
        case .notReported(let field):
            return "Sample at " + inspectionAccessibilityStamp(readout.time) + " did not report " + field + "."
        case .gap(let start, let end):
            return "No sample between " + inspectionAccessibilityStamp(start) + " and " + inspectionAccessibilityStamp(end) + "."
        case .noNearbySample(let edge, let after):
            return "No nearby sample. " + (after ? "No samples after " : "No samples before ") + inspectionAccessibilityStamp(edge) + "."
        }
    }
    /// The bar's state glyph mirrors the chart mark, so a real zero never looks like no reading.
    static func inspectionBarState(_ readout: ChartInspectionReadout) -> ChartInspectionBar.State {
        switch readout.content {
        case .measured: return .measured
        case .notReported: return .notReported
        case .gap, .noNearbySample: return .noSample
        }
    }
    /// Same-day samples keep the existing time-only convention; a sample from another day adds
    /// its date so an exact timestamp is never ambiguous across a 24-hour window.
    func inspectionStamp(_ time: Date) -> String {
        time.formatted(date: Calendar.current.isDate(time, inSameDayAs: endTime) ? .omitted : .abbreviated, time: .standard)
    }
    func inspectionAccessibilityStamp(_ time: Date?) -> String {
        guard let time else { return "an unknown time" }
        return time.formatted(date: .abbreviated, time: .standard)
    }
    func headlineDetailText(_ headline: TelemetryGraphHeadline) -> String? {
        guard headline.lastKnown, let measuredAt = headline.measuredAt else { return nil }
        return "Last known: " + measuredAt.formatted(date: .omitted, time: .standard)
    }
    func headlineEmptyText(_ headline: TelemetryGraphHeadline) -> String? {
        guard Self.breaksOnMissing(kind), headline.value == nil else { return nil }
        return kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"
    }
    var unit: String { kind == "temperatureGraph" ? (model.state.preferences.temperatureFahrenheit ? "°F" : "°C") : kind == "powerGraph" ? "W" : kind == "cyclesGraph" ? "Cycles" : "%" }
    var body: some View {
        let window = selectedWindow
        let points = self.points(in: window)
        let headline = Self.headlineState(kind: kind, points: points, value: value)
        let note = Self.chartNote(kind: kind, window: window, value: value)
        let selection = Self.activeSelection(inspection, kind: kind, window: window.points)
        let target: ChartInspectionTarget
        // A pointer target names the first sample at a time; the committed selection keeps its
        // own occurrence so a duplicate-timestamp sample stays the one the user stepped to.
        var occurrence = 0
        if let selection {
            if let pointerTarget, pointerTarget != .none { target = pointerTarget } else { target = .sample(time: selection.time); occurrence = selection.occurrence }
        } else { target = .none }
        let readout = Self.inspectionReadout(kind: kind, target: target, window: window.points, occurrence: occurrence, value: value)
        let marker = Self.inspectionMarker(target: target, window: window.points, occurrence: occurrence, value: value)
        let span = selection == nil ? nil : Self.inspectionSpan(target: target)
        let inspectedIndex = selection.flatMap { ChartInspection.sampleIndex(in: window.points, at: $0.time, occurrence: $0.occurrence) }
        let canPrevious = inspectedIndex.map { $0 > window.points.startIndex } ?? false
        let canNext = inspectedIndex.map { $0 + 1 < window.points.endIndex } ?? false
        return CareCard(title: definition.title, symbol: definition.symbol, hue: Self.hue(kind)) {
            if let value = headline.value {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: kind == "temperatureGraph" || kind == "powerGraph" ? "%.1f" : "%.0f", value))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(LinearGradient(colors: [Self.hue(kind), Hue.deep(Self.hue(kind))], startPoint: .top, endPoint: .bottom))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(unit)
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if let detail = headlineDetailText(headline) { Text(detail).font(.caption).foregroundStyle(.secondary) }
            let segments = Self.plotSegments(kind: kind, points: points, value: value)
            // The chart and its inspection row are one focus target. It stays in the hierarchy
            // whether or not inspection is active, so Escape or Done leaves focus on this chart
            // instead of dropping it when the bar is replaced by the Inspect button.
            // Same 13 pt spacing as CareCard's own stack, so the card's layout is unchanged.
            VStack(alignment: .leading, spacing: 13) {
                if segments.isEmpty {
                    // One empty figure per card: the same wording that used to sit above an
                    // empty plot now fills that space, and inspection of samples that did not
                    // report the metric stays available below it.
                    EmptyState(symbol: definition.symbol,
                               message: headlineEmptyText(headline) ?? "No readings in this time range")
                } else {
                    let band = kind == "levelGraph" ? model.activeSailingBand : nil
                    TelemetryChart(segments: segments, title: definition.title, color: Self.hue(kind), band: band,
                                   domain: chartDomain, plotsIsolatedPoints: true,
                                   inspected: marker, inspectedSpan: span, interactive: selection != nil,
                                   onPointerTime: { time in
                                       guard selection != nil else { return }
                                       pointerTarget = time.map { ChartInspection.target(in: window.points, at: $0) }
                                   }).equatable()
                }
                if let readout {
                    ChartInspectionBar(valueText: inspectionValueText(readout), detailText: inspectionDetailText(readout),
                                       accessibilityText: inspectionAccessibilityText(readout),
                                       canPrevious: canPrevious, canNext: canNext,
                                       onPrevious: { stepInspection(-1) }, onNext: { stepInspection(1) },
                                       onEnd: { endInspection(); chartFocused = true },
                                       state: Self.inspectionBarState(readout), accent: Self.hue(kind))
                } else {
                    inspectionAffordance(empty: window.points.isEmpty)
                }
            }
            .focusable(!window.points.isEmpty)
            .focused($chartFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .escape]) { press in
                let key: ChartInspectionKey = press.key == .escape ? .escape : press.key == .leftArrow ? .previous : .next
                return handleInspectionKey(key) ? .handled : .ignored
            }
            .accessibilityHint(window.points.isEmpty ? "" : "Left and Right Arrow step through recorded samples; Escape stops inspecting.")
            if let note {
                Text(note.text).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(note.accessibilityText)
            }
            if kind == "levelGraph" { Text(systemTimeEstimateText).font(.caption).foregroundStyle(.secondary) }
            if kind == "powerGraph" {
                Picker("Estimate", selection: model.preference(\.remainingAverageMinutes)) { Text("Current").tag(0); Text("Average · 15 m").tag(15); Text("Average · 1 h").tag(60) }.pickerStyle(.menu).font(.caption).controlSize(.small)
                Text(runtimeEstimateText).font(.caption).foregroundStyle(.secondary)
            }
        }
        // A range change is a new window: the old anchor is dropped rather than revalidated into
        // a different sample. Sliding/pruning windows are revalidated on every render instead.
        .onChange(of: model.state.preferences.graphMinutes) { _, _ in endInspection() }
    }
    /// The opt-in affordance. It adds no marker or readout to the chart until the user asks.
    /// Its ink comes from the card's own hue, so the link belongs to the metric instead of
    /// carrying the app accent into every chart colour; the contrast helper keeps it at 4.5:1.
    private func inspectionAffordance(empty: Bool) -> some View {
        let dark = colorScheme == .dark
        let hue = cardHue ?? Self.hue(kind)
        let ink = Contrast.ink(hue, on: Contrast.cardBackground(hue: cardHue, dark: dark), dark: dark).color
        return Button { beginInspection(); chartFocused = true } label: {
            Label("Inspect samples", systemImage: "magnifyingglass").font(.caption)
                .foregroundStyle(ink)
        }
        .buttonStyle(.borderless)
        .tint(ink)
        .disabled(empty)
        .help(empty ? "No samples in this window" : "Shows the exact recorded sample and its timestamp.")
        .accessibilityHint("Shows the exact recorded sample. Use Previous sample and Next sample to step through history.")
    }
}
/// The opt-in inspection row under a chart: previous/next raw samples, the exact timestamp and
/// value, and a way back to the clean chart. It exists only while inspection is active, so the
/// default card keeps its previous layout and the chart keeps its previous Equatable inputs.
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
                .help("Previous sample (Left Arrow while the chart is focused)")
                .accessibilityLabel("Previous sample")
            Button(action: onNext) { Image(systemName: "chevron.right").frame(width: 14, height: 14) }
                .buttonStyle(.borderless)
                .disabled(!canNext)
                .help("Next sample (Right Arrow while the chart is focused)")
                .accessibilityLabel("Next sample")
            Image(systemName: glyph)
                .font(.caption)
                .foregroundStyle(state == .measured ? AnyShapeStyle(accent) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(valueText).font(state == .measured ? .caption.weight(.semibold) : .caption.italic())
                    .foregroundStyle(state == .measured ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .lineLimit(2)
                Text(detailText).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sample inspection")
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
                .help("Stop inspecting (Escape while the chart is focused)")
                .accessibilityLabel("Stop inspecting samples")
        }
    }
}
/// Exact wording for the power graph's battery-only estimate. An unavailable result names the
/// missing input instead of presenting a blank or a guessed rate. Averaging is labelled as a
/// historical average, and a retained current value carries its exact accepted sample time, so
/// neither can be read as fresh telemetry. Every result keeps the battery-only label.
enum BatteryRuntimeEstimateCopy {
    static let prefix = "Battery-only estimate: "
    static func averagePrefix(minutes: Int) -> String {
        "Battery-only average (" + (minutes == 60 ? "1 h" : "\(minutes) m") + "): "
    }
    static func duration(_ hours: Double) -> String {
        // A corrupt battery reading can produce a finite but enormous estimate; converting it
        // to Int would trap. Such a value is not a usable duration, so show the honest dash.
        guard hours.isFinite, hours >= 0, hours * 60 < Double(Int.max) else { return "—" }
        let totalMinutes = Int((hours * 60).rounded())
        return String(format: "%dh %02dm", totalMinutes / 60, totalMinutes % 60)
    }
    static func lead(_ freshness: BatteryRuntimeEstimateReadout.Freshness) -> String {
        switch freshness {
        case .fresh, .lastKnown: return prefix
        case .historicalAverage(let minutes): return averagePrefix(minutes: minutes)
        }
    }
    static func text(_ estimate: BatteryRuntimeEstimate, freshness: BatteryRuntimeEstimateReadout.Freshness) -> String {
        switch estimate {
        case .hours(let hours, _):
            let value = duration(hours)
            if case .lastKnown(let sampledAt) = freshness {
                return lead(freshness) + value + " · Last known: " + sampledAt.formatted(date: .omitted, time: .standard)
            }
            return lead(freshness) + value
        case .unavailable(let reason, _):
            return lead(freshness) + "— (" + reason.rawValue + ")"
        }
    }
}

struct ChartSample: Identifiable, Equatable {
    let time: Date
    let value: Double
    var id: Date { time }
}
/// How a contiguous run is drawn: a single sample has no line, so it is a point.
enum ChartMarkStyle: Equatable { case point, line }
/// Equatable so SwiftUI skips the (expensive) Charts layout unless the plotted samples change,
/// rather than on every live battery reading that re-renders the surrounding card.
struct TelemetryChart: View, Equatable {
    /// Contiguous measured runs. More than one run means the chart must leave a visible gap
    /// instead of connecting across absent samples.
    let segments: [[ChartSample]]
    let title: String
    let color: Color
    /// AlDente shades the sailing band on the level graph; one rectangle covers the whole window.
    var band: ClosedRange<Double>? = nil
    /// Optional fixed x interval. Health/Cycles pass the selected window so a long trailing
    /// unknown interval still occupies the axis; nil keeps the existing auto-scaling.
    var domain: ClosedRange<Date>? = nil
    /// Health/Cycles opt in so a run holding one measured sample is still visible even when it
    /// is the chart's only run. Other charts keep their previous mark behavior.
    var plotsIsolatedPoints = false
    /// The exact sample under inspection, or nil. nil is the default, so an uninspected chart has
    /// exactly its previous inputs and live readings still skip the Charts layout.
    var inspected: ChartInspectionMarker? = nil
    /// The inspected interval with no recorded sample (a gap, or beyond the oldest/newest
    /// sample), shaded so it reads as missing data rather than as a low or zero value.
    var inspectedSpan: ChartInspectionSpan? = nil
    /// Pointer inspection is attached only while the user has inspection active.
    var interactive = false
    /// Pointer-to-date mapping. It is deliberately excluded from equality: a new closure for the
    /// same visible chart must not force a Charts re-layout on every parent render.
    var onPointerTime: ((Date?) -> Void)? = nil
    init(samples: [ChartSample], title: String, color: Color, band: ClosedRange<Double>? = nil,
         domain: ClosedRange<Date>? = nil, plotsIsolatedPoints: Bool = false,
         inspected: ChartInspectionMarker? = nil, inspectedSpan: ChartInspectionSpan? = nil,
         interactive: Bool = false, onPointerTime: ((Date?) -> Void)? = nil) {
        self.init(segments: [samples], title: title, color: color, band: band, domain: domain,
                  plotsIsolatedPoints: plotsIsolatedPoints, inspected: inspected, inspectedSpan: inspectedSpan,
                  interactive: interactive, onPointerTime: onPointerTime)
    }
    init(segments: [[ChartSample]], title: String, color: Color, band: ClosedRange<Double>? = nil,
         domain: ClosedRange<Date>? = nil, plotsIsolatedPoints: Bool = false,
         inspected: ChartInspectionMarker? = nil, inspectedSpan: ChartInspectionSpan? = nil,
         interactive: Bool = false, onPointerTime: ((Date?) -> Void)? = nil) {
        self.segments = segments; self.title = title; self.color = color; self.band = band
        self.domain = domain; self.plotsIsolatedPoints = plotsIsolatedPoints
        self.inspected = inspected; self.inspectedSpan = inspectedSpan
        self.interactive = interactive; self.onPointerTime = onPointerTime
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.segments == rhs.segments && lhs.title == rhs.title && lhs.color == rhs.color &&
        lhs.band == rhs.band && lhs.domain == rhs.domain &&
        lhs.plotsIsolatedPoints == rhs.plotsIsolatedPoints &&
        lhs.inspected == rhs.inspected && lhs.inspectedSpan == rhs.inspectedSpan &&
        lhs.interactive == rhs.interactive
    }
    /// Bounds of a shaded span. An open side reaches the fixed domain edge when there is one,
    /// otherwise the outermost plotted sample; with neither, only the known bound is drawn.
    static func spanBounds(_ span: ChartInspectionSpan, domain: ClosedRange<Date>?, samples: [ChartSample]) -> (start: Date?, end: Date?) {
        (span.start ?? domain?.lowerBound ?? samples.first.map { min($0.time, span.end ?? $0.time) },
         span.end ?? domain?.upperBound ?? samples.last.map { max($0.time, span.start ?? $0.time) })
    }
    /// A one-sample run has no line to draw. Existing charts only plot it when another run
    /// proves the gap is real; Health/Cycles also plot it as their only run.
    static func markStyle(segmentCount: Int, totalSegments: Int, plotsIsolatedPoints: Bool) -> ChartMarkStyle {
        segmentCount == 1 && (totalSegments > 1 || plotsIsolatedPoints) ? .point : .line
    }
    func markStyle(for segment: [ChartSample]) -> ChartMarkStyle {
        Self.markStyle(segmentCount: segment.count, totalSegments: segments.count, plotsIsolatedPoints: plotsIsolatedPoints)
    }
    private var chart: some View {
        let samples = segments.flatMap { $0 }
        return Chart {
            if let band, let first = samples.first, let last = samples.last {
                RectangleMark(xStart: .value("From", first.time), xEnd: .value("To", last.time),
                              yStart: .value("Lower", band.lowerBound), yEnd: .value("Upper", band.upperBound))
                    .foregroundStyle(color.opacity(0.10))
            }
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                if segment.count == 1, let sample = segment.first, markStyle(for: segment) == .point {
                    // A one-sample run has no line to draw; keep the real point.
                    PointMark(x: .value("Time", sample.time), y: .value(title, sample.value)).foregroundStyle(color)
                } else {
                    // Indexed identity: two samples can share a timestamp, and Charts' ForEach must
                    // not collapse them by a duplicate id.
                    ForEach(Array(segment.enumerated()), id: \.offset) { _, sample in
                        // Unstacked: Charts stacks area marks that share an x value, so two
                        // samples stored at one timestamp (8% and 9%) drew a 17% spike that was
                        // never measured. Each sample's area must reach only its own value.
                        // Split at a gap, each segment is its own area series, so the fill
                        // stops where the line stops.
                        AreaMark(x: .value("Time", sample.time), y: .value(title, sample.value), series: .value("Segment", index), stacking: .unstacked)
                            .foregroundStyle(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.01)], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.linear)
                        LineMark(x: .value("Time", sample.time), y: .value(title, sample.value), series: .value("Segment", index))
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.linear)
                    }
                }
            }
            // A no-sample interval is shaded and labelled, never drawn as a value: it must not be
            // mistaken for a low or zero reading.
            if let inspectedSpan {
                let bounds = Self.spanBounds(inspectedSpan, domain: domain, samples: samples)
                if let start = bounds.start, let end = bounds.end, start < end {
                    RectangleMark(xStart: .value("No samples from", start), xEnd: .value("No samples to", end))
                        .foregroundStyle(Color.primary.opacity(0.08))
                        .annotation(position: .overlay, alignment: .top, spacing: 2) {
                            Text("No samples").font(.caption2).foregroundStyle(.secondary)
                        }
                }
                ForEach([inspectedSpan.start, inspectedSpan.end].compactMap { $0 }, id: \.self) { edge in
                    RuleMark(x: .value("Last sample before no-sample interval", edge))
                        .foregroundStyle(Color.primary.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            // The inspected sample is drawn last so it stays visible over the line. A measured
            // value, including a real zero, is a solid rule and a haloed point. A sample that did
            // not report the metric keeps a dashed rule at its real time, labelled, with no point.
            if let inspected {
                if let value = inspected.value {
                    RuleMark(x: .value("Inspected sample", inspected.time))
                        .foregroundStyle(color.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Time", inspected.time), y: .value(title, value))
                        .foregroundStyle(Color(nsColor: .controlBackgroundColor)).symbolSize(110)
                    PointMark(x: .value("Time", inspected.time), y: .value(title, value))
                        .foregroundStyle(color).symbolSize(45)
                } else {
                    RuleMark(x: .value("Inspected sample", inspected.time))
                        .foregroundStyle(Color.primary.opacity(0.4))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .overlay, alignment: .top, spacing: 2) {
                            Text("No reading").font(.caption2).foregroundStyle(.secondary)
                        }
                }
            }
        }
    }
    /// Attaches pointer inspection only while active. The overlay reports the date under the
    /// pointer; the caller decides which exact raw sample (or gap) that date resolves to.
    @ViewBuilder private func pointerOverlay<Content: View>(_ content: Content) -> some View {
        if interactive, let onPointerTime {
            content.chartOverlay { proxy in
                GeometryReader { _ in
                    Rectangle().fill(Color.clear).contentShape(Rectangle())
                        .accessibilityHidden(true)
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                onPointerTime(proxy.value(atX: location.x, as: Date.self))
                            case .ended:
                                onPointerTime(nil)
                            }
                        }
                }
            }
        } else {
            content
        }
    }
    /// Axes read as one quiet grid: time gets a fainter upright rule per label, values a slightly
    /// stronger one, and both labels share one small, even face. The counts are the same
    /// `desiredCount: 3` the charts have always asked for; sampling and the visible window are
    /// untouched.
    private func styled<Content: View>(_ content: Content) -> some View {
        content
            .frame(height: 95)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) {
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Color.primary.opacity(0.06))
                    AxisTick().foregroundStyle(Color.primary.opacity(0.16))
                    AxisValueLabel().font(.system(size: 10, weight: .medium))
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) {
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Color.primary.opacity(0.09))
                    AxisValueLabel().font(.system(size: 10, weight: .medium))
                }
            }
    }
    var body: some View {
        if let domain { styled(pointerOverlay(chart.chartXScale(domain: domain))) } else { styled(pointerOverlay(chart)) }
    }
}
struct PowerModeWidget: View {
    @ObservedObject var model: BatteryModel
    var forceExpanded = false
    var body: some View {
        let highSupported = model.powerModes["highSupported"] as? Bool ?? false
        if forceExpanded || !model.state.preferences.compactPowerMode || model.lowPowerBattery || model.lowPowerAdapter || model.powerModes["battery"] as? String == "high" || model.powerModes["adapter"] as? String == "high" {
            if highSupported {
                // Macs with High Power Mode: Automatic / Low / High per power source.
                CareCard(title: "Energy Mode", symbol: "leaf") {
                    SettingsGroup {
                        SettingsRow(title: "On Battery", first: true) { modePicker("On Battery", source: "battery", high: true) }
                        SettingsRow(title: "On Power Adapter") { modePicker("On Power Adapter", source: "adapter", high: true) }
                    }
                }
            } else {
                CareCard(title: "Low Power Mode", symbol: "leaf") {
                    SettingsGroup {
                        SettingsRow(title: "Low Power Mode", first: true) {
                            Picker("Low Power Mode", selection: Binding(get: { LowPowerPolicy.from(battery: model.powerModes["battery"] as? String, adapter: model.powerModes["adapter"] as? String) }, set: { policy in Task { await model.setLowPowerPolicy(policy) } })) {
                                ForEach(LowPowerPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                            .disabled(!model.gardenReady || model.busy || !model.lowPowerSupported)
                        }
                    }
                    if !model.gardenReady { Text("Install the helper to change Low Power Mode.").font(.caption2).foregroundStyle(.secondary) }
                    else if !model.lowPowerSupported { Text("This Mac doesn't support Low Power Mode.").font(.caption2).foregroundStyle(.secondary) }
                }
            }
        }
    }
    func modePicker(_ title: String, source: String, high: Bool) -> some View {
        Picker(title, selection: Binding(get: { model.powerModes[source] as? String ?? "automatic" }, set: { mode in Task { await model.setPowerMode(mode, source: source) } })) {
            Text("Automatic").tag("automatic"); Text("Low Power").tag("low"); if high { Text("High Power").tag("high") }
        }
        .labelsHidden().fixedSize()
        .disabled(!model.gardenReady || model.busy)
    }
}
/// Apps Using Significant Energy (spec section 1). Helper processes count toward the app that
/// launched them, as in macOS; Quit appears when the pointer is over a row.
struct EnergyWidget: View {
    @ObservedObject var model: BatteryModel
    @State private var hovered: Int32?
    var body: some View {
        let rows = EnergyUsage.rows(model.energyApps, threshold: model.state.preferences.energyUsageThreshold, includeBackground: model.state.preferences.includeBackground)
        let peak = max(1, rows.first?.impact ?? 1)
        return CareCard(title: "Apps Using Significant Energy", symbol: "waveform.path.ecg") {
            if !model.energyError.isEmpty { Text(model.energyUnavailableMessage).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
            else if rows.isEmpty { EmptyState(symbol: "waveform.path.ecg", message: "No apps above the selected energy level.") }
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    if let icon = row.icon { Image(nsImage: icon).resizable().frame(width: 16, height: 16) } else { Image(systemName: "gearshape").frame(width: 16) }
                    Text(row.name).lineLimit(1)
                    Spacer()
                    LevelBar(fraction: min(1, row.impact / peak), color: model.accentColor, height: 4,
                             label: "\(row.name), \(EnergyUsage.label(row.impact)) energy impact")
                        .frame(width: 56)
                    if hovered == row.pid && row.canQuit {
                        Button("Quit") { NSRunningApplication(processIdentifier: row.pid)?.terminate() }.controlSize(.small)
                    } else { Text(EnergyUsage.label(row.impact)).foregroundStyle(.secondary) }
                }.font(.caption).frame(height: 20).contentShape(Rectangle())
                .onHover { inside in hovered = inside ? row.pid : (hovered == row.pid ? nil : hovered) }
            }
            Text("Measured energy impact (macOS powermetrics), averaged over recent samples.").font(.caption2).foregroundStyle(.secondary)
        }.onAppear { model.widgetAppeared("activity") }.onDisappear { model.widgetDisappeared("activity") }
    }
}
struct EnergyApp: Equatable, Identifiable {
    var pid: Int32; var name: String; var impact: Double; var regular: Bool
    var id: Int32 { pid }
}
extension BatteryModel {
    /// The model's initial energy error tells the user to install the helper before it has ever
    /// sampled. Once a helper is connected that line is misleading, so present an honest message
    /// here. This is presentation only — it never changes persisted model state.
    var energyUnavailableMessage: String {
        guard gardenReady else { return "Install the helper to measure energy usage." }
        if !helperCurrent { return "Update the helper to measure energy usage." }
        if energyError.hasPrefix("Energy sampler unavailable") { return energyError }
        return "Energy measurement isn't available right now."
    }
}

enum EnergyUsage {
    /// Energy-impact levels (per second, as powermetrics reports them) for "Show Apps Above".
    /// Medium is the default and is where macOS's own battery menu starts listing apps.
    static func threshold(_ level: String) -> Double { level == "low" ? 5 : level == "high" ? 100 : 20 }
    static func label(_ impact: Double) -> String { impact >= 100 ? "High" : impact >= 20 ? "Medium" : "Low" }
    struct Row: Identifiable { var pid: Int32; var name: String; var impact: Double; var canQuit: Bool; var icon: NSImage?; var id: Int32 { pid } }
    private static var iconCache: [Int32: (name: String, icon: NSImage?)] = [:]
    private static func cachedIcon(pid: Int32, name: String) -> NSImage? {
        if let entry = iconCache[pid], entry.name == name { return entry.icon }
        let icon = NSRunningApplication(processIdentifier: pid)?.icon
        if iconCache.count > 48 { iconCache.removeAll(keepingCapacity: true) }
        iconCache[pid] = (name, icon)
        return icon
    }
    static func rows(_ apps: [EnergyApp], threshold level: String, includeBackground: Bool) -> [Row] {
        let minimum = threshold(level)
        let selfPID = ProcessInfo.processInfo.processIdentifier
        return apps.filter { $0.impact >= minimum && ($0.regular || includeBackground) }.sorted { $0.impact > $1.impact }.prefix(8).map { app in
            Row(pid: app.pid, name: app.name, impact: app.impact, canQuit: app.regular && app.pid != selfPID, icon: cachedIcon(pid: app.pid, name: app.name))
        }
    }
    /// Groups per-process samples under the app responsible for them and smooths each app's value
    /// with the previous reading, so one busy second doesn't make an app jump in and out of the list.
    static func group(_ processes: [EnergyProcess], previous: [EnergyApp], responsible: (Int32) -> Int32, apps: [Int32: (name: String, regular: Bool)]) -> [EnergyApp] {
        var totals: [Int32: Double] = [:], names: [Int32: String] = [:]
        for p in processes {
            let owner = responsible(p.pid)
            let key = apps[owner] != nil ? owner : p.pid
            totals[key, default: 0] += p.impact
            if names[key] == nil { names[key] = apps[key]?.name ?? (key == p.pid ? p.name : nil) }
        }
        let before = Dictionary(previous.map { ($0.pid, $0.impact) }, uniquingKeysWith: { a, _ in a })
        return totals.map { pid, impact in
            let smoothed = before[pid].map { ($0 + impact) / 2 } ?? impact
            return EnergyApp(pid: pid, name: names[pid] ?? "Process \(pid)", impact: smoothed, regular: apps[pid]?.regular ?? false)
        }
    }
    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsibleFunction: Responsible? = dlsym(dlopen(nil, RTLD_NOW), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: Responsible.self) }
    static func responsiblePID(_ pid: Int32) -> Int32 { let owner = responsibleFunction?(pid) ?? pid; return owner > 0 ? owner : pid }
}
/// Sleep Control (spec section 19): prevent sleep on demand for a chosen time.
struct ManualSleepWidget: View {
    @ObservedObject var model: BatteryModel
    @State private var customMinutes = 90
    @State private var choosingCustom = false
    var active: Bool { model.careValues["manualSleep"] as? Bool ?? false }
    var until: Date? {
        guard let text = model.careValues["manualUntil"] as? String, let date = Date.goJSON(text), date.timeIntervalSince1970 > 0 else { return nil }
        return date
    }
    var body: some View {
        CareCard(title: "Sleep Control", symbol: active ? "cup.and.saucer.fill" : "moon") {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(active ? "Preventing Sleep" : "Sleep").font(.title3.weight(.semibold))
                    if active {
                        if let until { Text("\(Text(until, style: .timer)) left").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        else { Text("Until you stop it (∞)").font(.caption).foregroundStyle(.secondary) }
                    } else { Text("Your Mac sleeps normally.").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if active { Button("Stop") { Task { await model.manualSleep(false) } }.disabled(!model.gardenReady || model.busy) }
                else {
                    Menu("Prevent") {
                        Button("30 minutes") { start(30) }; Button("1 hour") { start(60) }; Button("3 hours") { start(180) }
                        Button("Indefinitely (∞)") { start(0) }
                        Divider(); Button("Custom…") { choosingCustom = true }
                    }.fixedSize().disabled(!model.gardenReady || model.busy)
                }
            }
            Text("Sleep comes back at \(model.state.preferences.sleepBatteryThreshold)%" + (model.state.preferences.sleepOnUnplug ? " or when you unplug." : ".")).font(.caption2).foregroundStyle(.secondary)
        }
        .popover(isPresented: $choosingCustom) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Prevent sleep for").font(.headline)
                Stepper("\(customMinutes / 60) h \(customMinutes % 60) min", value: $customMinutes, in: 5...1440, step: 5)
                HStack { Spacer(); Button("Cancel") { choosingCustom = false }; Button("Start") { choosingCustom = false; start(customMinutes) }.buttonStyle(.borderedProminent) }
            }.padding(16).frame(width: 260)
        }
    }
    func start(_ minutes: Int) { Task { await model.manualSleep(true, minutes: minutes) } }
}
enum CalibrationPhaseProgress {
    static let labels = ["100%", "10%", "100%", "Limit"]
    static func activeStep(for phase: String) -> Int? {
        switch phase {
        case "InitialChargeToFull": return 0
        case "DischargeToThreshold": return 1
        case "ChargeToFull", "HoldAfterFull": return 2
        case "DischargeAfterHold", "RestoreAndFinish": return 3
        default: return nil
        }
    }
}

struct CalibrationWidget: View {
    @ObservedObject var model: BatteryModel
    @State private var confirming = false
    var body: some View {
        let phase = model.calibration["phase"] as? String ?? "Idle"
        let activeStep = CalibrationPhaseProgress.activeStep(for: phase)
        CareCard(title: "Calibration Mode", symbol: "slider.vertical.3") {
            Text(model.calibrationActive ? model.calibrationPhaseTitle : "Charge fully → discharge to 10% → charge fully → return to limit").font(.caption).foregroundStyle(.secondary)
            if let activeStep {
                HStack(spacing: 4) {
                    ForEach(Array(CalibrationPhaseProgress.labels.enumerated()), id: \.offset) { idx, label in
                        VStack(spacing: 3) {
                            Capsule()
                                .fill(idx < activeStep ? model.accentColor.opacity(0.65) : idx == activeStep ? model.accentColor : Color.primary.opacity(0.12))
                                .frame(height: 4)
                            Text(label)
                                .font(.caption2.weight(idx == activeStep ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(idx <= activeStep ? .primary : .secondary)
                        }
                    }
                }
            }
            if model.calibrationActive {
                HStack {
                    Button(model.calibration["paused"] as? Bool == true ? "Resume" : "Pause") { Task { await model.backendSetting(["calibration", model.calibration["paused"] as? Bool == true ? "resume" : "pause"]) } }
                    Button("Stop") { Task { await model.backendSetting(["calibration", "cancel"]) } }
                }.disabled(model.busy || model.careValues["systemOverride"] as? Bool == true)
            } else { Button("Start Calibration…") { confirming = true }.disabled(!model.ready || !model.capabilities.calibration || model.busy) }
        }.alert("Start Calibration?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}; Button("Start") { Task { await model.run(.init(action: .calibration)) } }
        } message: { Text("Keep the power adapter connected. The full cycle can take several hours.") }
    }
}
struct MenuMetric: Identifiable {
    let id: String; let title: String; let symbol: String
    static let catalog: [Self] = [
        .init(id: "percentage", title: "Battery Percentage", symbol: "percent"), .init(id: "hardware", title: "Hardware Percentage", symbol: "gauge"), .init(id: "temperature", title: "Temperature", symbol: "thermometer"), .init(id: "remaining", title: "Time to Full / Remaining", symbol: "clock"),
        .init(id: "health", title: "Maximum Capacity", symbol: "heart"), .init(id: "capacity", title: "macOS Capacity", symbol: "battery.100percent"), .init(id: "condition", title: "macOS Condition", symbol: "cross.case"), .init(id: "cycles", title: "Cycle Count", symbol: "clock.arrow.circlepath"),
        .init(id: "current", title: "Battery Current", symbol: "bolt"), .init(id: "voltage", title: "Battery Voltage", symbol: "bolt"), .init(id: "power", title: "Battery Power", symbol: "bolt.fill"), .init(id: "system", title: "System Load", symbol: "laptopcomputer"),
        .init(id: "adapterCurrent", title: "Adapter Current", symbol: "powerplug"), .init(id: "adapterVoltage", title: "Adapter Voltage", symbol: "powerplug"), .init(id: "adapterPower", title: "Adapter Power", symbol: "powerplug"),
        .init(id: "calibration", title: "Calibration Status", symbol: "slider.vertical.3"), .init(id: "heat", title: "Heat Protection Status", symbol: "thermometer.sun"), .init(id: "sailing", title: "Sailing Status", symbol: "paperplane"), .init(id: "topUp", title: "Top Up Status", symbol: "plus.circle")
    ]
}


/// The dashed sailing range under the charge-limit slider (spec: Sailing Mode).
/// The dashed sailing band for the level graph: charging pauses inside this range. nil when
/// sailing is off, the limit is 100, or the band would be empty or inverted — limits below
/// 20% can leave no room below the 20% band floor, and an inverted range must never reach
/// the chart or the slider's dashed line.
enum SailingBand {
    static func range(upper: Double, delta: Int) -> ClosedRange<Double>? {
        guard delta > 0, upper < 100 else { return nil }
        let lower = max(20, upper - Double(delta))
        return lower < upper ? lower...upper : nil
    }
}
