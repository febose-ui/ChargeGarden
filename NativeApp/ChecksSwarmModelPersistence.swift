// Headless persistence regressions: damaged history is recovered from, but the original bytes
// are always kept beside the file before the live writer can replace them. Disposable files only.
#if SELF_TEST
import Foundation

@MainActor func swarmModelPersistenceChecks() async {
    func temporary(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cg-swarm-persist-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    func quarantines(in directory: URL, original: String) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(original + ".corrupt-") }
    }

    // Telemetry: a truncated array is repaired through complete rows, and the damaged original
    // is copied aside before normal operation can rewrite the main file.
    do {
        let directory = temporary("telemetry")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("telemetry.json")
        let now = Date()
        let rows = [TelemetryPoint(time: now.addingTimeInterval(-120), percent: 70, temperature: nil, batteryWatts: -8,
                                   systemWatts: nil, batteryWattsAvailable: true, health: nil, cycles: nil,
                                   healthAvailable: false, cyclesAvailable: false, plugged: false)]
        var text = String(data: try! JSONEncoder().encode(rows), encoding: .utf8)!
        text = String(text.dropLast(1)) + ",{\"time\":"
        try! Data(text.utf8).write(to: file)
        let history = TelemetryHistory(file: file)
        var recovered = false
        for _ in 0..<200 {
            if !history.points.isEmpty, !quarantines(in: directory, original: "telemetry.json").isEmpty { recovered = true; break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        expect(recovered, "persistence: truncated telemetry recovers complete rows and quarantines the original")
        let reread = (try? Data(contentsOf: file)).flatMap { String(data: $0, encoding: .utf8) }
        expect(reread == text, "persistence: telemetry recovery never edits the damaged original in place")
    }

    // Daily history: one wrong-typed row loses only that row, while the multi-year original is
    // kept aside. The valid neighbouring row still loads.
    do {
        let directory = temporary("daily")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("daily-stats.json")
        let valid = DailyStat(day: "2026-12-01", health: 91, capacity: 4_500, cycles: 300, designCapacity: 5_000)
        let validObject = try! JSONSerialization.jsonObject(with: JSONEncoder().encode([valid])) as! [Any]
        let corrupt: [String: Any] = ["day": "2026-12-02", "health": "bad", "capacity": 4500, "cycles": 301, "designCapacity": 5000]
        let data = try! JSONSerialization.data(withJSONObject: validObject + [corrupt])
        try! data.write(to: file)
        let store = DailyStatsStore(url: file)
        expect(store.entries.map(\.day) == ["2026-12-01"] && !quarantines(in: directory, original: "daily-stats.json").isEmpty,
               "persistence: a corrupt daily row is skipped and the original multi-year file is quarantined")
    }

    // Milestones: malformed bytes are not silently replaced by the next observation; the exact
    // original remains available beside the rewritten atomic file.
    do {
        let directory = temporary("milestones")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("milestones.json")
        try! Data("not json".utf8).write(to: file)
        let milestones = BatteryMilestones(url: file)
        var full = BatterySnapshot()
        full.available = true
        full.percent = 100
        full.full = true
        milestones.observe(full, now: Date())
        expect(!quarantines(in: directory, original: "milestones.json").isEmpty,
               "persistence: malformed milestones are quarantined before replacement")
    }
}
#endif
