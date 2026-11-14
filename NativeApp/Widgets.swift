import SwiftUI
import Charts
import AppKit

struct WidgetDefinition: Identifiable {
    let id: String
    let title: String
    let symbol: String
    static let all: [Self] = [
        .init(id: "charge", title: "Charge control", symbol: "battery.75percent"),
        .init(id: "specs", title: "Battery Specs", symbol: "bolt"),
        .init(id: "health", title: "Battery Health", symbol: "heart"),
        .init(id: "adapter", title: "Power Adapter Specs", symbol: "powerplug"),
        .init(id: "flow", title: "Power Flow", symbol: "arrow.triangle.branch"),
        .init(id: "powerMode", title: "Energy Mode", symbol: "leaf"),
        .init(id: "levelGraph", title: "Battery Level", symbol: "battery.75percent"),
        .init(id: "cyclesGraph", title: "Battery Cycles", symbol: "clock.arrow.circlepath"),
        .init(id: "temperatureGraph", title: "Battery Temperature", symbol: "thermometer.medium"),
        .init(id: "powerGraph", title: "Power Consumption", symbol: "bolt"),
        .init(id: "healthGraph", title: "Maximum Capacity", symbol: "heart.fill"),
        .init(id: "activity", title: "Apps Using Significant Energy", symbol: "waveform.path.ecg"),
        .init(id: "calibration", title: "Calibration Mode", symbol: "slider.vertical.3"),
        .init(id: "sleep", title: "Manual Sleep Control", symbol: "moon")
    ]
}
struct WidgetDashboard: View {
    @ObservedObject var model: BatteryModel
    var menu = false
    @State private var editing = false
    /// A popover preset replaces the dashboard's widget list in the popover only.
    var preset: [String]? { menu ? PopoverPreset.find(model.state.preferences.popoverPreset).widgets : nil }
    var shown: [String] { (preset ?? model.state.preferences.widgetOrder.filter { !model.state.preferences.hiddenWidgets.contains($0) }).filter { !menu || $0 != "charge" } }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            NoticeBanners(model: model)
            if menu { ChargeWidget(model: model) }
            HStack {
                if !menu { Text("Dashboard").font(.title2.weight(.semibold)) }
                Spacer()
                if menu {
                    Menu("Style: " + PopoverPreset.find(model.state.preferences.popoverPreset).title) {
                        ForEach(PopoverPreset.all) { item in Button(item.title) { model.customize { $0.popoverPreset = item.id } } }
                    }.fixedSize()
                }
                if preset == nil {
                    Menu("Add Widgets") { ForEach(WidgetDefinition.all) { item in Button(item.title) { show(item.id) } } }.fixedSize()
                    Button(editing ? "Done" : "Edit layout") { editing.toggle() }
                }
            }
            LazyVGrid(columns: menu ? [GridItem(.flexible())] : [GridItem(.flexible(), alignment: .top), GridItem(.flexible(), alignment: .top)], alignment: .leading, spacing: 16) {
                ForEach(shown, id: \.self) { id in
                    VStack(alignment: .leading, spacing: 5) {
                        if editing {
                            HStack {
                                Image(systemName: "line.3.horizontal"); Text("Drag to reorder").font(.caption2); Spacer()
                                Button { model.customize { $0.hiddenWidgets.append(id) } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                            }.foregroundStyle(.secondary)
                        }
                        widget(id)
                    }
                    .draggable(id)
                    .dropDestination(for: String.self) { items, _ in guard editing, let source = items.first else { return false }; model.moveWidget(source, before: id); return true }
                }
            }
        }
    }
    func show(_ id: String) { model.customize { if !$0.widgetOrder.contains(id) { $0.widgetOrder.append(id) }; $0.hiddenWidgets.removeAll { $0 == id } } }
    @ViewBuilder func widget(_ id: String) -> some View {
        switch id {
        case "charge": ChargeWidget(model: model)
        case "flow": PowerFlowView(model: model)
        case "specs": SpecificationsWidget(model: model, type: "specs")
        case "health": SpecificationsWidget(model: model, type: "health")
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
            HStack {
                Text(model.statusTitle).font(.caption).foregroundStyle(.secondary)
                Spacer()
                TextField("Target", value: $model.limit, format: .number.precision(.fractionLength(0))).textFieldStyle(.roundedBorder).frame(width: 55).onSubmit { Task { await model.run(.init(action: .setLimit, target: Int(model.limit))) } }
                Text("%")
            }
            Slider(value: $model.limit, in: model.state.preferences.allowBelow80 ? 20...100 : 80...100, step: 1).accessibilityLabel("Charge limit")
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
        case "adapter": return [("Name", model.battery.adapterName), ("Manufacturer", model.battery.adapterManufacturer), ("Adapter Firmware", model.battery.adapterFirmware ?? "Unavailable"), ("Current", model.metric("adapterCurrent")), ("Voltage", model.metric("adapterVoltage")), ("Power", model.metric("adapterPower")), ("Rated Power", String(format: "%.0f W", model.battery.adapterMaxWatts))]
        default: return model.state.preferences.specificationFields.map { key in (MenuMetric.catalog.first(where: { $0.id == key })?.title ?? key.capitalized, model.metric(key)) }
        }
    }
    var body: some View {
        CareCard(title: type == "health" ? "Battery Health" : type == "adapter" ? "Power Adapter Specs" : "Battery Specs", symbol: type == "health" ? "heart" : type == "adapter" ? "powerplug" : "bolt") {
            ForEach(Array(fields.enumerated()), id: \.offset) { _, item in HStack(alignment: .top) { Text(item.0).foregroundStyle(.secondary); Spacer(); Text(item.1).multilineTextAlignment(.trailing).textSelection(.enabled) }.font(.caption) }
        }
    }
}
struct TelemetryGraph: View {
    @ObservedObject var model: BatteryModel
    @ObservedObject var history: TelemetryHistory
    var kind: String
    var definition: WidgetDefinition { WidgetDefinition.all.first(where: { $0.id == kind }) ?? WidgetDefinition.all[6] }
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
    func value(_ p: TelemetryPoint) -> Double? { switch kind { case "levelGraph": return p.percent; case "temperatureGraph": return p.temperature.map { model.state.preferences.temperatureFahrenheit ? $0 * 1.8 + 32 : $0 }; case "healthGraph": return p.health; case "cyclesGraph": return p.cycles.map(Double.init); default: return p.systemWatts ?? abs(p.batteryWatts) } }
    var unit: String { kind == "temperatureGraph" ? (model.state.preferences.temperatureFahrenheit ? "°F" : "°C") : kind == "powerGraph" ? "W" : kind == "cyclesGraph" ? "Cycles" : "%" }
    var body: some View {
        let points = self.points
        return CareCard(title: definition.title, symbol: definition.symbol) {
            if let point = points.last, let value = value(point) { Text(String(format: "%.1f ", value) + unit).font(.system(size: 30, weight: .semibold, design: .rounded)).foregroundStyle(model.accentColor) }
            TelemetryChart(samples: points.compactMap { point in value(point).map { ChartSample(time: point.time, value: $0) } }, title: definition.title, color: model.accentColor).equatable()
            if kind == "levelGraph" { Text((model.battery.charging ? "Time to Full: " : "Time Remaining: ") + model.metric("remaining")).font(.caption).foregroundStyle(.secondary) }
            if kind == "powerGraph" {
                let remaining = history.remainingHours(capacity: model.battery.capacity, voltage: model.battery.voltage, currentWatts: model.battery.systemWatts ?? abs(model.battery.watts), averagingMinutes: model.state.preferences.remainingAverageMinutes)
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
    var body: some View {
        Chart(samples) { sample in
            LineMark(x: .value("Time", sample.time), y: .value(title, sample.value)).foregroundStyle(color).interpolationMethod(.linear)
        }.frame(height: 95).chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) }.chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
    }
}
struct PowerModeWidget: View {
    @ObservedObject var model: BatteryModel
    var forceExpanded = false
    var body: some View {
        let highSupported = model.powerModes["highSupported"] as? Bool ?? false
        if forceExpanded || !model.state.preferences.compactPowerMode || model.lowPowerBattery || model.lowPowerAdapter || model.powerModes["battery"] as? String == "high" || model.powerModes["adapter"] as? String == "high" {
            CareCard(title: "Energy Mode", symbol: "leaf") {
                modePicker("On Battery", source: "battery", high: highSupported)
                modePicker("On Power Adapter", source: "adapter", high: highSupported)
                if model.powerModes["highSupported"] as? Bool == false { Text("High Power Mode is not available on this Mac.").font(.caption2).foregroundStyle(.secondary) } else if !model.gardenReady { Text("Install the helper to detect available power modes.").font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }
    func modePicker(_ title: String, source: String, high: Bool) -> some View {
        Picker(title, selection: Binding(get: { model.powerModes[source] as? String ?? "automatic" }, set: { mode in Task { await model.setPowerMode(mode, source: source) } })) {
            Text("Automatic").tag("automatic"); Text("Low Power").tag("low"); if high { Text("High Power").tag("high") }
        }.disabled(!model.gardenReady || model.busy)
    }
}
struct EnergyWidget: View {
    @ObservedObject var model: BatteryModel
    @State private var confirming: Int32?
    struct Row { var process: EnergyProcess; var name: String; var regular: Bool }
    /// One pass over the sampled processes with a single app lookup table, instead of creating
    /// several NSRunningApplication objects per process on every redraw.
    var rows: [Row] {
        let threshold = model.state.preferences.energyUsageThreshold == "low" ? 0.1 : model.state.preferences.energyUsageThreshold == "high" ? 10.0 : 1.0
        var apps: [Int32: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications { apps[app.processIdentifier] = app }
        return model.energyProcesses.lazy.filter { $0.impact >= threshold }.compactMap { process -> Row? in
            let app = apps[Int32(process.pid)]
            let regular = app?.activationPolicy == .regular
            guard regular || self.model.state.preferences.includeBackground else { return nil }
            return Row(process: process, name: app?.localizedName ?? process.name, regular: regular)
        }.sorted { $0.process.impact > $1.process.impact }.prefix(8).map { $0 }
    }
    var body: some View {
        let rows = self.rows
        return CareCard(title: "Apps Using Significant Energy", symbol: "waveform.path.ecg") {
            if !model.energyError.isEmpty { Text(model.energyError).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
            else if rows.isEmpty { Text("No apps above the selected energy threshold.").font(.caption).foregroundStyle(.secondary) }
            ForEach(rows, id: \.process.pid) { row in
                HStack {
                    Text(row.name).lineLimit(1)
                    Spacer(); Text(String(format: "%.1f", row.process.impact)).monospacedDigit()
                    if row.regular { Button("Quit…") { confirming = row.process.pid } }
                }.font(.caption)
            }
            Text("Measured energy impact · macOS powermetrics").font(.caption2).foregroundStyle(.secondary)
        }.alert("Quit this app?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } })) {
            Button("Cancel", role: .cancel) { confirming = nil }
            Button("Quit") { if let pid = confirming { NSRunningApplication(processIdentifier: pid)?.terminate() }; confirming = nil }
        } message: { Text("The app may ask you to save your open work.") }
    }
}
struct ManualSleepWidget: View {
    @ObservedObject var model: BatteryModel
    var active: Bool { model.careValues["manualSleep"] as? Bool ?? false }
    var body: some View {
        CareCard(title: "Manual Sleep Control", symbol: "moon") {
            Text(active ? "Preventing Sleep" : "Sleep is enabled").font(.title3)
            HStack { Text("Re-enable at \(model.state.preferences.sleepBatteryThreshold)%").font(.caption).foregroundStyle(.secondary); Spacer(); Button(active ? "Allow Sleep" : "Prevent") { Task { await model.manualSleep(!active) } }.disabled(!model.gardenReady || model.busy) }
        }
    }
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

struct PowerRibbonDiagram: View {
    var adapter: Double?
    var battery: Double
    var system: Double?
    var accent: Color
    var body: some View {
        Canvas { context, size in
            guard let adapter, let system else { return }
            let total = max(1, adapter + max(0, -battery))
            let band = min(28, max(3, 28 * system / total))
            func ribbon(from: CGPoint, to: CGPoint, width: Double, color: Color) {
                var path = Path()
                path.move(to: CGPoint(x: from.x, y: from.y - width / 2))
                path.addCurve(to: CGPoint(x: to.x, y: to.y - width / 2), control1: CGPoint(x: size.width * 0.45, y: from.y - width / 2), control2: CGPoint(x: size.width * 0.55, y: to.y - width / 2))
                path.addLine(to: CGPoint(x: to.x, y: to.y + width / 2))
                path.addCurve(to: CGPoint(x: from.x, y: from.y + width / 2), control1: CGPoint(x: size.width * 0.55, y: to.y + width / 2), control2: CGPoint(x: size.width * 0.45, y: from.y + width / 2))
                path.closeSubpath(); context.fill(path, with: .color(color.opacity(0.45)))
            }
            if adapter > 0.1 { ribbon(from: CGPoint(x: 14, y: size.height * 0.4), to: CGPoint(x: size.width - 14, y: size.height * 0.3), width: band, color: accent) }
            if battery > 0.1 { ribbon(from: CGPoint(x: 14, y: size.height * 0.4), to: CGPoint(x: size.width - 14, y: size.height * 0.8), width: min(26, max(3, 28 * battery / total)), color: .cyan) }
            if battery < -0.1 { ribbon(from: CGPoint(x: 14, y: size.height * 0.8), to: CGPoint(x: size.width - 14, y: size.height * 0.3), width: min(26, max(3, 28 * -battery / total)), color: .orange) }
        }.frame(height: 70).accessibilityLabel("Live power flow from adapter and battery to the Mac")
    }
}
