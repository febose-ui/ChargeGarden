import Foundation
import SwiftUI
import AppKit

// Headless verification harness: links the app sources but never creates an
// NSApplication, window, status item or view host, and only writes to temp files.
// Run through scripts/check-headless.sh.
func automationURLRoundTrip() {
    for action in CareAction.allCases {
        let target = action.needsTarget ? 37 : 80
        let request = AutomationRequest(action: action, target: target)
        guard let decoded = try? AutomationRequest(url: request.url) else {
            expect(false, "URL round-trip decodes \(action.rawValue)")
            continue
        }
        expect(decoded.action == action && decoded.target == target, "URL round-trip preserves \(action.rawValue)")
    }
    expect((try? AutomationRequest(url: URL(string: "chargegarden://action?name=nope")!)) == nil, "an unknown action is rejected")
    expect((try? AutomationRequest(url: URL(string: "chargegarden://action?name=setLimit&target=101")!)) == nil, "a target outside 20...100 is rejected")
    expect((try? AutomationRequest(url: URL(string: "chargegarden://action?name=setLimit")!)) == nil, "a target action without a target is rejected")
    expect((try? AutomationRequest(url: URL(string: "other://action?name=setLimit&target=80")!)) == nil, "another scheme is rejected")
}


@MainActor func scheduleListModel() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-schedules-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temp) }
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    let url = temp.appendingPathComponent("state.json")
    let helper = RefusingHelper()
    let model = BatteryModel(backend: helper, store: StateStore(url: url), startPolling: false)
    var task = ScheduledTask()
    task.name = "Weekday top up"; task.action = .topUp; task.repeatRule = .weekly; task.weekdays = [2, 6]; task.catchUp = true
    model.saveSchedule(task)
    expect(model.schedule(id: task.id)?.name == "Weekday top up", "the schedule list lookup uses the saved task")
    expect(task.actionSummary == "Top up to 100%", "the schedule action summary omits a target when none is needed")
    var targeted = ScheduledTask(); targeted.action = .discharge; targeted.target = 55
    expect(targeted.actionSummary == "Discharge to · 55%", "the schedule action summary includes a needed target")
    expect(task.repeatSummary.contains("Weekly"), "weekly schedules name their repeat rule")
    expect(task.repeatSummary.contains(CopyCalendar.current.shortWeekdaySymbols[1]) && task.repeatSummary.contains(CopyCalendar.current.shortWeekdaySymbols[5]), "weekly schedules list their selected weekdays")
    CopyText.setPreference("portuguese")
    expect(task.repeatSummary == "Semanalmente · seg., sex.", "weekly schedules use the copy language's weekday names — \(task.repeatSummary)")
    CopyText.setPreference("system")
    expect(task.catchUpSummary == "Catches up once", "catch-up is visible in the row model")
    expect(model.setScheduleEnabled(false, id: task.id), "the model can disable a schedule row")
    expect(model.schedule(id: task.id)?.enabled == false, "the disabled state is visible to the row")
    expect((try? StateStore(url: url).load().schedules.first?.enabled) == false, "the disabled state is persisted")
    let missing = UUID()
    expect(!model.setScheduleEnabled(true, id: missing), "a missing schedule row is reported rather than recreated")
    expect(model.state.schedules.count == 1, "a missing schedule toggle does not alter the list")
    expect(helper.calls.isEmpty, "schedule list edits never touch the helper")
}


func widgetOrderProperties() {
    var rng = SplitMix64(state: 0x0DDE5)
    let catalog = ["a", "b", "c", "d", "e", "f"]
    for _ in 0..<1000 {
        var order = catalog.shuffled(using: &rng)
        order += order.prefix(rng.int(0..<3)) // duplicates are possible in saved settings
        let allowed = Set(catalog.filter { _ in rng.int(0..<3) != 0 })
        let visible = WidgetOrder.visible(order, allowed: allowed)
        expect(Set(visible).count == visible.count, "visible widgets are unique")
        expect(visible.allSatisfy { allowed.contains($0) }, "visible widgets are allowed")
        expect(zip(visible, visible.dropFirst()).allSatisfy { (order.firstIndex(of: $0) ?? -1) < (order.firstIndex(of: $1) ?? -1) }, "visible keeps the saved order")
        guard let source = visible.first, let target = visible.last else { continue }
        for placement in [WidgetOrder.Placement.before, .atDestinationIndex] {
            guard let moved = WidgetOrder.moving(source, relativeTo: target, in: visible, placement: placement) else { continue }
            expect(Set(moved) == Set(visible) && moved.count == visible.count, "moving keeps every widget exactly once")
            if let sourceIndex = moved.firstIndex(of: source), let targetIndex = moved.firstIndex(of: target) {
                switch placement {
                case .before: expect(sourceIndex == targetIndex - 1, "drop before lands directly before the target")
                case .atDestinationIndex: expect(abs(sourceIndex - targetIndex) == 1, "drop on a card lands beside it")
                }
            }
        }
        expect(WidgetOrder.moving(source, relativeTo: source, in: visible, placement: .before) == nil, "moving onto itself changes nothing")
    }
}


func readoutStateMachine() {
    var rng = SplitMix64(state: 0x5EAD)
    let base = Date(timeIntervalSinceReferenceDate: 740_000_000)
    for _ in 0..<500 {
        var readout = BatteryReadout()
        var lastShownKey: (Int, Date)?
        for _ in 0..<40 {
            let generation = max(0, readout.generation - rng.int(0..<3))
            let time = base.addingTimeInterval(Double(rng.int(0..<600)))
            switch rng.int(0..<3) {
            case 0:
                readout.note(rng.int(0..<2) == 0 ? .wake : .powerSource, at: time)
            default:
                var reading = BatterySnapshot()
                reading.available = rng.int(0..<3) != 0
                reading.percent = rng.int(0..<101)
                let before = readout.snapshot
                readout.record(reading, at: time, generation: generation)
                if readout.snapshot != before {
                    if let lastShownKey {
                        expect((generation, time) >= lastShownKey, "the shown sample never regresses (generation, then time)")
                    }
                    lastShownKey = (generation, time)
                    expect(reading.available, "only an available reading is ever shown")
                }
                if !reading.available {
                    expect(readout.snapshot == before, "an unavailable read never erases the shown sample")
                }
            }
            expect(readout.lastSuccessfulGeneration <= readout.generation, "a success never runs ahead of the transition generation")
            if readout.eventAwaitingRefresh != nil { expect(readout.lastSuccessfulGeneration < readout.generation, "an event is pending only until a post-event read succeeds") }
            let interval: TimeInterval = 10
            expect(readout.needsRetry(now: time, expectedInterval: interval) == (readout.lastAttemptFailed || readout.status(now: time, expectedInterval: interval) != .current), "retry matches the documented condition")
            var previousRank = -1
            for step in 0..<8 {
                let probe = time.addingTimeInterval(Double(step) * 30)
                let status = readout.status(now: probe, expectedInterval: interval)
                let rank = status == .current ? 0 : status == .delayed ? 1 : 2
                expect(rank >= previousRank, "freshness never improves as time advances")
                previousRank = rank
            }
        }
    }
}


func settingsMigration() throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-state-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temp) }
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    let url = temp.appendingPathComponent("state.json")
    let legacy: [String: Any] = ["preferences": ["menuPercentage": true, "menuHardware": true, "showFlow": false,
                                                "iconStyle": "ios", "rightClickAction": "pause", "popoverPreset": "dashboard", "theme": "dark"],
                                 "schedules": [], "history": []]
    try JSONSerialization.data(withJSONObject: legacy).write(to: url)
    let store = StateStore(url: url)
    let migrated = try store.load()
    expect(migrated.preferences.iconStyle == "battery", "the old iOS icon style migrates to Battery")
    expect(migrated.preferences.rightClickAction == "toggleCharging", "the old right-click pause action migrates")
    expect(migrated.preferences.menuItems == ["percentage", "hardware"], "the old menu toggles migrate to the item list")
    expect(migrated.preferences.hiddenWidgets.contains("flow"), "a hidden old widget stays hidden")
    expect(migrated.preferences.onboardingCompleted, "an old settings file skips onboarding")
    try store.save(migrated)
    let firstSave = try Data(contentsOf: url)
    try store.save(try store.load())
    let secondSave = try Data(contentsOf: url)
    expect(secondSave == firstSave, "loading and saving again changes nothing (migration is idempotent)")
    let persisted = try JSONSerialization.jsonObject(with: secondSave) as? [String: Any]
    let persistedPreferences = persisted?["preferences"] as? [String: Any] ?? [:]
    let removedKeys = ["menuPercentage", "menuHardware", "menuTemperature", "menuWatts", "showFlow", "showSpecs", "showActivity", "activityThreshold"]
    expect(removedKeys.allSatisfy { persistedPreferences[$0] == nil }, "migration-only settings keys are not written back")
    expect(persistedPreferences["menuItems"] != nil && persistedPreferences["hiddenWidgets"] != nil, "current list-based settings round-trip after migration")

    // Disposable backup/restore failure cases. A corrupt backup is rejected as a readable document;
    // recovery may replace it only after the exact original bytes are kept aside.
    let corruptURL = temp.appendingPathComponent("corrupt-backup.json")
    let corruptBytes = Data(#"{"preferences":{"target":75"#.utf8)
    try corruptBytes.write(to: corruptURL)
    let corruptStore = StateStore(url: corruptURL)
    expect((try? corruptStore.load()) == nil, "settings backup: corrupt backup is rejected")
    try corruptStore.save(SavedState())
    let corruptSidecars = try FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix("corrupt-backup.json.corrupt-") }
    expect(corruptSidecars.count == 1, "settings backup: corrupt existing file is kept aside before replacement")
    expect(corruptSidecars.first.map { (try? Data(contentsOf: $0)) == corruptBytes } == true, "settings backup: corrupt file bytes are preserved byte-for-byte")
    expect((try? corruptStore.load()) != nil, "settings backup: valid replacement is readable after keep-aside recovery")
    var restored = migrated
    restored.preferences.target = 85
    try StateStore(url: temp.appendingPathComponent("valid-backup.json")).save(restored, explicitlyReplacing: true)
    let backup = try StateStore(url: temp.appendingPathComponent("valid-backup.json")).load()
    expect(backup.preferences.target == 85 && backup.preferences.menuItems == migrated.preferences.menuItems,
           "settings backup: valid backup round-trips with migrated fields")
}


@MainActor func parserRobustness() {
    var rng = SplitMix64(state: 0xBADF00D)
    let batteryKeys = ["CurrentCapacity", "IsCharging", "ExternalConnected", "AppleRawExternalConnected", "FullyCharged", "NominalChargeCapacity", "DesignCapacity", "CycleCount", "AppleRawMaxCapacity", "AppleRawCurrentCapacity", "BatteryHealth", "Temperature", "Voltage", "Amperage", "PowerTelemetryData", "AdapterDetails"]
    func anyValue() -> Any {
        switch rng.int(0..<7) {
        case 0: return rng.int(-1000..<1000)
        case 1: return rng.double() * 100_000 - 50_000
        case 2: return rng.int(0..<2) == 0
        case 3: return "unexpected text"
        case 4: return NSNull()
        case 5: return [Double.nan, Double.infinity, -Double.infinity][rng.int(0..<3)]
        default: return ["Watts": rng.int(-100..<500), "Name": "Adapter", "FwVersion": rng.int(0..<2) == 0 ? "1.2.3" : 7]
        }
    }
    for trial in 0..<800 {
        var values: [String: Any] = [:]
        for key in batteryKeys where rng.int(0..<3) != 0 { values[key] = anyValue() }
        let snapshot = BatterySnapshot.parse(values)
        expect((0...100).contains(snapshot.percent), "parsed percent stays in 0...100 (trial \(trial))")
        expect(snapshot.watts.isFinite, "parsed watts stay finite (trial \(trial))")
        expect(snapshot.voltage.isFinite && snapshot.adapterVoltage.isFinite && snapshot.adapterCurrent.isFinite && snapshot.adapterMaxWatts.isFinite,
               "parsed voltage and adapter values stay finite (trial \(trial))")
        expect((snapshot.adapterWatts ?? 0).isFinite && (snapshot.systemWatts ?? 0).isFinite && (snapshot.adapterLossWatts ?? 0).isFinite,
               "parsed power telemetry stays finite (trial \(trial))")
        expect(snapshot.temperature == nil || (-20...100).contains(snapshot.temperature!), "parsed temperature is plausible or absent (trial \(trial))")
        expect(snapshot.health >= 0 && snapshot.health <= 100, "parsed health stays in 0...100 (trial \(trial))")
        if let hardware = snapshot.hardwarePercent { expect((0...100).contains(hardware), "hardware percent stays in 0...100 (trial \(trial))") }
    }

    // Telemetry rows: encode/decode round-trip and legacy policy.
    for _ in 0..<300 {
        let point = TelemetryPoint(time: Date(timeIntervalSinceReferenceDate: rng.double() * 800_000_000), percent: rng.double() * 100, temperature: rng.int(0..<2) == 0 ? nil : rng.double() * 50,
                                   batteryWatts: rng.double() * 100 - 50, systemWatts: rng.int(0..<2) == 0 ? nil : rng.double() * 50,
                                   health: rng.int(0..<2) == 0 ? nil : rng.double() * 100, cycles: rng.int(0..<2) == 0 ? nil : rng.int(0..<2000),
                                   plugged: rng.int(0..<2) == 0)
        guard let data = try? JSONEncoder().encode(point), let decoded = try? JSONDecoder().decode(TelemetryPoint.self, from: data) else {
            expect(false, "a telemetry row round-trips"); continue
        }
        expect(decoded.time == point.time && decoded.percent == point.percent && decoded.temperature == point.temperature
               && decoded.batteryWatts == point.batteryWatts && decoded.systemWatts == point.systemWatts
               && decoded.health == point.health && decoded.cycles == point.cycles && decoded.plugged == point.plugged,
               "a telemetry row round-trips every field")
    }
    let legacyHealth = #"{"time":760000000,"percent":50,"batteryWatts":1,"health":0,"cycles":0}"#
    if let decoded = try? JSONDecoder().decode(TelemetryPoint.self, from: Data(legacyHealth.utf8)) {
        expect(decoded.health == nil && decoded.cycles == 0, "legacy zero health is absence while a zero cycle count stays measured")
    } else { expect(false, "a legacy telemetry row decodes") }

    // Daily rows: garbage JSON must throw or decode, never crash; a decoded row re-encodes.
    let dailyFragments: [[String: Any]] = [
        ["day": "2026-12-07"], ["day": "2026-12-07", "health": "bad"], ["day": 42],
        ["day": "2026-12-07", "capacity": -5, "cycles": -2, "measured": ["health", "nope"]],
        ["health": 90], ["day": "2026-12-07", "measured": 7]
    ]
    for fragment in dailyFragments {
        if let data = try? JSONSerialization.data(withJSONObject: fragment) {
            if let row = try? JSONDecoder().decode(DailyStat.self, from: data) {
                expect((try? JSONEncoder().encode(row)) != nil, "a decoded daily row re-encodes")
                expect(row.measured.count <= DailyStat.Measurement.allCases.count, "measured fields are a known subset")
            }
        }
    }

    // Unix socket HTTP parsing: arbitrary bytes either throw or produce a real status.
    for _ in 0..<500 {
        let length = rng.int(0..<200)
        var bytes: [UInt8] = []
        for _ in 0..<length { bytes.append(UInt8(rng.int(0..<256))) }
        let data = Data(bytes)
        if let response = try? UnixSocketHTTP.parse(data) {
            expect((100..<600).contains(response.status), "a parsed helper response has a real status code")
        }
    }
    // Chunked bodies decode correctly (built by hand, valid).
    let chunked = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n".utf8)
    expect((try? UnixSocketHTTP.parse(chunked))?.body == Data("hello world".utf8), "a chunked helper response decodes")

    // macOS charging policy: arbitrary plist bytes never crash the parser.
    for _ in 0..<300 {
        let length = rng.int(0..<200)
        var bytes: [UInt8] = []
        for _ in 0..<length { bytes.append(UInt8(rng.int(0..<256))) }
        _ = MacOSChargePolicy.parse(Data(bytes), bootSession: nil)
    }

    // Tolerant helper JSON: missing and wrongly typed fields keep their defaults.
    let gardenGarbage: [[String: Any]] = [["version": "three"], ["version": 4, "topUp": "yes"], [:], ["heatEnabled": NSNull(), "maxTemperature": "hot"]]
    for fragment in gardenGarbage {
        if let data = try? JSONSerialization.data(withJSONObject: fragment), let status = try? JSONDecoder().decode(GardenStatus.self, from: data) {
            expect(status.version >= 0 && status.maxTemperature.isFinite || status.maxTemperature == 35, "a tolerant helper decode keeps a usable version and temperature")
        } else { expect(false, "a tolerant helper decode accepts a partial object") }
    }

    // Menu bar layout: split preserves every item exactly once, percentage stays with the icon.
    for _ in 0..<300 {
        let count = rng.int(0..<8)
        let items = (0..<count).map { _ in ["percentage", "power", "temperature", "cycles", "health", "remaining"][rng.int(0..<6)] }
        let separate = rng.int(0..<2) == 0
        let layout = MenuBarLayout.split(items, separate: separate)
        if separate {
            expect(layout.main.filter { $0 != "percentage" }.isEmpty, "only the percentage stays beside the main icon")
            expect(layout.main + layout.own == items.filter { $0 == "percentage" } + items.filter { $0 != "percentage" }, "split keeps every item exactly once")
        } else {
            expect(layout.main == items && layout.own.isEmpty, "one shared item keeps the whole list in order")
        }
    }

    // Sailing band: a real range below 100, or nothing.
    for _ in 0..<300 {
        let upper = rng.double() * 120
        let delta = rng.int(-2..<40)
        if let band = SailingBand.range(upper: upper, delta: delta) {
            expect(delta > 0 && upper < 100 && band.lowerBound == max(20, upper - Double(delta)) && band.lowerBound < band.upperBound, "a sailing band is a real range")
        } else {
            expect(delta <= 0 || upper >= 100 || max(20, upper - Double(delta)) >= upper, "no sailing band without a real range")
        }
    }

    // Status copy stays consistent with the state it describes.
    for _ in 0..<800 {
        var inputs = ChargePolicy.Inputs(percent: rng.int(0..<101), charging: rng.int(0..<2) == 0,
                                         physicalAdapter: rng.int(0..<2) == 0, externalPower: rng.int(0..<2) == 0,
                                         batteryWatts: rng.double() * 100 - 50, limit: rng.int(20..<101), sailingDelta: rng.int(0..<10))
        inputs.topUp = rng.int(0..<2) == 0; inputs.heatHeld = rng.int(0..<2) == 0; inputs.paused = rng.int(0..<2) == 0
        inputs.discharging = rng.int(0..<2) == 0; inputs.calibrating = rng.int(0..<2) == 0; inputs.helperAvailable = rng.int(0..<2) == 0
        inputs.available = rng.int(0..<2) == 0; inputs.sourceKnown = rng.int(0..<2) == 0; inputs.chargingKnown = rng.int(0..<2) == 0
        let text = ChargePolicy.explanation(inputs)
        if text.contains("At your \(inputs.limit)% limit") { expect(inputs.percent == inputs.limit, "the 'at your limit' sentence needs a measured level at the limit") }
        if text.contains("Above your \(inputs.limit)% limit") { expect(inputs.percent > inputs.limit, "the 'above your limit' sentence needs a level above it") }
        if text.contains("Charging to your \(inputs.limit)% limit.") { expect(inputs.chargingKnown && inputs.charging && inputs.limit < 100, "the charging sentence needs explicit charging below 100") }
        if text.contains("Sailing:") { expect(ChargePolicy.sailingActive(inputs), "the sailing sentence needs an active sailing band") }
        expect(!text.isEmpty, "every state has a sentence")
    }
}

// Invariants the app's arithmetic relies on but no check pinned yet: exposure splits every
// recorded hour, sessions never overlap, a widget move is a permutation that lands where it was
// dropped, availability-flagged telemetry rows reach a stable encoding, and a hostile IOKit
// dictionary can only produce plausible values.
