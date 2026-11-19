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
struct WidgetDashboard: View {
    @ObservedObject var model: BatteryModel
    @State private var editing = false
    var shown: [String] { PopoverCatalog.visible(model.state.preferences.widgetOrder.filter { !model.state.preferences.hiddenWidgets.contains($0) && $0 != "calibration" }, calibrating: model.calibrationActive) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            NoticeBanners(model: model)
            ActiveModesStrip(model: model)
            PowerFlowBar(model: model)
            HStack {
                Text("Dashboard").font(.title2.weight(.semibold))
                Spacer()
                Menu("Add Widgets") { ForEach(WidgetDefinition.all.filter { $0.id != "calibration" }) { item in Button(item.title) { show(item.id) } } }.fixedSize()
                Button(editing ? "Done" : "Edit layout") { editing.toggle() }
            }
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .top), GridItem(.flexible(), alignment: .top)], alignment: .leading, spacing: 16) {
                ForEach(shown, id: \.self) { id in
                    VStack(alignment: .leading, spacing: 5) {
                        if editing && id != "calibration" {
                            HStack {
                                Image(systemName: "line.3.horizontal"); Text("Drag to reorder").font(.caption2); Spacer()
                                Button { model.customize { $0.hiddenWidgets.append(id) } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                            }.foregroundStyle(.secondary)
                        }
                        Self.widget(id, model: model)
                    }
                    .draggable(id)
                    .dropDestination(for: String.self) { items, _ in guard editing, let source = items.first else { return false }; model.moveWidget(source, before: id); return true }
                }
            }
        }
    }
    func show(_ id: String) { model.customize { if !$0.widgetOrder.contains(id) { $0.widgetOrder.append(id) }; $0.hiddenWidgets.removeAll { $0 == id } } }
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
        default: TelemetryGraph(model: model, history: model.telemetry, kind: id)
        }
    }
}
struct ChargeWidget: View {
    @ObservedObject var model: BatteryModel
    @State private var confirmingDischarge = false
    var body: some View {
        CareCard(title: "Charge Limit", symbol: "battery.75percent") {
            HStack(spacing: 14) {
                ChargeRing(model: model)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(model.statusTitle).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        TextField("Target", value: $model.limit, format: .number.precision(.fractionLength(0))).textFieldStyle(.roundedBorder).frame(width: 55).onSubmit { Task { await model.run(.init(action: .setLimit, target: Int(model.limit))) } }
                        Text("%").font(.caption)
                    }
                    if let delta = model.config["lowerLimitDelta"] as? Int, delta > 0, model.limit < 100 {
                        Text("Sailing \(Int(max(20, model.limit - Double(delta))))–\(Int(model.limit))%").font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text("Target \(Int(model.limit))%").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            let range: ClosedRange<Double> = model.state.preferences.allowBelow80 ? 20...100 : 80...100
            Slider(value: $model.limit, in: range, step: 1).accessibilityLabel("Charge limit")
            ChargePresetBar(model: model)
            // Where the battery actually is against the target — fill and target marker move together.
            HStack(spacing: 8) {
                Text("Level").font(.caption2).foregroundStyle(.secondary)
                LevelBar(fraction: Double(min(100, model.battery.percent)) / 100,
                         marker: model.limit / 100,
                         color: model.accentColor,
                         label: "Battery \(model.battery.percent)% of \(Int(model.limit))% target")
                Text("\(model.battery.percent)% / \(Int(model.limit))%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            // Sailing range: a dashed line from the lower edge up to the limit.
            if let delta = model.config["lowerLimitDelta"] as? Int, delta > 0, model.limit < 100 {
                SailingRangeLine(lower: max(20, model.limit - Double(delta)), upper: model.limit, range: range, color: model.accentColor)
                    .accessibilityLabel("Sailing range \(Int(max(20, model.limit - Double(delta))))% to \(Int(model.limit))%")
            }
            HStack {
                if model.care?.automaticDischarge != true {
                    Button("Discharge") { confirmingDischarge = true }.disabled(!model.gardenReady || !model.capabilities.adapterControl || !model.battery.physicalAdapter || Int(model.limit) >= model.battery.percent || model.busy || model.calibrationActive)
                }
                Button(model.care?.topUp == true ? "Cancel Top Up" : "Top Up") { Task { await model.run(.init(action: model.care?.topUp == true ? .resume : .topUp)) } }.disabled(!model.gardenReady || model.busy || model.calibrationActive)
                if model.care?.dischargeTarget ?? 0 > 0 || model.care?.ownsAdapter == true {
                    Button("Stop Discharge") { Task { await model.changeCare(["action": "cancel", "automaticDischarge": false]) } }.disabled(!model.gardenReady || model.busy || model.calibrationActive)
                } else if model.care?.topUp != true {
                    Button(model.care?.paused == true ? "Start Charging" : "Stop Charging") { Task { await model.run(.init(action: model.care?.paused == true ? .resume : .stopCharging)) } }.disabled(!model.gardenReady || !model.directControl || model.busy || model.calibrationActive)
                }
                Spacer()
                Button("Apply") { Task { await model.run(.init(action: .setLimit, target: Int(model.limit))) } }.disabled(!model.ready || model.busy || model.calibrationActive).buttonStyle(.borderedProminent)
            }
            if model.care?.topUp == true { Text("Holding at 100% until unplugged; then restoring \(model.care?.restoreLimit ?? 80)%.").font(.caption).foregroundStyle(.secondary) }
            if model.careValues["systemOverride"] as? Bool == true { Label("macOS is forcing a battery calibration", systemImage: "apple.logo").font(.caption).foregroundStyle(.orange) }
        }.alert("Discharge to \(Int(model.limit))%?", isPresented: $confirmingDischarge) {
            Button("Cancel", role: .cancel) {}
            Button("Discharge") { Task { await model.run(.init(action: .discharge, target: Int(model.limit))) } }
        } message: { Text("The helper restores adapter power when the target is reached.") }
    }
}
struct SpecificationsWidget: View {
    @ObservedObject var model: BatteryModel
    var type: String
    var fields: [(String, String)] {
        switch type {
        case "health": return [("Design Capacity", "\(model.battery.design) mAh"), ("Maximum Capacity", "\(model.battery.rawMaximumCapacity) mAh"), ("macOS Capacity", model.metric("capacity")), ("macOS Condition", model.metric("condition")), ("Cycle Count", model.metric("cycles")), ("Last Full Charge (observed)", model.metric("lastFull"))]
        case "adapter":
            // While unplugged the live adapter readings are not measurements — don't show 0.00 A /
            // 0 W as if they were. Keep cached identity, mark live values as unavailable.
            let plugged = model.battery.plugged
            return [("Name", model.battery.adapterName), ("Manufacturer", model.battery.adapterManufacturer), ("Adapter Firmware", model.battery.adapterFirmware ?? "Unavailable"),
                    ("Current", plugged ? model.metric("adapterCurrent") : "—"), ("Voltage", plugged ? model.metric("adapterVoltage") : "—"), ("Power", plugged ? model.metric("adapterPower") : "—"),
                    ("Rated Power", model.battery.adapterMaxWatts > 0 ? String(format: "%.0f W", model.battery.adapterMaxWatts) : "—")]
        default: return model.state.preferences.specificationFields.map { key in (MenuMetric.catalog.first(where: { $0.id == key })?.title ?? key.capitalized, model.metric(key)) }
        }
    }
    var body: some View {
        CareCard(title: type == "health" ? "Battery Health" : type == "adapter" ? "Power Adapter Specs" : "Battery Specs", symbol: type == "health" ? "heart" : type == "adapter" ? "powerplug" : "bolt") {
            ForEach(Array(fields.enumerated()), id: \.offset) { _, item in HStack(alignment: .top) { Text(item.0).foregroundStyle(.secondary); Spacer(); Text(item.1).multilineTextAlignment(.trailing).textSelection(.enabled) }.font(.caption) }
            if type == "adapter" && !model.battery.plugged {
                Text("Unplugged — connect a charger to see live adapter readings.").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
struct TelemetryGraph: View {
    @ObservedObject var model: BatteryModel
    @ObservedObject var history: TelemetryHistory
    var kind: String
    var definition: WidgetDefinition { WidgetDefinition.all.first(where: { $0.id == kind }) ?? WidgetDefinition.all.first(where: { $0.id == "levelGraph" })! }
    /// Points in the visible window, thinned to at most ~240 so each chart stays cheap to lay out.
    var points: [TelemetryPoint] {
        let cutoff = Date().addingTimeInterval(-Double(model.state.preferences.graphMinutes) * 60)
        let all = history.points
        let start = history.firstIndex(atOrAfter: cutoff)
        let window = all[start...]
        guard window.count > 240 else { return Array(window) }
        let stride = (window.count + 239) / 240
        // Anchor samples to absolute indices so that one point leaving the window does not shift
        // every sampled point (which would force a full chart re-layout).
        let first = (window.startIndex + stride - 1) / stride * stride
        var sampled = Swift.stride(from: first, to: window.endIndex, by: stride).map { all[$0] }
        if let last = window.last, sampled.last?.time != last.time { sampled.append(last) }
        return sampled
    }
    func value(_ p: TelemetryPoint) -> Double? { switch kind { case "levelGraph": return p.percent; case "temperatureGraph": return p.temperature.map { model.state.preferences.temperatureFahrenheit ? $0 * 1.8 + 32 : $0 }; case "healthGraph": return p.health; case "cyclesGraph": return p.cycles.map(Double.init); default: return p.consumptionWatts } }
    var unit: String { kind == "temperatureGraph" ? (model.state.preferences.temperatureFahrenheit ? "°F" : "°C") : kind == "powerGraph" ? "W" : kind == "cyclesGraph" ? "Cycles" : "%" }
    var body: some View {
        let points = self.points
        return CareCard(title: definition.title, symbol: definition.symbol) {
            if let point = points.last, let value = value(point) { Text(String(format: kind == "temperatureGraph" || kind == "powerGraph" ? "%.1f " : "%.0f ", value) + unit).font(.system(size: 30, weight: .semibold, design: .rounded)).foregroundStyle(model.accentColor) }
            let delta = model.config["lowerLimitDelta"] as? Int ?? 0
            let upper = Double(model.config["limit"] as? Int ?? Int(model.limit))
            let band: ClosedRange<Double>? = kind == "levelGraph" ? SailingBand.range(upper: upper, delta: delta) : nil
            TelemetryChart(samples: points.compactMap { point in value(point).map { ChartSample(time: point.time, value: $0) } }, title: definition.title, color: model.accentColor, band: band).equatable()
            if kind == "levelGraph" { Text((model.battery.charging ? "Time to Full: " : "Time Remaining: ") + model.metric("remaining")).font(.caption).foregroundStyle(.secondary) }
            if kind == "powerGraph" {
                // While charging, battery watts are charge power, not consumption. Only use them
                // as a fallback when the Mac is actually discharging; otherwise report "—".
                let currentConsumption = model.battery.systemWatts ?? (model.battery.charging ? 0 : abs(model.battery.watts))
                let remaining = history.remainingHours(capacity: model.battery.capacity, voltage: model.battery.voltage, currentWatts: currentConsumption, averagingMinutes: model.state.preferences.remainingAverageMinutes)
                Picker("Estimate", selection: model.preference(\.remainingAverageMinutes)) { Text("Current").tag(0); Text("Average · 15 m").tag(15); Text("Average · 1 h").tag(60) }.pickerStyle(.menu).font(.caption)
                Text("Battery-only estimate: " + (remaining.map { String(format: "%dh %02dm", Int($0), Int($0.truncatingRemainder(dividingBy: 1) * 60)) } ?? "—")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
struct ChartSample: Identifiable, Equatable {
    let time: Date
    let value: Double
    var id: Date { time }
}
/// Equatable so SwiftUI skips the (expensive) Charts layout unless the plotted samples change,
/// rather than on every live battery reading that re-renders the surrounding card.
struct TelemetryChart: View, Equatable {
    let samples: [ChartSample]
    let title: String
    let color: Color
    /// AlDente shades the sailing band on the level graph; one rectangle covers the whole window.
    var band: ClosedRange<Double>? = nil
    var body: some View {
        Chart {
            if let band, let first = samples.first, let last = samples.last {
                RectangleMark(xStart: .value("From", first.time), xEnd: .value("To", last.time),
                              yStart: .value("Lower", band.lowerBound), yEnd: .value("Upper", band.upperBound))
                    .foregroundStyle(color.opacity(0.10))
            }
            ForEach(samples) { sample in
                LineMark(x: .value("Time", sample.time), y: .value(title, sample.value)).foregroundStyle(color).interpolationMethod(.linear)
            }
        }.frame(height: 95).chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) }.chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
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
                    modePicker("On Battery", source: "battery", high: true)
                    modePicker("On Power Adapter", source: "adapter", high: true)
                }
            } else {
                CareCard(title: "Low Power Mode", symbol: "leaf") {
                    Picker("Low Power Mode", selection: Binding(get: { LowPowerPolicy.from(battery: model.powerModes["battery"] as? String, adapter: model.powerModes["adapter"] as? String) }, set: { policy in Task { await model.setLowPowerPolicy(policy) } })) {
                        ForEach(LowPowerPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.disabled(!model.gardenReady || model.busy || !model.lowPowerSupported)
                    if !model.gardenReady { Text("Install the helper to change Low Power Mode.").font(.caption2).foregroundStyle(.secondary) }
                    else if !model.lowPowerSupported { Text("This Mac doesn't support Low Power Mode.").font(.caption2).foregroundStyle(.secondary) }
                }
            }
        }
    }
    func modePicker(_ title: String, source: String, high: Bool) -> some View {
        Picker(title, selection: Binding(get: { model.powerModes[source] as? String ?? "automatic" }, set: { mode in Task { await model.setPowerMode(mode, source: source) } })) {
            Text("Automatic").tag("automatic"); Text("Low Power").tag("low"); if high { Text("High Power").tag("high") }
        }.disabled(!model.gardenReady || model.busy)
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
            else if rows.isEmpty { Text("No apps above the selected energy level.").font(.caption).foregroundStyle(.secondary) }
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
struct CalibrationWidget: View {
    @ObservedObject var model: BatteryModel
    @State private var confirming = false
    var body: some View {
        CareCard(title: "Calibration Mode", symbol: "slider.vertical.3") {
            Text(model.calibrationActive ? model.calibrationPhaseTitle : "Charge fully → discharge to 10% → charge fully → return to limit").font(.caption).foregroundStyle(.secondary)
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
struct SailingRangeLine: View {
    var lower: Double, upper: Double, range: ClosedRange<Double>, color: Color
    var body: some View {
        GeometryReader { geo in
            // The slider's track is inset by about half a knob on each side.
            let inset = 10.0, width = max(1, geo.size.width - inset * 2), span = range.upperBound - range.lowerBound
            let x0 = inset + width * (max(range.lowerBound, lower) - range.lowerBound) / span
            let x1 = inset + width * (min(range.upperBound, upper) - range.lowerBound) / span
            Path { p in
                // A degenerate or inverted input (limits below 20% can invert the band) draws
                // nothing rather than a right-to-left line.
                guard x1 > x0 else { return }
                p.move(to: CGPoint(x: x0, y: 2)); p.addLine(to: CGPoint(x: x1, y: 2))
            }
                .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 3]))
        }.frame(height: 4).padding(.top, -6).help("Sailing: charging restarts only below the lower end of the dashed range.")
    }
}
