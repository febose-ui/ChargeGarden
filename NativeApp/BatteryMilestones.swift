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
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(Record.self, from: data) {
            lastFullCharge = saved.lastFullCharge; saturated = saved.saturated
        }
    }
    func observe(_ battery: BatterySnapshot, now: Date = Date()) {
        guard battery.available else { return }
        let full = battery.percent == 100 && battery.full && !battery.charging && battery.watts <= 0.5 && battery.watts >= -0.5
        guard full != saturated else { return }
        saturated = full
        if full { lastFullCharge = now }
        if let data = try? JSONEncoder().encode(Record(lastFullCharge: lastFullCharge, saturated: saturated)) {
            do { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try data.write(to: url, options: .atomic) }
            catch { /* Monitoring continues; no historical timestamp is invented. */ }
        }
    }
}
