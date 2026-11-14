import SwiftUI
import AppKit

extension BatteryModel {
    var accentColor: Color { switch state.preferences.accent { case "blue": return .cyan; case "orange": return .orange; case "purple": return .purple; default: return Color(red: 0.54, green: 0.85, blue: 0.61) } }
}
struct ChargeGardenView: View {
    @ObservedObject var model: BatteryModel
    var menu = false
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "leaf.fill").font(.title).foregroundStyle(model.accentColor)
                VStack(alignment: .leading) { Text("ChargeGarden").font(.title2.bold()); Text("Battery care, on your terms.").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button { Task { await model.refresh() } } label: { Image(systemName: "arrow.clockwise") }.help("Refresh battery status")
            }.padding(20)
            Picker("Section", selection: $model.selectedTab) {
                Text("Dashboard").tag("dashboard"); Text("Battery care").tag("care"); Text("Automation").tag("automation"); Text("Appearance").tag("appearance")
            }.pickerStyle(.segmented).padding(.horizontal, 20).padding(.bottom, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: model.state.preferences.compact ? 12 : 20) {
                    if model.selectedTab == "dashboard" { Dashboard(model: model) }
                    if model.selectedTab == "care" { CareSettings(model: model) }
                    if model.selectedTab == "automation" { AutomationSettings(model: model) }
                    if model.selectedTab == "appearance" { AppearanceSettings(model: model) }
                }.padding(.horizontal, 20).padding(.bottom, 20)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if !model.gardenReady {
                    HStack {
                        Text(model.ready ? "The new features need an updated helper." : "Install the system helper to control charging.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(model.ready ? "Update helper" : "Install helper") { Task { await model.install() } }.disabled(model.busy || !model.battery.available)
                    }
                }
                HStack(alignment: .top) {
                    Image(systemName: model.ready ? "checkmark.circle.fill" : "info.circle").foregroundStyle(model.ready ? model.accentColor : .secondary)
                    Text(model.message).font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).lineLimit(4)
                }
                HStack {
                    Text(model.ready ? "Helper · \(model.capabilities.chargeControlMode)" : "Monitoring only").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button("Battery settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.battery")!) }
                    Button("Quit") { NSApplication.shared.terminate(nil) }
                }.font(.caption).buttonStyle(.borderless)
            }.padding(16)
        }
        .frame(width: menu ? 520 : 700, height: menu ? 740 : 790)
        .background(model.state.preferences.theme == "light" ? Color(nsColor: .windowBackgroundColor) : Color(red: 0.055, green: 0.075, blue: 0.065))
        .preferredColorScheme(model.state.preferences.theme == "light" ? .light : .dark)
        .tint(model.accentColor)

    }
}
struct CareCard<Content: View>: View {
    var title: String
    var symbol: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol).font(.headline)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
    }
}
struct Dashboard: View {
    @ObservedObject var model: BatteryModel
    @State private var confirmDischarge = false
    @State private var confirmCalibration = false
    @State private var quitProcess: ActiveProcess?
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
        HStack(spacing: 28) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 10)
                Circle().trim(from: 0, to: CGFloat(model.battery.percent) / 100).stroke(model.accentColor, style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
                VStack { Text(model.battery.available ? "\(model.battery.percent)%" : "—").font(.system(size: 34, weight: .medium, design: .rounded)); Image(systemName: model.menuSymbol).foregroundStyle(model.accentColor) }
            }.frame(width: 122, height: 122)
            VStack(alignment: .leading, spacing: 8) {
                Text(model.statusTitle).font(.title3.weight(.semibold))
                Text(model.battery.physicalAdapter ? "Power adapter connected" : "Running on battery").font(.caption).foregroundStyle(.secondary)
                Text(String(format: "%+.1f W  ·  ", model.battery.watts) + model.temperatureText).font(.system(.caption, design: .monospaced)).foregroundStyle(model.accentColor)
                if model.care?.topUp == true { Text("Your \(model.care?.restoreLimit ?? 80)% limit returns after a full charge.").font(.caption).foregroundStyle(.secondary) }
            }
        }.padding(.vertical, 8)
        CareCard(title: "Charge limit", symbol: "battery.75percent") {
            HStack { Text("Target"); Spacer(); Text("\(Int(model.limit))%").font(.title.monospacedDigit()).foregroundStyle(model.accentColor) }
            Slider(value: $model.limit, in: 20...100, step: 1).accessibilityLabel("Charge limit")
            HStack {
                ForEach([50, 60, 80, 90, 100], id: \.self) { value in Button("\(value)%") { model.limit = Double(value) }.buttonStyle(.bordered) }
                Spacer()
                Button("Apply") { Task { await model.run(.init(action: .setLimit, target: Int(model.limit))) } }.buttonStyle(.borderedProminent).disabled(!model.ready || model.busy || model.calibrationActive)
            }
            let delta = model.config["lowerLimitDelta"] as? Int ?? 0
            if delta > 0 { Text("Sailing range: \(max(0, model.state.preferences.target - delta))–\(model.state.preferences.target)%").font(.caption).foregroundStyle(.secondary) }
        }
        HStack {
            Button { Task { await model.run(.init(action: .topUp)) } } label: { Label("Top up to 100%", systemImage: "bolt.fill").frame(maxWidth: .infinity) }.disabled(!model.gardenReady || model.calibrationActive)
            Button { confirmDischarge = true } label: { Label("Discharge to target", systemImage: "arrow.down.circle").frame(maxWidth: .infinity) }.disabled(!model.gardenReady || !model.capabilities.adapterControl || model.calibrationActive)
        }.buttonStyle(.bordered).controlSize(.large).disabled(model.busy)
        HStack {
            Button(model.care?.paused == true ? "Resume charging" : "Pause charging") { Task { await model.run(.init(action: model.care?.paused == true ? .resume : .pause)) } }.disabled(!model.gardenReady || !model.directControl || model.busy || model.calibrationActive)
            Spacer()
            Button("Cancel top-up / discharge") { Task { await model.run(.init(action: .resume)) } }.disabled(!model.gardenReady || model.busy || model.calibrationActive)
        }.font(.caption)
        if model.state.preferences.showFlow { PowerFlowView(model: model) }
        if model.state.preferences.showSpecs { BatterySpecsView(model: model) }
        CareCard(title: "Calibration", symbol: "arrow.triangle.2.circlepath") {
            Text(model.calibration["message"] as? String ?? "A guided discharge, full charge, hold, and return to your charge limit.").font(.caption).foregroundStyle(.secondary)
            if model.calibrationActive {
                Text(model.calibration["phase"] as? String ?? "").font(.headline)
                HStack {
                    Button((model.calibration["paused"] as? Bool ?? false) ? "Resume" : "Pause") { Task { await model.backendSetting(["calibration", (model.calibration["paused"] as? Bool ?? false) ? "resume" : "pause"]) } }
                    Button("Cancel calibration") { Task { await model.backendSetting(["calibration", "cancel"]) } }
                }.disabled(model.busy)
            } else {
                Button("Start calibration…") { confirmCalibration = true }.disabled(!model.ready || !model.capabilities.calibration || model.busy)
            }
        }
        if model.state.preferences.showActivity {
            CareCard(title: "Apps using CPU", symbol: "waveform.path.ecg") {
                Text("CPU activity is a useful clue to power use; this is not macOS Energy Impact.").font(.caption).foregroundStyle(.secondary)
                if model.processes.isEmpty { Text("No apps above your activity threshold.").font(.caption).foregroundStyle(.secondary) }
                ForEach(model.processes) { process in
                    HStack { Text(process.name).lineLimit(1); Spacer(); Text(String(format: "%.1f%% CPU", process.cpu)).monospacedDigit(); if process.canQuit { Button("Quit…") { quitProcess = process } } }.font(.caption)
                }
            }
        }
        }
        .alert("Discharge to \(Int(model.limit))%?", isPresented: $confirmDischarge) {
            Button("Cancel", role: .cancel) {}
            Button("Discharge") { Task { await model.run(.init(action: .discharge, target: Int(model.limit))) } }
        } message: { Text("The helper will switch to battery power until the target is reached, then restore the adapter. Lid-closed operation depends on macOS sleep behavior.") }
        .alert("Start a full calibration cycle?", isPresented: $confirmCalibration) {
            Button("Cancel", role: .cancel) {}
            Button("Start calibration") { Task { await model.run(.init(action: .calibration)) } }
        } message: { Text("This can take several hours. Keep the power adapter connected. Calibration temporarily takes control of charge limits and restores them when complete or cancelled.") }
        .alert("Quit \(quitProcess?.name ?? "app")?", isPresented: Binding(get: { quitProcess != nil }, set: { if !$0 { quitProcess = nil } })) {
            Button("Cancel", role: .cancel) { quitProcess = nil }
            Button("Quit app") { if let process = quitProcess { NSRunningApplication(processIdentifier: process.id)?.terminate() }; quitProcess = nil }
        } message: { Text("The app may ask you to save open work.") }
    }
}
struct PowerFlowView: View {
    @ObservedObject var model: BatteryModel
    func watts(_ value: Double?) -> String { value.map { String(format: "%.1f W", $0) } ?? "Unavailable" }
    var body: some View {
        CareCard(title: "Power flow", symbol: "point.3.connected.trianglepath.dotted") {
            PowerRibbonDiagram(adapter: model.battery.adapterWatts, battery: model.battery.watts, system: model.battery.systemWatts, accent: model.accentColor)
            HStack(spacing: 12) {
                VStack { Image(systemName: model.battery.plugged ? "powerplug.fill" : "battery.75percent"); Text(model.battery.plugged ? "Adapter" : "Battery").font(.caption); Text(watts(model.battery.plugged ? model.battery.adapterWatts : abs(model.battery.watts))).font(.headline) }.frame(maxWidth: .infinity)
                Image(systemName: "arrow.right").foregroundStyle(model.accentColor)
                VStack(alignment: .leading, spacing: 12) {
                    Label("Mac · " + watts(model.battery.systemWatts), systemImage: "laptopcomputer")
                    Label("Battery · " + String(format: "%+.1f W", model.battery.watts), systemImage: "battery.75percent")
                }.font(.caption).frame(maxWidth: .infinity)
            }.padding(.vertical, 4)
            if let loss = model.battery.adapterLossWatts, model.battery.plugged {
                HStack { Text("Charger conversion loss").foregroundStyle(.secondary); Spacer(); Text(watts(loss)).monospacedDigit() }.font(.caption)
            }
            if let soc = model.socPower {
                Divider()
                HStack { Text("Inside the chip").font(.caption.weight(.semibold)); Spacer(); Text(watts(soc.total)).font(.caption.weight(.semibold)).monospacedDigit() }
                ForEach(soc.rows.filter { $0.1 >= 0.05 }, id: \.0) { row in
                    HStack { Text(row.0).foregroundStyle(.secondary); Spacer(); Text(String(format: "%.2f W", row.1)).monospacedDigit() }.font(.caption)
                }
            } else if !model.socSampler.knownUnavailable {
                Text("Measuring chip power…").font(.caption).foregroundStyle(.secondary)
            }
            Text("Live readings from the battery controller and Apple silicon energy counters. Positive battery watts means charging; negative means discharging. Chip power is measured while this card is on screen.").font(.caption2).foregroundStyle(.secondary)
        }
    }
}
struct BatterySpecsView: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        CareCard(title: "Battery specifications", symbol: "chart.bar.xaxis") {
            Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 12) {
                GridRow { spec("Health", "\(model.battery.health)%"); spec("Cycles", "\(model.battery.cycles)"); spec("Temperature", model.temperatureText) }
                GridRow { spec("Hardware charge", model.battery.hardwarePercent.map { String(format: "%.1f%%", $0) } ?? "—"); spec("Voltage", String(format: "%.2f V", model.battery.voltage)); spec("Full capacity", "\(model.battery.capacity) mAh") }
            }
        }
    }
    func spec(_ title: String, _ value: String) -> some View { VStack(alignment: .leading, spacing: 4) { Text(title).font(.caption2).foregroundStyle(.secondary); Text(value).font(.system(.body, design: .rounded).weight(.medium)) }.frame(maxWidth: .infinity, alignment: .leading) }
}
