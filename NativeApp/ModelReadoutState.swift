import SwiftUI
import AppKit
import ServiceManagement

// Split from Model.swift (relay3 item 3): the shared battery-readout state machine, flight coalescing and freshness presentation.
extension BatteryModel {
    /// One read shared by every overlapping trigger (menu timer, popover retry, visibility refresh).
    /// It runs off the main actor so a slow provider cannot freeze either surface. `generation` is
    /// the transition generation at the moment the read began: a read that started before a wake
    /// or unplug event cannot clear that event when it completes.
    final class BatteryReadFlight {
        let generation: Int
        let startedAt: Date
        let startedMonotonic: TimeInterval
        let task: Task<BatterySnapshot, Never>
        /// Whether the surfaces have been told that this read is pending.
        var announced = false
        init(generation: Int, startedAt: Date, startedMonotonic: TimeInterval, reader: @escaping @Sendable () async -> BatterySnapshot) {
            self.generation = generation
            self.startedAt = startedAt
            self.startedMonotonic = startedMonotonic
            self.task = Task.detached(priority: .utility) { await reader() }
        }
    }

    /// True while the one shared provider read is pending. Both surfaces read this same value, so
    /// the popover control and the menu tooltip cannot disagree about whether a click registered.
    /// It is computed from the flight rather than stored, so overlapping triggers cannot leave a
    /// stale "refreshing" flag behind.
    var readoutRefreshing: Bool { inFlightRead != nil }

    #if SELF_TEST
    func showReadoutForChecks() {
        readoutVisibleForChecks = true
        visibleUI = true
        visibilityRevision += 1
        readoutRevision += 1
    }
    #endif

    func invalidateVisibleReadout() {
        guard uiVisible else { return }
        readoutRevision += 1
    }

    /// The pending state of the shared read changed. Both surfaces describe this one state:
    /// the menu bar redraws its tooltip and the visible popover invalidates its Retry control.
    func readoutRefreshStateChanged() {
        invalidateVisibleReadout()
        readoutDidChange?()
    }

    /// How long a routine read may stay pending before the surfaces mention it.
    static let quietReadDelay: Duration = .milliseconds(250)

    /// Tells the surfaces that a read is pending. A requested read, or one that starts while the
    /// readout is delayed or failed, is announced at once because Retry is on screen. A routine poll
    /// usually finishes within milliseconds, so announcing it would redraw every visible view twice
    /// per poll to flash "refreshing now"; it is mentioned only if it turns out to be slow.
    func announceRead(_ flight: BatteryReadFlight, background: Bool) {
        guard !flight.announced else { return }
        if !background || readoutNeedsRetry() {
            flight.announced = true
            readoutRefreshStateChanged()
        } else if uiVisible {
            Task { @MainActor [weak self, weak flight] in
                try? await Task.sleep(for: Self.quietReadDelay)
                guard let self, let flight, self.inFlightRead === flight, !flight.announced else { return }
                flight.announced = true
                self.readoutRefreshStateChanged()
            }
        }
    }

    /// Records a wake or power-source transition before the coalesced refresh runs. Until a
    /// successful reading post-dates it, both menu bar and popover must describe the old values
    /// as delayed rather than treating them as a new power state.
    func noteReadoutEvent(_ kind: BatteryReadoutEvent.Kind, at time: Date? = nil) {
        readout.note(kind, at: time ?? now(), monotonic: monotonicNow())
        // A pre-transition successful read is never reusable after wake or a power-source change,
        // even when it is still inside the short duplicate-read window.
        lastReusableRead = nil
        invalidateVisibleReadout()
        readoutDidChange?()
    }

    @discardableResult
    func recordBatterySnapshot(_ reading: BatterySnapshot, at time: Date? = nil, generation: Int? = nil, background: Bool = true, monotonic: TimeInterval? = nil) -> BatterySnapshot {
        readout.record(reading, at: time ?? now(), generation: generation, monotonic: monotonic ?? monotonicNow())
        let canonical = readout.snapshot
        if canonical != battery && (!background || uiVisible || canonical.menuFingerprint != battery.menuFingerprint) {
            battery = canonical
        }
        invalidateVisibleReadout()
        readoutDidChange?()
        return reading
    }

    /// Completes one shared provider flight and records whether its result may be reused by a
    /// duplicate automatic trigger. Failed and pre-transition reads deliberately clear the reusable
    /// value: they never masquerade as a fresh successful post-transition snapshot.
    func completeReadoutFlight(_ flight: BatteryReadFlight, reading: BatterySnapshot, background: Bool) {
        // Cleared before the result is published, so one publication carries both the new reading and
        // the end of the read. A caller that joined a flight and resumes after its owner has already
        // cleared it must not clear a newer read.
        if inFlightRead === flight { inFlightRead = nil }
        recordBatterySnapshot(reading, at: flight.startedAt, generation: flight.generation, background: background, monotonic: flight.startedMonotonic)
        let postTransition = flight.generation >= readout.generation
        lastReusableRead = reading.available && postTransition ? (monotonicNow(), reading) : nil
    }

    @discardableResult
    func refreshBatteryReadout(background: Bool = true, allowReuse: Bool = true) async -> BatterySnapshot {
#if SELF_TEST
        readoutEntries += 1
#endif
        var readsStarted = 0
        var lastReading = readout.snapshot
        while true {
            if let flight = inFlightRead {
                announceRead(flight, background: background)
                let reading = await flight.task.value
                lastReading = reading
                completeReadoutFlight(flight, reading: reading, background: background)
                if flight.generation >= readout.generation { return reading }
                continue
            }
            if allowReuse, let reusable = lastReusableRead {
                let age = monotonicNow() - reusable.uptime
                if age >= 0 && age <= Self.automaticReadoutReuseWindow { return reusable.snapshot }
            }
            guard readsStarted < 2 else { return lastReading }
            let flight = BatteryReadFlight(generation: readout.generation, startedAt: now(), startedMonotonic: monotonicNow(), reader: batteryReader)
            inFlightRead = flight
            announceRead(flight, background: background)
            readsStarted += 1
            let reading = await flight.task.value
            lastReading = reading
            completeReadoutFlight(flight, reading: reading, background: background)
            if flight.generation >= readout.generation { return reading }
        }
    }

    @discardableResult
    func requestBatteryRetry() -> Task<BatterySnapshot, Never>? {
#if SELF_TEST
        manualRetryRequests += 1
#endif
        guard !readoutRefreshing else { return nil }
        return Task { @MainActor in await self.retryBatteryRead() }
    }

    @discardableResult
    func retryBatteryRead() async -> BatterySnapshot {
        await refreshBatteryReadout(background: false, allowReuse: false)
    }

    func readoutStatus(now: Date? = nil) -> BatteryReadoutStatus {
        readout.status(now: now ?? self.now(), expectedInterval: pollInterval, monotonicNow: monotonicNow())
    }

    /// The latest refresh outcome, independent of the retained sample's age.
    var readoutAttempt: BatteryReadoutAttempt { readout.lastAttempt }

    var readoutAttemptFailed: Bool { readout.lastAttemptFailed }

    /// True only when the latest accepted battery-provider attempt affirmatively found no
    /// smart-battery service. A failed/unavailable laptop reading does not set this.
    var batteryHardwareMissing: Bool { readout.lastAttemptHardwareMissing }

    /// Presentation-only power source from the explicit availability/source/charging flags. It
    /// never feeds liveState, policy inputs or any action condition.
    var powerSourceReadout: PowerSourceReadout {
        PowerSourceReadout(available: battery.available, sourceKnown: battery.sourceKnown, charging: battery.charging,
                           chargingKnown: battery.chargingKnown, plugged: battery.plugged, batteryWatts: battery.watts,
                           hardwareMissing: batteryHardwareMissing,
                           lastKnown: battery.available && readoutAttemptFailed)
    }

    /// The one measured time estimate used by the hero, charts and menu bar. The rate is smoothed
    /// over the user's existing estimate window when enough telemetry exists; an instantaneous or
    /// thinly sampled rate is still useful, but every surface carries the same low-confidence marker.
    /// Missing power measurements return no estimate rather than falling back to a different oracle.
    func measuredTimeEstimate(snapshot: BatterySnapshot? = nil, now: Date? = nil) -> BatteryTimeCalculation.Estimate? {
        let clock = now ?? self.now()
        let rates = telemetry.timeEstimateRates(windowMinutes: state.preferences.remainingAverageMinutes, now: clock)
        // Fewer than three power-bearing samples cannot establish a trend. Current-only mode (0)
        // is explicitly instantaneous, while an average window with too little support is the
        // low-confidence state surfaced consistently by every estimate consumer.
        let lowConfidence = state.preferences.remainingAverageMinutes > 0 && rates.powerSamples < 3
        return BatteryTimeCalculation.estimate(snapshot: snapshot ?? battery, targetLimit: currentLimit,
                                               consumptionWatts: rates.consumptionWatts,
                                               chargeWatts: rates.chargeWatts,
                                               lowConfidence: lowConfidence)
    }

    /// Presentation-only system time estimate from the shared readout. It never reads the battery,
    /// starts a poll or feeds a policy/action; it only decides whether the retained OS value is
    /// live, last known, waiting for a post-event read, or unavailable.
    func systemTimeEstimateReadout(now: Date? = nil) -> BatterySystemTimeEstimateReadout {
        BatterySystemTimeEstimateReadout(readout: readout, status: readoutStatus(now: now ?? self.now()))
    }

    var systemTimeEstimateText: String { systemTimeEstimateReadout().text }

    /// Both surfaces offer the read-only retry for a stale sample or a failed latest attempt.
    /// A failed attempt does not become current just because the retained sample is recent.
    func readoutNeedsRetry(now: Date? = nil) -> Bool {
        !batteryHardwareMissing && readout.needsRetry(now: now ?? self.now(), expectedInterval: pollInterval, monotonicNow: monotonicNow())
    }

    /// One exact freshness sentence for every surface. The menu bar puts it in the tooltip;
    /// the popover displays it verbatim and offers the safe retry whenever the readout needs one.
    func readoutLine(now: Date? = nil) -> String {
        if batteryHardwareMissing { return CopyText.tr("No battery found on this Mac · battery monitoring and charging controls are unavailable") }
        let now = now ?? self.now()
        return BatteryReadout.line(status: readoutStatus(now: now), lastSuccessfulAt: readout.lastSuccessfulAt, event: readout.eventAwaitingRefresh, refreshing: readoutRefreshing, attemptFailed: readout.lastAttemptFailed)
    }
}
