import SwiftUI
import Charts
import AppKit

// Derived-series cache key and bounded memoization for TelemetryGraph. Kept separate from view state/body; behavior is unchanged.

extension TelemetryGraph {
    struct DerivedKey: Hashable {
        let historyID: ObjectIdentifier
        let revision: Int
        let kind: String
        let lower: TimeInterval
        let upper: TimeInterval
        let copyLanguage: String
        let temperatureFahrenheit: Bool
    }
    struct DerivedSeries {
        let window: TelemetryGraphWindow
        let points: [TelemetryPoint]
        let note: TelemetryChartNote?
    }
    /// Bounded memo of derived window/sample/note triples. Without it every republish re-scans
    /// and re-samples the whole raw window once for the chart and once for the note; a cache hit
    /// costs one dictionary lookup. Capped at 16 entries (five chart kinds times a few windows).
    static let derivedLock = NSLock()
    static var derivedCache: [DerivedKey: DerivedSeries] = [:]
    static var derivedOrder: [DerivedKey] = []
    static func cachedDerived(key: DerivedKey, compute: () -> DerivedSeries) -> DerivedSeries {
        derivedLock.lock()
        defer { derivedLock.unlock() }
        if let hit = derivedCache[key] { return hit }
        let value = compute()
        derivedCache[key] = value
        derivedOrder.append(key)
        if derivedOrder.count > 16 {
            let drop = derivedOrder.removeFirst()
            derivedCache.removeValue(forKey: drop)
        }
        return value
    }
    /// Test hook: checks clear the cache explicitly when they need a completely empty memo.
    static func clearDerivedCache() {
        derivedLock.lock()
        derivedCache = [:]; derivedOrder = []
        derivedLock.unlock()
    }
}
