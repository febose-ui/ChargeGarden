import Foundation
import OSLog
import AppKit
import CoreAudio
import IOKit

@MainActor final class TelemetryHistory: ObservableObject {
    /// The slowest spacing the writer itself leaves between adjacent stored samples: background
    /// polling runs once a minute and history older than an hour is compacted to one point per
    /// minute. Visible sampling is faster. A much longer raw interval is a recording gap (the Mac
    /// slept or sampling stopped), not a sampling cadence.
    static let storedSampleSpacing: TimeInterval = 60
    /// Not @Published: graphs are only told about new samples while they are on screen.
    /// Visible publication is additionally coalesced. A five-second battery sample is far below
    /// the horizontal resolution of a 24-hour chart, but used to re-layout every dashboard graph;
    /// publishing every third-or-fourth sample preserves a live trend without a per-tick redraw.
    var visiblePublishInterval: TimeInterval = 15
    /// Three visible polls, bounded to 12–30 s: fast enough for a trend, slow enough to avoid
    /// re-laying out every historical chart for movement far below one pixel.
    static func visiblePublishInterval(pollInterval: TimeInterval) -> TimeInterval {
        min(30, max(12, pollInterval * 3))
    }
    /// Test clock for the coalescer. Production uses the wall clock.
    var publicationClock: () -> Date = { Date() }
    private var storage: [TelemetryPoint] = []
    var points: [TelemetryPoint] {
        get { storage }
        set {
            announceMutation()
            storage = newValue
            contentRevision += 1
        }
        // Yield unique storage directly. A willSet observer would keep the old
        // array alive and force a copy of the entire day on every append.
        _modify {
            announceMutation()
            defer { contentRevision += 1 }
            yield &storage
        }
    }

    private func announceMutation() {
        guard publishesChanges else { changedWhileHidden = true; return }
        let now = publicationClock()
        if now.timeIntervalSince(lastVisiblePublish) >= visiblePublishInterval {
            lastVisiblePublish = now
            changedWhileThrottled = false
            objectWillChange.send()
        } else {
            changedWhileThrottled = true
        }
    }

    /// Monotonic mutation count for memoized derived presentation. Unlike count+last-time it
    /// changes for compaction, restoration prepends and same-shape rewrites, so no stale chart
    /// series can survive any history edit.
    private(set) var contentRevision = 0
    private var changedWhileHidden = false
    private var changedWhileThrottled = false
    private var lastVisiblePublish = Date.distantPast
    var publishesChanges = true {
        didSet {
            guard publishesChanges && !oldValue && (changedWhileHidden || changedWhileThrottled) else { return }
            changedWhileHidden = false; changedWhileThrottled = false
            lastVisiblePublish = publicationClock()
            objectWillChange.send()
        }
    }
    struct ChargingSummary {
        let exposure: InsightsMath.Exposure?
        let sessions: [InsightsMath.ChargingSession]
    }
    private var summaryCache: (revision: Int, limit: Double, summary: ChargingSummary)?

    func chargingSummary(limit: Double, now: Date) -> ChargingSummary {
        // Once the last sample is in the past, neither calculation changes
        // until history or the limit changes. A clock rollback clips exposure
        // continuously, so bypass the cache while there are future samples.
        let complete = points.last.map { $0.time <= now } ?? true
        if complete, let cache = summaryCache, cache.revision == contentRevision, cache.limit == limit {
            return cache.summary
        }
        let summary = ChargingSummary(
            exposure: InsightsMath.exposure(points, limit: limit, now: now),
            sessions: InsightsMath.sessions(points, limit: 6, now: now)
        )
        if complete { summaryCache = (contentRevision, limit, summary) }
        return summary
    }

    /// Memo for the shared measured time-estimate rate window. The hero, Level chart and menu
    /// metric all ask for the same window after one telemetry mutation; caching by content revision
    /// and a five-second time bucket avoids three identical scans per refresh while keeping the
    /// estimate visibly live. A new sample, compaction or restored history bumps `contentRevision`.
    private var estimateRateCache: (revision: Int, windowMinutes: Int, bucket: TimeInterval, rates: BatteryTimeCalculation.RateWindow)?
#if SELF_TEST
    /// Exact recomputation count for cache regressions; absent from production builds.
    var estimateRateComputations = 0
#endif
    func timeEstimateRates(windowMinutes: Int, now: Date) -> BatteryTimeCalculation.RateWindow {
        let bucket = (now.timeIntervalSinceReferenceDate / 5).rounded(.down) * 5
        if let cache = estimateRateCache, cache.revision == contentRevision, cache.windowMinutes == windowMinutes, cache.bucket == bucket { return cache.rates }
        let rates = BatteryTimeCalculation.rates(points: points, windowMinutes: windowMinutes, now: now)
#if SELF_TEST
        estimateRateComputations += 1
#endif
        estimateRateCache = (contentRevision, windowMinutes, bucket, rates)
        return rates
    }

    /// True when an existing telemetry file could not be read at all. A readable damaged file is
    /// quarantined and recovered instead; this state prevents that I/O failure looking like “no
    /// readings were ever recorded”.
    @Published private(set) var loadFailed = false
    private nonisolated static let logger = Logger(subsystem: "local.chargegarden.app", category: "telemetry-history")
    private let file: URL
    /// Save/prune cadence lives in the same monotonic clock domain as sample spacing. These are
    /// elapsed-time policies, so wall-clock corrections must not pause or accelerate them.
    private var lastSaveMonotonic = ProcessInfo.processInfo.systemUptime
    private var lastPruneMonotonic: TimeInterval?
    var dirty = false
    private var saveRevision = 0
    /// Monotonic time of the latest accepted live sample. Wall-clock corrections must neither
    /// suppress real samples nor accelerate the writer cadence.
    private var lastSampleMonotonic: TimeInterval?
    private static let writer = DispatchQueue(label: "local.chargegarden.telemetry-writer", qos: .background)
    init(file: URL? = nil) {
        self.file = file ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ChargeGarden/telemetry.json")
        // Decode and compact the saved day of history off the main thread so launch stays lean.
        let file = self.file
        Task.detached(priority: .utility) {
            let data: Data
            do {
                data = try Data(contentsOf: file)
            } catch {
                if !Self.isMissingFile(error) {
                    Self.logger.error("Could not read telemetry history: \(error.localizedDescription, privacy: .private)")
                    await MainActor.run { [weak self] in self?.loadFailed = true }
                }
                return
            }
            let recovery = Self.recoveredPoints(from: data, now: Date())
            if recovery.damaged { _ = PersistenceRecovery.quarantine(file: file, data: data) }
            let compacted = recovery.points
            await MainActor.run { [weak self, compacted] in
                guard let self, !compacted.isEmpty else { return }
                // Keep samples taken while loading; only prepend older saved ones.
                let firstLive = self.points.first?.time ?? .distantFuture
                self.points = compacted.filter { $0.time < firstLive } + self.points
            }
        }
    }
    private nonisolated static func isMissingFile(_ error: Error) -> Bool {
        let nsError = error as NSError
        return (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError)
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT))
    }
    /// Decodes and bounds persisted history. A crash can only leave the old atomic file or a
    /// truncated new one; for the truncated case, keep every complete row before the damaged
    /// tail instead of discarding a whole day. Corruption inside an earlier row still fails the
    /// file honestly because guessing object boundaries there could resurrect malformed data.
    nonisolated static func savedPoints(from data: Data, now: Date) -> [TelemetryPoint] {
        recoveredPoints(from: data, now: now).points
    }
    /// Recovered points plus whether recovery had to repair or reject damaged input. Callers use
    /// the damage bit to quarantine the source bytes before a later atomic write replaces them.
    nonisolated static func recoveredPoints(from data: Data, now: Date) -> (points: [TelemetryPoint], damaged: Bool) {
        let decoder = JSONDecoder()
        var damaged = false
        let saved: [TelemetryPoint]
        if let direct = try? decoder.decode([TelemetryPoint].self, from: data) {
            saved = direct
        } else {
            damaged = true
            saved = repairedTail(data).flatMap { try? decoder.decode([TelemetryPoint].self, from: $0) } ?? []
        }
        let cutoff = now.addingTimeInterval(-86400)
        let compactCutoff = now.addingTimeInterval(-3600)
        let sorted = TelemetryChronology.normalized(saved.filter { $0.time > cutoff })
        var recent: [TelemetryPoint] = []
        recent.reserveCapacity(min(sorted.count, 2200))
        for point in sorted {
            if point.time >= compactCutoff || recent.last.map({ point.time.timeIntervalSince($0.time) >= 60 }) ?? true { recent.append(point) }
        }
        return (recent, damaged)
    }
    /// Removes incomplete final JSON objects and closes the array. Only the tail is repaired:
    /// the scanner tracks strings, escapes and object depth, so a brace inside a string can never
    /// be mistaken for the end of a row while damage in the middle is still not guessed.
    nonisolated static func repairedTail(_ data: Data) -> Data? {
        // Do not reject a trailing `]` here: truncating after a row's inner array (for example
        // the daily record's `measured` list) also leaves that character, and the outer array is
        // still incomplete. Valid arrays are decoded before repair is attempted anyway.
        guard let text = String(data: data, encoding: .utf8), text.first == "[" else { return nil }
        var inString = false
        var escaped = false
        var objectDepth = 0
        var lastCompleteRowEnd: String.Index?
        for index in text.indices {
            let character = text[index]
            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
                continue
            }
            if character == "\"" {
                inString = true
            } else if character == "{" {
                objectDepth += 1
            } else if character == "}" {
                objectDepth -= 1
                if objectDepth == 0 { lastCompleteRowEnd = index }
                if objectDepth < 0 { return nil }
            }
        }
        guard let close = lastCompleteRowEnd else { return nil }
        var repaired = String(text[...close])
        while repaired.last?.isWhitespace == true { repaired.removeLast() }
        if repaired.last == "," { repaired.removeLast() }
        return Data((repaired + "]").utf8)
    }
    /// Insert one live sample while preserving the array invariant every binary-search consumer
    /// relies on. The fast path is still O(1); only a backwards wall-clock correction walks the
    /// binary-search insertion point. An exact duplicate timestamp is replaced by the newer read
    /// rather than counted as a second measurement.
    private func insertChronological(_ point: TelemetryPoint) {
        if points.last.map({ $0.time < point.time }) ?? true {
            points.append(point)
            return
        }
        let index = firstIndex(atOrAfter: point.time)
        guard index < points.count, points[index].time == point.time else {
            points.insert(point, at: index)
            return
        }
        var end = index + 1
        while end < points.count && points[end].time == point.time { end += 1 }
        points.replaceSubrange(index..<end, with: [point])
    }

    /// Thins history older than `date` to one point per `spacing` seconds: the last hour keeps full
    /// detail, the rest of the day keeps ~1,400 points instead of up to 8,600.
    func compact(before date: Date, spacing: TimeInterval) {
        let end = firstIndex(atOrAfter: date)
        guard end > 1 else { return }
        // Most of the prefix was already compacted on the previous tick.
        // Leave it in place and only allocate when we actually drop a row.
        var firstDrop = 1
        while firstDrop < end,
              points[firstDrop].time.timeIntervalSince(points[firstDrop - 1].time) >= spacing {
            firstDrop += 1
        }
        guard firstDrop < end else { return }
        var last = points[firstDrop - 1].time
        var kept: [TelemetryPoint] = []
        for point in points[(firstDrop + 1)..<end] where point.time.timeIntervalSince(last) >= spacing {
            kept.append(point)
            last = point.time
        }
        points.replaceSubrange(firstDrop..<end, with: kept)
    }
    /// Binary search: index of the first point at or after `date` (points are time-ordered).
    func firstIndex(atOrAfter date: Date) -> Int {
        var low = 0, high = points.count
        while low < high { let mid = (low + high) / 2; if points[mid].time < date { low = mid + 1 } else { high = mid } }
        return low
    }
    /// Binary search: index of the first point after `date` (points are time-ordered). Used to
    /// close the averaging window at the caller's clock instead of including future timestamps.
    func firstIndex(after date: Date) -> Int {
        var low = 0, high = points.count
        while low < high { let mid = (low + high) / 2; if points[mid].time <= date { low = mid + 1 } else { high = mid } }
        return low
    }
    func append(_ snapshot: BatterySnapshot, minimumSpacing: TimeInterval = 5, at time: Date? = nil, monotonic: TimeInterval? = nil) {
        let now = time ?? Date()
        let monotonicNow = monotonic ?? ProcessInfo.processInfo.systemUptime
        guard snapshot.available, lastSampleMonotonic.map({ monotonicNow - $0 >= minimumSpacing }) ?? true else { return }
        // A level-only sample is available but has no health operands or CycleCount. Store that
        // as absence, not the model's 0 defaults: a zero would plot a false 0% health or
        // 0-cycle dip. A CycleCount IOKit actually reported as 0 is kept as a real zero.
        // The explicit flags keep that distinction; the encoder still writes the old numeric
        // health key so a previous build can decode the file (see TelemetryPoint's extension).
        insertChronological(.init(time: now, percent: Double(snapshot.percent), temperature: snapshot.temperature, batteryWatts: snapshot.batteryPowerReported ? snapshot.watts : 0, systemWatts: snapshot.systemWatts,
                                  batteryWattsAvailable: snapshot.batteryPowerReported,
                                  health: snapshot.healthAvailable ? Double(snapshot.maximumHealth) : nil,
                                  cycles: snapshot.cycleCountReported ? snapshot.cycles : nil,
                                  healthAvailable: snapshot.healthAvailable, cyclesAvailable: snapshot.cycleCountReported,
                                  plugged: snapshot.plugged))
        lastSampleMonotonic = monotonicNow
        dirty = true; saveRevision += 1
        // Points are time-ordered: drop expired ones from the front once a minute instead of
        // filtering the whole day on every sample.
        if monotonicNow - (lastPruneMonotonic ?? -.infinity) >= 60 {
            lastPruneMonotonic = monotonicNow
            let cutoff = now.addingTimeInterval(-86400)
            if let first = points.firstIndex(where: { $0.time > cutoff }), first > 0 { points.removeFirst(first) }
            compact(before: now.addingTimeInterval(-3600), spacing: Self.storedSampleSpacing)
        }
        // Persist every 10 minutes (and on sleep/quit) rather than rewriting the file each minute.
        if monotonicNow - lastSaveMonotonic >= 600 { save(monotonic: monotonicNow) }
    }
    func save(monotonic: TimeInterval? = nil) {
        guard dirty else { return }
        let snapshot = points, file = file, revision = saveRevision
        // Throttle from the attempt, not the success: a failing disk (or a sample landing while
        // the write runs) would otherwise re-encode and rewrite the whole day on every sample.
        // A failed batch stays dirty and is retried at the next interval, sleep or quit.
        lastSaveMonotonic = monotonic ?? ProcessInfo.processInfo.systemUptime
        Self.writer.async {
            guard let data = try? JSONEncoder().encode(snapshot) else {
                Self.logger.error("Could not encode telemetry history for saving")
                return
            }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
                // Only retire the dirty bit if nothing newer was appended while the write ran;
                // a failed write leaves it set so the next save (or flush) retries the batch.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.saveRevision == revision else { return }
                    self.dirty = false
                }
            } catch {
                // Leave dirty set: no sample is lost to a transient I/O failure.
                Self.logger.error("Could not save telemetry history: \(error.localizedDescription, privacy: .private)")
            }
        }
    }
    /// Blocks until the pending history is written; used when the app quits. A failed write keeps
    /// the data dirty so a later call can retry instead of silently dropping the batch.
    func flush() {
        guard dirty else { return }
        let snapshot = points, file = file
        var succeeded = false
        Self.writer.sync {
            guard let data = try? JSONEncoder().encode(snapshot) else {
                Self.logger.error("Could not encode telemetry history for flushing")
                return
            }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
                succeeded = true
            } catch {
                // Keep dirty so the next save retries.
                Self.logger.error("Could not flush telemetry history: \(error.localizedDescription, privacy: .private)")
            }
        }
        if succeeded { dirty = false; lastSaveMonotonic = ProcessInfo.processInfo.systemUptime }
    }
    /// Battery-only runtime estimate (hours). "Current" uses the latest snapshot's own
    /// percent/capacity/voltage; the averaging modes keep the existing window semantics and take
    /// the state of charge from the newest sample inside that window. Timestamps after `now` are
    /// outside the window, so a clock jump or a corrupt future row cannot contribute. Missing or
    /// contradictory readings return an explicit unavailable case instead of a guessed rate.
    func runtimeEstimate(snapshot: BatterySnapshot, averagingMinutes: Int, now: Date = Date()) -> BatteryRuntimeEstimate {
        let basis: BatteryRuntimeEstimate.Basis = averagingMinutes == 0 ? .currentSnapshot : .average(minutes: averagingMinutes)
        guard snapshot.available else { return .unavailable(.noBatteryReading, basis: basis) }
        guard snapshot.capacity > 0, snapshot.voltage.isFinite, snapshot.voltage > 0 else {
            return .unavailable(.incompleteBatteryReading, basis: basis)
        }
        let watts: Double
        let percent: Double
        if averagingMinutes == 0 {
            guard (1...100).contains(snapshot.percent) else { return .unavailable(.noCurrentStateOfCharge, basis: basis) }
            guard let current = snapshot.consumptionWatts else { return .unavailable(.noMeasuredConsumption, basis: basis) }
            watts = current
            percent = Double(snapshot.percent)
        } else {
            // An average needs readings inside the window and a state of charge from that same
            // window; a stale point plus one current wattage would be a mislabelled "Current".
            let start = firstIndex(atOrAfter: now.addingTimeInterval(-Double(averagingMinutes) * 60))
            let end = firstIndex(after: now)
            guard start < end else { return .unavailable(.noSamplesInWindow, basis: basis) }
            let samples = points[start..<end]
            let consumption = samples.compactMap(\.consumptionWatts)
            guard !consumption.isEmpty else { return .unavailable(.noMeasuredConsumptionInWindow, basis: basis) }
            guard let latest = samples.last, latest.percent.isFinite, (1...100).contains(latest.percent) else {
                return .unavailable(.noStateOfChargeInWindow, basis: basis)
            }
            watts = consumption.reduce(0, +) / Double(consumption.count)
            percent = latest.percent
        }
        let hours = Double(snapshot.capacity) / 1000 * snapshot.voltage * percent / 100 / watts
        guard watts.isFinite, watts > MeasuredConsumption.minimumWatts, hours.isFinite, hours > 0 else {
            return .unavailable(.noMeasuredConsumption, basis: basis)
        }
        return .hours(hours, basis: basis)
    }
}
struct EnergyProcess: Decodable, Equatable {
    var pid: Int32
    var name: String
    var impact: Double
}
