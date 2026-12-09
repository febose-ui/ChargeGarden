import Foundation
import SwiftUI
import AppKit

@MainActor func dailyRecordFuzz() {
    var rng = SplitMix64(state: 0xD4117)
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-daily-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temp) }
    let store = DailyStatsStore(url: temp.appendingPathComponent("daily.json"))
    let base = Date(timeIntervalSinceReferenceDate: 750_000_000)
    for _ in 0..<600 {
        var reading = BatterySnapshot()
        reading.available = true
        reading.design = 4600
        reading.rawMaximumCapacity = rng.int(0..<2) == 0 ? 3700 : 0
        reading.capacity = rng.int(0..<2) == 0 ? 3600 : 0
        reading.cycles = rng.int(0..<1200)
        reading.cycleCountAvailable = rng.int(0..<2) == 0
        let clock = base.addingTimeInterval(Double(rng.int(0..<40) - 20) * 86400)
        store.record(reading, now: clock)
        expect(store.entries.count <= 730, "the daily record respects retention")
        expect(zip(store.entries, store.entries.dropFirst()).allSatisfy { $0.day < $1.day }, "the daily record stays sorted and unique")
    }
}

@MainActor func scheduleDateFuzz() {
    var rng = SplitMix64(state: 0x5CED)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let base = Date(timeIntervalSinceReferenceDate: 720_000_000)
    func matches(_ candidate: Date, _ task: ScheduledTask) -> Bool {
        let day = calendar.startOfDay(for: candidate)
        let weekday = calendar.component(.weekday, from: candidate)
        let time = calendar.dateComponents([.hour, .minute], from: task.start)
        let candidateTime = calendar.dateComponents([.hour, .minute], from: candidate)
        guard candidateTime.hour == time.hour && candidateTime.minute == time.minute else { return false }
        switch task.repeatRule {
        case .once: return false
        case .daily: return true
        case .weekdays: return (2...6).contains(weekday)
        case .weekly:
            let selected = task.weekdays.isEmpty ? [calendar.component(.weekday, from: task.start)] : Array(task.weekdays)
            return selected.contains(weekday)
        case .fortnightly:
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: task.start), to: day).day ?? 0
            return days % 14 == 0
        case .monthly:
            let anchorDay = calendar.component(.day, from: task.start)
            let daysInMonth = calendar.range(of: .day, in: .month, for: candidate)?.count ?? 28
            return calendar.component(.day, from: candidate) == min(anchorDay, daysInMonth)
        case .yearly:
            let anchorDay = calendar.component(.day, from: task.start)
            let anchorMonth = calendar.component(.month, from: task.start)
            let daysInMonth = calendar.range(of: .day, in: .month, for: candidate)?.count ?? 28
            return calendar.component(.month, from: candidate) == anchorMonth && calendar.component(.day, from: candidate) == min(anchorDay, daysInMonth)
        }
    }
    func referenceNext(_ task: ScheduledTask, after date: Date) -> Date? {
        guard task.repeatRule != .once else { return nil }
        var day = calendar.startOfDay(for: date)
        for _ in 0..<(366 * 6) {
            let time = calendar.dateComponents([.hour, .minute], from: task.start)
            var components = calendar.dateComponents([.year, .month, .day], from: day)
            components.hour = time.hour; components.minute = time.minute; components.second = 0
            if let candidate = calendar.date(from: components), candidate > date, candidate >= task.start, matches(candidate, task) { return candidate }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return nil
    }
    let rules = RepeatRule.allCases
    for trial in 0..<1200 {
        var task = ScheduledTask()
        task.start = base.addingTimeInterval(Double(rng.int(0..<(3 * 365 * 86400))))
        task.repeatRule = rules[rng.int(0..<rules.count)]
        if rng.int(0..<2) == 0 { task.weekdays = Set((1...7).filter { _ in rng.int(0..<2) == 0 }) }
        let after = task.start.addingTimeInterval(Double(rng.int(0..<(2 * 365 * 86400))))
        let got = task.next(after: after, calendar: calendar)
        let want = referenceNext(task, after: after)
        func minuteKey(_ date: Date?) -> String? {
            date.map { value in
                let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: value)
                return "\(c.year!)-\(c.month!)-\(c.day!) \(c.hour!):\(c.minute!)"
            }
        }
        expect(minuteKey(got) == minuteKey(want), "next(after:) matches a brute-force day scan: \(task.repeatRule.rawValue) start=\(task.start) after=\(after) got=\(String(describing: got)) want=\(String(describing: want)) (trial \(trial))")
        if let got { expect(got > after, "next(after:) is strictly after the date (trial \(trial))") }
        let first = task.firstRun(now: after, calendar: calendar)
        expect(first >= after || task.repeatRule == .once, "firstRun is never in the past (trial \(trial))")
        if task.start > after { expect(first == task.start, "firstRun keeps a future start (trial \(trial))") }
    }
}
