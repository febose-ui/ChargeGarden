import Foundation
import Combine

// Records an observed saturation event, never guesses a historical charge date.
@MainActor final class BatteryMilestones: ObservableObject {
    private struct Record: Codable {
        var lastFullCharge: Date?
        var saturated = false
    }
    @Published private(set) var lastFullCharge: Date?
    private var saturated = false
    private let url: URL
    init(url: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ChargeGarden/battery-milestones.json")) {
        self.url = url
        if let data = try? Data(contentsOf: url), !data.isEmpty {
            if let saved = try? JSONDecoder().decode(Record.self, from: data) {
                // A future timestamp is clock-jump evidence, not an observed future event. Keep the
                // file untouched but do not present it as fact; the next genuine saturation is still recorded.
                lastFullCharge = saved.lastFullCharge.flatMap { $0.timeIntervalSinceNow <= 60 ? $0 : nil }
                saturated = saved.saturated
            } else {
                _ = PersistenceRecovery.quarantine(file: url, data: data)
            }
        }
    }
    func observe(_ battery: BatterySnapshot, now: Date = Date()) {
        guard battery.available else { return }
        if let lastFullCharge, lastFullCharge.timeIntervalSince(now) > 60 { self.lastFullCharge = nil }
        // Match the helper's saturation signal (FullyCharged && !IsCharging). A Mac holding 100 %
        // often draws a small trickle, so a tight ±0.5 W window missed real full-charge events;
        // allow that trickle while still rejecting an actual discharge (negative power).
        let full = battery.percent == 100 && battery.full && !battery.charging && battery.watts <= 2.0 && battery.watts >= -0.5
        guard full != saturated else { return }
        saturated = full
        if full { lastFullCharge = now }
        if let data = try? JSONEncoder().encode(Record(lastFullCharge: lastFullCharge, saturated: saturated)) {
            do { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try data.write(to: url, options: .atomic) }
            catch { /* Monitoring continues; no historical timestamp is invented. */ }
        }
    }
}
