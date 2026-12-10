import SwiftUI
import AppKit
import ServiceManagement

@MainActor final class BatteryModel: ObservableObject {
    static let shared = BatteryModel()
    @Published var battery = BatterySnapshot()
    /// Canonical battery-readout state shared by the menu bar and popover. It is deliberately
    /// not @Published: menu-only reads must not re-layout a hidden dashboard. StatusBarController
    /// listens through readoutDidChange, while visible SwiftUI surfaces are invalidated through
    /// `battery` and readoutRevision.
    private(set) var readout = BatteryReadout()
    /// Visible-only invalidation for time-only freshness changes and successful-refresh times.
    /// It increments only while popover/dashboard UI is on screen; hidden SwiftUI windows continue
    /// to rely on the selective battery publication below instead of redrawing for menu reads.
    @Published private(set) var readoutRevision = 0
    /// One invalidation when a window/popover appears or disappears. Continuous decorative
    /// animation reads `uiVisible`; without this publication a hidden TimelineView could keep
    /// its last visible `paused: false` schedule alive even though nothing is on screen.
    @Published private(set) var visibilityRevision = 0
    var readoutDidChange: (@MainActor () -> Void)?
    let batteryReader: @Sendable () async -> BatterySnapshot
    /// Injectable wall clock for deterministic ordering checks and for dating a read when it began.
    let now: () -> Date
    /// One read shared by every overlapping trigger (menu timer, popover retry, visibility refresh).
    /// It runs off the main actor so a slow provider cannot freeze either surface. `generation` is
    /// the transition generation at the moment the read began: a read that started before a wake
    /// or unplug event cannot clear that event when it completes.
    private final class BatteryReadFlight {
        let generation: Int
        let startedAt: Date
        let task: Task<BatterySnapshot, Never>
        init(generation: Int, startedAt: Date, reader: @escaping @Sendable () async -> BatterySnapshot) {
            self.generation = generation
            self.startedAt = startedAt
            self.task = Task.detached(priority: .utility) { await reader() }
        }
    }
    private var inFlightRead: BatteryReadFlight?
    /// True while the one shared provider read is pending. Both surfaces read this same value, so
    /// the popover control and the menu tooltip cannot disagree about whether a click registered.
    /// It is computed from the flight rather than stored, so overlapping triggers cannot leave a
    /// stale "refreshing" flag behind.
    var readoutRefreshing: Bool { inFlightRead != nil }
#if SELF_TEST
    /// Counts UI-originated retry requests before the pending-read guard, so the hosted-control
    /// check can prove a disabled control swallowed a second click instead of merely coalescing it.
    private(set) var manualRetryRequests = 0
    /// Marks the hosted readout line as visible so it is invalidated exactly like an open popover,
    /// without starting the visibility refresh (which would add provider calls to the fixture).
    private var readoutVisibleForChecks = false
    func showReadoutForChecks() {
        readoutVisibleForChecks = true
        visibleUI = true
        visibilityRevision += 1
        readoutRevision += 1
    }
#endif
    @Published var state = SavedState()
    @Published var ready = false
    @Published var gardenReady = false
    /// The connected helper supports the current protocol and is at least the bundled release.
    @Published var helperCurrent = false
    /// A request to the helper has failed since the last successful one: it is not installed,
    /// not running or not answering. Stays false while the first connection is still pending.
    @Published var helperUnreachable = false
    private static let currentHelperProtocol = 4
    private let expectedHelperRelease: String?
    @Published var competingController = false
    @Published var busy = false
    @Published var message = "Connecting to charging helper…"
    @Published var capabilities = Capabilities()
    @Published var care: GardenStatus?
    @Published var config: [String: Any] = [:]
    @Published var calibration: [String: Any] = [:]
    @Published var careValues: [String: Any] = [:]
    @Published var energyApps: [EnergyApp] = []
    @Published var energyError = "Install the helper for measured energy usage."
    @Published var powerModes: [String: Any] = [:]
    let telemetry = TelemetryHistory()
    let milestones = BatteryMilestones()
    /// One row per day of health/capacity/cycles — the long-term record behind Insights.
    let dailyStats: DailyStatsStore
    private let sleepExtras = SleepExtras()
    private var lastDetailsError: String?
    var details: String {
        if let lastDetailsError { return lastDetailsError }
        guard let lastConfigData else { return "" }
        return String(decoding: lastConfigData, as: UTF8.self) + (lastCareData.map { "\n\nCare policy:\n" + String(decoding: $0, as: UTF8.self) } ?? "")
    }
    @Published var lowPowerBattery = false
    @Published var lowPowerAdapter = false
    @Published var loginEnabled = false
    @Published var selectedTab = "dashboard"
    /// False while another user's session is on screen (Fast User Switching).
    @Published var sessionActive = true
    private var appClosedResumeChecked = false
    private var reportingExternalDisplay = false
    private var timer: Timer?
    private var refreshing = false
    let backend: ChargingBackend
    let store: StateStore
    let awake = AwakeController()
    private var observers: [NSObjectProtocol] = []
    private var lastActivityRead = Date.distantPast
    // Power-efficiency state: the app polls quickly only while a window or the popover is on
    // screen, re-reads static data rarely and only republishes values that actually changed, so
    // SwiftUI and the menu bar do not redraw on every tick.
    private var polling = false
    private var visibleUI = false
    private var lastCompatibilityRead = Date.distantPast
    private var lastConfigData: Data?
    private var lastCareData: Data?
    private var lastCalibrationData: Data?
    private var lastPowerData: Data?
    private var pendingRefresh: Task<Void, Never>?
    private var powerSourceMonitor: PowerSourceMonitor?
    /// Chip power breakdown for Power Flow; sampled only while that widget can be seen.
    @Published var socPower: SoCPower?
    let socSampler = SoCPowerSampler()
    private var socSampling = false
    /// The cap macOS itself enforces (Charge Limit / Optimized Battery Charging), if any.
    @Published var macOSPolicy: MacOSChargePolicy?
    /// "Charged above the limit" notice, evaluated once shortly after launch.
    @Published var launchNotice: AppNotice?
    private let launchDate = Date()
    private var launchCheckDone = false
    private var reconnectNotified = false
    private var lastPolicyRead = Date.distantPast
    private var lastHelperVersionCheckedFor: Int?
    private var lastHelperCurrent = false
    private var lastVersionPoll = Date.distantPast
    private var lastCalibrationPoll = Date.distantPast
    private var lastBackgroundHelperPoll = Date.distantPast
    var popoverShown = false { didSet { if popoverShown != oldValue { visibilityChanged() } } }
    /// Popover edit mode (Settings → Popover → Open in Edit Mode, or press and hold the bottom edge).
    @Published var popoverEditing = false
    /// How many instances of a sampled widget ("flow", "activity") are on screen; the chip-power and
    /// energy samplers only run while their widget can be seen.
    private(set) var onScreen: [String: Int] = [:]
    func widgetAppeared(_ id: String) {
        onScreen[id, default: 0] += 1
        if onScreen[id] == 1 { if id == "activity" { lastActivityRead = .distantPast }; scheduleRefresh(after: 0) }
    }
    func widgetDisappeared(_ id: String) { onScreen[id] = max(0, onScreen[id, default: 0] - 1) }
    var uiVisible: Bool {
#if SELF_TEST
        if readoutVisibleForChecks { return true }
#endif
        return popoverShown || DashboardWindowController.shared.isVisible
    }
    /// Helper state is re-read at the menu bar update interval while ChargeGarden is on screen and
    /// once a minute otherwise; percentage, plug and charging changes arrive instantly through IOPS
    /// notifications, live menu bar values have their own lightweight timer (StatusBarController)
    /// and lid changes come from an IOKit interest notification.
    private var pollInterval: Double {
        visibleUI ? max(2, min(20, state.preferences.updateInterval)) : TelemetryHistory.storedSampleSpacing
    }
    private func update<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<BatteryModel, T>, _ value: T) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }
    var calibrationActive: Bool { let phase = calibration["phase"] as? String ?? "Idle"; return phase != "Idle" }
    var calibrationPhaseTitle: String {
        switch calibration["phase"] as? String ?? "Idle" {
        case "InitialChargeToFull": return "Charging until full"
        case "DischargeToThreshold": return "Discharging to threshold"
        case "ChargeToFull": return "Recharging until full"
        case "HoldAfterFull": return "Holding full charge"
        case "DischargeAfterHold": return "Returning to charge limit"
        case "RestoreAndFinish": return "Restoring your settings"
        case "Error": return "Needs attention"
        default: return "Idle"
        }
    }
    /// Drops every reading that came from the helper. Used when the socket dies or the helper is
    /// removed: without this the published dictionaries kept their last values, so the app went on
    /// showing a calibration phase, config toggles and power modes from a helper that no longer
    /// exists.
    func clearHelperReadings() {
        update(\.helperCurrent, false)
        care = nil
        config = [:]
        calibration = [:]
        careValues = [:]
        powerModes = [:]
        lastConfigData = nil; lastCareData = nil; lastCalibrationData = nil; lastPowerData = nil
        lastHelperVersionCheckedFor = nil; lastHelperCurrent = false
        lastVersionPoll = .distantPast; lastCalibrationPoll = .distantPast; lastBackgroundHelperPoll = .distantPast
    }

    private func invalidateVisibleReadout() {
        guard uiVisible else { return }
        readoutRevision += 1
    }

    /// A read started or the last shared flight finished. Both surfaces describe this one state:
    /// the menu bar redraws its tooltip and the visible popover invalidates its Retry control.
    private func readoutRefreshStateChanged() {
        invalidateVisibleReadout()
        readoutDidChange?()
    }

    /// Records a wake or power-source transition before the coalesced refresh runs. Until a
    /// successful reading post-dates it, both menu bar and popover must describe the old values
    /// as delayed rather than treating them as a new power state.
    func noteReadoutEvent(_ kind: BatteryReadoutEvent.Kind, at time: Date? = nil) {
        readout.note(kind, at: time ?? now())
        invalidateVisibleReadout()
        readoutDidChange?()
    }

    /// Records the latest battery read. The display snapshot is the last *successful* reading:
    /// an unavailable attempt must not erase honest values, but freshness will degrade and the
    /// user gets a read-only retry. `time` is when the read began, and `generation` is the
    /// transition generation at that moment, so a read that completes after a newer wake/unplug
    /// event is still dated before it. Returns the attempted reading itself for safety-sensitive
    /// precondition checks, which must not use a stale successful value as if it were live.
    @discardableResult
    func recordBatterySnapshot(_ reading: BatterySnapshot, at time: Date? = nil, generation: Int? = nil, background: Bool = true) -> BatterySnapshot {
        readout.record(reading, at: time ?? now(), generation: generation)
        let canonical = readout.snapshot
        if canonical != battery && (!background || uiVisible || canonical.menuFingerprint != battery.menuFingerprint) {
            battery = canonical
        }
        invalidateVisibleReadout()
        readoutDidChange?()
        return reading
    }

    /// Reads the battery through the injected source and records it in the shared readout.
    /// Overlapping triggers await one in-flight provider call instead of issuing another, and the
    /// read runs off the main actor so a held or slow provider cannot block either surface.
    /// A caller that joins a read begun before the latest transition waits for exactly one fresh
    /// follow-up read, so neither surface can be released while it still shows pre-event values as
    /// current. At most one follow-up is started per call; if the provider keeps failing or events
    /// keep arriving, the normal timer retries later rather than spinning.
    /// This is intentionally battery-only: it never invokes the privileged helper, never sends
    /// a helper command, and never writes charging or power state.
    @discardableResult
    func refreshBatteryReadout(background: Bool = true) async -> BatterySnapshot {
        var readsStarted = 0
        var lastReading = readout.snapshot
        while true {
            if let flight = inFlightRead {
                let reading = await flight.task.value
                lastReading = reading
                recordBatterySnapshot(reading, at: flight.startedAt, generation: flight.generation, background: background)
                finishRead(flight)
                if flight.generation >= readout.generation { return reading }
                continue
            }
            guard readsStarted < 2 else { return lastReading }
            let flight = BatteryReadFlight(generation: readout.generation, startedAt: now(), reader: batteryReader)
            inFlightRead = flight
            readoutRefreshStateChanged()
            readsStarted += 1
            let reading = await flight.task.value
            lastReading = reading
            recordBatterySnapshot(reading, at: flight.startedAt, generation: flight.generation, background: background)
            finishRead(flight)
            if flight.generation >= readout.generation { return reading }
        }
    }

    /// Clears only the flight that is still current. A caller that joined a flight and resumes
    /// after its owner has already cleared it must not clear a newer read or report it finished.
    private func finishRead(_ flight: BatteryReadFlight) {
        guard inFlightRead === flight else { return }
        inFlightRead = nil
        readoutRefreshStateChanged()
    }

    /// UI-originated retry. A click while the shared read is pending returns nil and starts
    /// nothing, so the disabled popover control and the disabled menu item have a matching guard
    /// even if a platform delivers a duplicate action. Internal callers use retryBatteryRead()
    /// directly, which still joins the shared flight and performs the one post-transition follow-up.
    @discardableResult
    func requestBatteryRetry() -> Task<BatterySnapshot, Never>? {
#if SELF_TEST
        manualRetryRequests += 1
#endif
        guard !readoutRefreshing else { return nil }
        return Task { @MainActor in await self.retryBatteryRead() }
    }

    /// User-visible safe retry. It is the same read-only path used by the menu bar timer and
    /// performs no helper RPC at all, so it cannot change charge limits or hardware state.
    @discardableResult
    func retryBatteryRead() async -> BatterySnapshot {
        await refreshBatteryReadout(background: false)
    }

    func readoutStatus(now: Date? = nil) -> BatteryReadoutStatus {
        readout.status(now: now ?? self.now(), expectedInterval: pollInterval)
    }

    /// The latest refresh outcome, independent of the retained sample's age.
    var readoutAttempt: BatteryReadoutAttempt { readout.lastAttempt }
    var readoutAttemptFailed: Bool { readout.lastAttemptFailed }

    /// Presentation-only power source from the explicit availability/source/charging flags. It
    /// never feeds liveState, policy inputs or any action condition.
    var powerSourceReadout: PowerSourceReadout {
        PowerSourceReadout(available: battery.available, sourceKnown: battery.sourceKnown, charging: battery.charging,
                           chargingKnown: battery.chargingKnown, plugged: battery.plugged, batteryWatts: battery.watts,
                           lastKnown: battery.available && readoutAttemptFailed)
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
        readout.needsRetry(now: now ?? self.now(), expectedInterval: pollInterval)
    }

    /// One exact freshness sentence for every surface. The menu bar puts it in the tooltip;
    /// the popover displays it verbatim and offers the safe retry whenever the readout needs one.
    func readoutLine(now: Date? = nil) -> String {
        let now = now ?? self.now()
        return BatteryReadout.line(status: readoutStatus(now: now), lastSuccessfulAt: readout.lastSuccessfulAt, event: readout.eventAwaitingRefresh, refreshing: readoutRefreshing, attemptFailed: readout.lastAttemptFailed)
    }
    /// macOS Low Power Mode is available (every Apple silicon MacBook on macOS 12+).
    var lowPowerSupported: Bool { powerModes["lowSupported"] as? Bool ?? true }
    /// ChargeGarden (through its helper) is currently keeping the Mac awake.
    var sleepPreventedByChargeGarden: Bool {
        (careValues["manualSleep"] as? Bool ?? false) || (care?.ownsAdapter == true && care?.keepAwakeDuringDischarge == true) || calibrationActive
            || (config["preventSystemSleep"] as? Bool == true && battery.charging && battery.physicalAdapter)
    }
    /// "Allow Display Sleep and Screen Saver: Never" holds a display assertion while sleep is prevented.
    func updateDisplayAssertion() {
        awake.update(system: false, display: SleepPolicy.holdDisplay(neverSleepDisplay: state.preferences.keepDisplayAwake, sleepPrevented: sleepPreventedByChargeGarden))
    }
    var directControl: Bool { ready && capabilities.chargeControlMode == "legacy" }
    var canChangeChargeModes: Bool {
        ready && gardenReady && !busy && !calibrationActive && careValues["systemOverride"] as? Bool != true
    }
    var canSetChargeLimit: Bool { canChangeChargeModes && capabilities.chargingControl }
    var chargeLimitRange: ClosedRange<Int> { (state.preferences.allowBelow80 ? 20 : 80)...100 }
    /// Top Up temporarily changes the helper's effective limit. Its restore limit is the user's setting.
    var chargeLimitTarget: Int {
        if let care, care.topUp, (20...100).contains(care.restoreLimit) { return care.restoreLimit }
        return currentLimit
    }
    var activeSailingBand: ClosedRange<Double>? {
        guard !calibrationActive, care?.topUp != true else { return nil }
        return SailingBand.range(upper: Double(currentLimit), delta: config["lowerLimitDelta"] as? Int ?? 0)
    }
    /// Inputs for the shared rules in Policy.swift, from the latest battery and helper readings.
    var policyInputs: ChargePolicy.Inputs {
        ChargePolicy.Inputs(percent: battery.percent, charging: battery.charging, physicalAdapter: battery.physicalAdapter, externalPower: battery.plugged, batteryWatts: battery.watts,
                            limit: currentLimit, sailingDelta: config["lowerLimitDelta"] as? Int ?? 0,
                            topUp: care?.topUp == true, heatHeld: care?.heatHeld == true, paused: care?.paused == true,
                            discharging: care?.ownsAdapter == true, calibrating: calibrationActive, helperAvailable: ready && gardenReady,
                            available: battery.available, sourceKnown: battery.sourceKnown, chargingKnown: battery.chargingKnown,
                            systemWatts: battery.systemWatts, adapterCapacityWatts: battery.adapterMaxWatts > 0 ? battery.adapterMaxWatts : nil)
    }
    var liveState: ChargePolicy.LiveState { ChargePolicy.liveState(policyInputs) }
    var shortcutState: String { ChargePolicy.shortcutState(policyInputs) }
    /// Presentation-only Status card/tooltip content. The policy sentence is unchanged in meaning
    /// for explicit modes; this adds the shared readout freshness and the observed source title.
    var statusReadout: StatusReadout {
        StatusReadout(inputs: policyInputs, powerSource: powerSourceReadout, modeTitle: modeStatusTitle,
                      readout: readout, status: readoutStatus())
    }
    var statusExplanation: String { statusReadout.explanation }
    private var modeStatusTitle: String? {
        if calibrationActive { return "Calibration · " + calibrationPhaseTitle }
        if let care, !care.status.isEmpty, (care.topUp || care.paused || care.heatHeld || care.ownsAdapter) { return care.status }
        return nil
    }
    var statusTitle: String { statusReadout.title }
    /// Whether the charge limit is actually applied. Only the connected helper applies it; an
    /// older helper that answers still does. Presentation only: never feeds a charge decision.
    var limitEnforcement: LimitEnforcement { ready ? .enforced : helperUnreachable ? .notEnforced : .connecting }
    var statusAccessibilityTitle: String { statusReadout.accessibilityTitle }
    var statusIsPowerSource: Bool { statusReadout.isPowerSource }
    var temperatureText: String { temperatureText(battery.temperature) }
    func temperatureText(_ celsius: Double?) -> String {
        guard let c = celsius else { return "—" }
        return String(format: state.preferences.temperatureFahrenheit ? "%.1f °F" : "%.1f °C", state.preferences.temperatureFahrenheit ? c * 1.8 + 32 : c)
    }
    init(backend: ChargingBackend = LiveBackend(), store: StateStore = .standard, startPolling: Bool = true, expectedHelperRelease: String? = nil, batteryReader: @escaping @Sendable () async -> BatterySnapshot = { BatterySnapshot.read() }, now: @escaping () -> Date = { Date() }, dailyStats: DailyStatsStore? = nil) {
        self.backend = backend; self.store = store; self.batteryReader = batteryReader; self.now = now
        self.dailyStats = dailyStats ?? DailyStatsStore()
        self.expectedHelperRelease = expectedHelperRelease ?? Bundle.main.url(forResource: "chargegarden-helper-version", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        do { state = try store.load() }
        catch { message = "Saved settings could not be read: \(error.localizedDescription). The original file has been preserved." }
        guard startPolling else { return }
        polling = true
        // SMAppService.status is an XPC round trip (~25 ms); keep it off the launch path.
        Task { [weak self] in
            let enabled = await Task.detached(priority: .utility) { SMAppService.mainApp.status == .enabled }.value
            self?.update(\.loginEnabled, enabled)
        }
        Task { await refresh() }
        restartTimer()
        // Battery percentage, plug and charge-state changes are pushed by IOKit instead of polled.
        powerSourceMonitor = PowerSourceMonitor { [weak self] in Task { @MainActor in self?.noteReadoutEvent(.powerSource); self?.scheduleRefresh() } }
        let workspace = NSWorkspace.shared.notificationCenter
        sleepExtras.configure(model: self)
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.telemetry.save() } })
        observers.append(NotificationCenter.default.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.lastActivityRead = .distantPast; self?.scheduleRefresh() }
        })
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let sender = note.object as? NSWindow
                let isClose = note.name == NSWindow.willCloseNotification
                DispatchQueue.main.async {
                    Task { @MainActor in
                        guard let self, sender === DashboardWindowController.shared.window || (isClose && sender?.title == "ChargeGarden") else { return }
                        self.visibilityChanged()
                    }
                }
            })
        }
        // Displays connecting or disconnecting (clamshell discharge needs to know).
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in await self?.reportExternalDisplayIfNeeded() } })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.noteReadoutEvent(.wake); await self?.refresh() } })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.sessionActive = false }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.sessionBecameActive() }
        })
    }
    /// Fast User Switching: this user is back on screen, so their own limit applies again.
    func sessionBecameActive() async {
        sessionActive = true
        await refresh()
        if ready && SessionPolicy.reapplyLimit(enabled: state.preferences.perUserLimits, sessionActive: sessionActive, calibrating: calibrationActive, ownLimit: state.preferences.target, helperLimit: config["limit"] as? Int, topUp: care?.topUp == true) {
            await run(.init(action: .setLimit, target: state.preferences.target))
        }
    }
    /// Clamshell discharge: the helper keeps the Mac awake during Discharge while an external
    /// display is connected, so it needs to know. Sent only when the answer changes.
    func reportExternalDisplayIfNeeded() async {
        guard (care?.version ?? 0) >= Self.currentHelperProtocol, sessionActive, !reportingExternalDisplay else { return }
        let external = SleepExtras.externalDisplayConnected()
        guard careValues["externalDisplay"] as? Bool != external else { return }
        reportingExternalDisplay = true
        defer { reportingExternalDisplay = false }
        do {
            _ = try await backend.request("/garden", payload: ["externalDisplay": external])
            if gardenReady { careValues["externalDisplay"] = external }
        } catch {
            update(\.message, "Helper: Could not report the external display. " + error.localizedDescription)
        }
    }
    /// Helper log level: info by default, debug only while troubleshooting.
    var helperDebugLogging: Bool { careValues["logLevel"] as? String == "debug" }
    /// "Stop Charging when App Closed": undo the pause this app made when it last quit.
    func resumeAfterAppClosedIfNeeded() async {
        guard gardenReady, !appClosedResumeChecked else { return }
        appClosedResumeChecked = true
        guard state.preferences.pausedForQuit else { return }
        if AppClosedPolicy.shouldResumeOnLaunch(pausedForQuit: true, helperPaused: care?.paused == true) {
            do { _ = try await backend.request("/garden", payload: ["action": "cancel"]); log("Stop Charging when App Closed", "Charging control resumed after relaunch.", success: true) }
            catch { log("Stop Charging when App Closed", "Could not resume charging: " + error.localizedDescription, success: false); appClosedResumeChecked = false; return }
        }
        state.preferences.pausedForQuit = false; persist()
    }
    func persist() {
        do { try store.save(state) } catch { message = "Settings were not saved: " + error.localizedDescription }
    }
    func customize(_ change: (inout Preferences) -> Void) {
        change(&state.preferences)
        Self.keepAppReachable(&state.preferences)
        persist()
        applyPreferences()
    }
    private static func keepAppReachable(_ preferences: inout Preferences) {
        // When the menu bar entry is hidden, keep a way to reach the app through the Dock.
        if preferences.iconStyle == "none" && !preferences.menuItems.contains("percentage") {
            preferences.showDockIcon = true; preferences.showOnStartup = true
        }
    }
    func replaceSettings(_ replacement: SavedState, backupExtension: String) throws {
        let files = FileManager.default
        if files.fileExists(atPath: store.url.path) {
            let standardBackup = store.url.appendingPathExtension(backupExtension)
            let backup = files.fileExists(atPath: standardBackup.path)
                ? store.url.appendingPathExtension(backupExtension + "-" + UUID().uuidString)
                : standardBackup
            try files.copyItem(at: store.url, to: backup)
        }
        var updated = replacement
        Self.keepAppReachable(&updated.preferences)
        try store.save(updated, explicitlyReplacing: true)
        state = updated
        applyPreferences()
    }
    private func applyPreferences() {
        updateDisplayAssertion()
        restartTimer()
        sleepExtras.configure(model: self)
        let policy: NSApplication.ActivationPolicy = state.preferences.showDockIcon ? .regular : .accessory
        if NSApplication.shared.activationPolicy() != policy { NSApplication.shared.setActivationPolicy(policy) }
    }
    private func restartTimer() {
        guard polling else { return }
        let interval = pollInterval
        if let timer, timer.isValid, timer.timeInterval == interval { return }
        timer?.invalidate()
        let next = Timer(timeInterval: interval, repeats: true) { [weak self] _ in Task { @MainActor in await self?.refresh(background: true) } }
        // Generous tolerance lets macOS coalesce wakeups with other work.
        next.tolerance = visibleUI ? min(1, interval * 0.1) : interval * 0.3
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
    /// Kernel process-table lookup (~4 ms, off the main thread). App launch/quit observers or
    /// NSWorkspace KVO would subscribe the app to every LaunchServices change in the system,
    /// which measured as the largest remaining background cost.
    nonisolated static func aldenteRunning() -> Bool { processRunning(executableContaining: "/AlDente.app/Contents/MacOS/") }
    private var lastCompetingCheck = Date.distantPast
    private func checkCompetingController() {
        let interval: TimeInterval = visibleUI ? 30 : 120
        guard Date().timeIntervalSince(lastCompetingCheck) >= interval else { return }
        lastCompetingCheck = Date()
        Task { [weak self] in
            let running = await Task.detached(priority: .utility) { BatteryModel.aldenteRunning() }.value
            self?.update(\.competingController, running)
        }
    }
    private func sampleSoCPower() {
        guard !socSampling else { return }
        socSampling = true
        let sampler = socSampler
        Task { [weak self] in
            let reading = await Task.detached(priority: .utility) { sampler.sample() }.value
            guard let self else { return }
            self.socSampling = false
            // nil means "first sample" or a gap; keep showing the last reading meanwhile.
            if let reading { self.update(\.socPower, reading) }
        }
    }
    /// Called when the popover or main window appears or disappears.
    func visibilityChanged() {
        let visible = uiVisible
        guard visible != visibleUI else { return }
        visibleUI = visible
        visibilityRevision += 1
        telemetry.publishesChanges = visible
        restartTimer()
        if visible {
            Task { @MainActor in await self.refreshBatteryReadout(background: false) }
            lastActivityRead = .distantPast
            scheduleRefresh(after: 0.25)
        } else {
            // Release transient UI-only telemetry when closed so idle background RAM stays minimal.
            if !energyApps.isEmpty { energyApps = [] }
            if socPower != nil { socPower = nil }
        }
    }
    /// Coalesces bursts of notifications into one refresh.
    func scheduleRefresh(after delay: Double = 0.4) {
        guard pendingRefresh == nil else { return }
        pendingRefresh = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            self?.pendingRefresh = nil
            await self?.refresh(background: true)
        }
    }
    func log(_ title: String, _ result: String, success: Bool) {
        state.history.insert(TaskHistory(title: title, result: result, success: success), at: 0)
        state.history = Array(state.history.prefix(100)); persist()
    }
    /// `background` marks timer- and notification-driven refreshes. While no ChargeGarden UI is on
    /// screen these publish only battery changes the menu bar can show, because every published
    /// change re-lays out the (hidden but alive) dashboard window and its charts.
    func refresh(background: Bool = false) async {
        let visible = uiVisible
        if visible != visibleUI { visibleUI = visible; visibilityRevision += 1; telemetry.publishesChanges = visible; restartTimer() }
        let previousFingerprint = readout.snapshot.menuFingerprint
        let snapshot = await refreshBatteryReadout(background: background)
        let fingerprintChanged = readout.snapshot.menuFingerprint != previousFingerprint
        if polling && visible && onScreen["flow", default: 0] > 0 { sampleSoCPower() }
        if polling {
            milestones.observe(snapshot)
            dailyStats.record(snapshot)
            checkCompetingController()
            // Graphs sample at the update interval while on screen and every 30 s in the background.
            if state.preferences.backgroundDashboardUpdates || visible { telemetry.append(snapshot, minimumSpacing: visible ? max(4, pollInterval * 0.9) : 30) }
            sleepExtras.synchronize(model: self)
        }
        // IOKit power-source notifications fire frequently while charging; skip redundant daemon
        // socket IPC in background unless visible, state transitioned, or cooldown elapsed.
        if background && !visible && !fingerprintChanged && ready && Date().timeIntervalSince(lastBackgroundHelperPoll) < 25 {
            return
        }
        guard !busy && !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            lastBackgroundHelperPoll = Date()
            let data = try await backend.request("/config", payload: nil)
            if data != lastConfigData { config = (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]; lastConfigData = data }
            // Hardware capabilities do not change while the helper runs; re-read them rarely.
            if !ready || Date().timeIntervalSince(lastCompatibilityRead) >= 600 {
                update(\.capabilities, try JSONDecoder().decode(Capabilities.self, from: await backend.request("/compatibility", payload: nil)))
                lastCompatibilityRead = Date()
            }
            update(\.ready, true)
            update(\.helperUnreachable, false)
            do {
                let fetched = try await backend.request("/garden", payload: nil)
                if fetched != lastCareData {
                    careValues = (try JSONSerialization.jsonObject(with: fetched)) as? [String: Any] ?? [:]
                    care = try JSONDecoder().decode(GardenStatus.self, from: fetched)
                    lastCareData = fetched
                }
                let careVersion = care?.version ?? 0
                update(\.gardenReady, careVersion >= 3)
                if careVersion >= Self.currentHelperProtocol,
                   let expectedHelperRelease, !expectedHelperRelease.isEmpty {
                    if !background || lastHelperVersionCheckedFor != careVersion || Date().timeIntervalSince(lastVersionPoll) >= 600 {
                        var current = false
                        if let data = try? await backend.request("/version", payload: nil),
                           let release = try? JSONDecoder().decode(String.self, from: data),
                           release.range(of: #"^\d+\.\d+\.\d+-chargegarden\.\d+\.\d+$"#, options: .regularExpression) != nil {
                            current = release.compare(expectedHelperRelease, options: .numeric) != .orderedAscending
                        }
                        lastHelperVersionCheckedFor = careVersion
                        lastHelperCurrent = current
                        lastVersionPoll = Date()
                    }
                    update(\.helperCurrent, lastHelperCurrent)
                } else {
                    lastHelperVersionCheckedFor = nil
                    lastHelperCurrent = false
                    lastVersionPoll = .distantPast
                    update(\.helperCurrent, false)
                }
            } catch {
                if care != nil { care = nil }
                if !careValues.isEmpty { careValues = [:] }
                update(\.gardenReady, false)
                update(\.helperCurrent, false)
                lastCareData = nil; lastHelperVersionCheckedFor = nil; lastHelperCurrent = false; lastVersionPoll = .distantPast
            }
            lastDetailsError = nil
            if visible || calibrationActive || Date().timeIntervalSince(lastCalibrationPoll) >= 120 {
                lastCalibrationPoll = Date()
                if let data = try? await backend.request("/telemetry?power=0", payload: nil), data != lastCalibrationData, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    calibration = object["calibration"] as? [String: Any] ?? [:]; lastCalibrationData = data
                }
            }
            if let error = care?.lastError, !error.isEmpty { update(\.message, "Helper: " + error) }
            else if message == "Connecting to charging helper…" || message.hasPrefix("Install") || message.hasPrefix("Helper: ") || message.hasPrefix("Charging helper connected") { update(\.message, helperCurrent ? "Charging helper connected" : gardenReady ? "Charging helper connected · an update is available." : "Update the helper to enable the new battery-care features.") }
            if polling {
                updateDisplayAssertion()
                sleepExtras.synchronize(model: self)
                evaluateNotices()
                await resumeAfterAppClosedIfNeeded()
                await reportExternalDisplayIfNeeded()
                await runDueSchedules(now: Date())
            }
        } catch {
            update(\.ready, false); update(\.gardenReady, false); update(\.capabilities, Capabilities())
            update(\.helperUnreachable, true)
            clearHelperReadings()
            lastCompatibilityRead = .distantPast
            if message == "Connecting to charging helper…" || message.hasPrefix("Charging helper connected") || message.hasPrefix("Helper: ") { message = "Install or reconnect the charging helper to enable controls." }
            lastDetailsError = error.localizedDescription
        }
        // Energy modes and Low Power state change rarely (and NSProcessInfoPowerStateDidChange forces
        // an early read); the root powermetrics sampler only runs while someone can see its results.
        if Date().timeIntervalSince(lastPolicyRead) >= (visible ? 20 : 300) {
            lastPolicyRead = Date()
            update(\.macOSPolicy, MacOSChargePolicy.read())
        }
        if Date().timeIntervalSince(lastActivityRead) >= (visible ? 20 : 300) {
            lastActivityRead = Date()
            if gardenReady {
                if let powerData = try? await backend.request("/garden/power", payload: nil), powerData != lastPowerData {
                    powerModes = (try? JSONSerialization.jsonObject(with: powerData)) as? [String: Any] ?? [:]; lastPowerData = powerData
                }
                if visible && onScreen["activity", default: 0] > 0 {
                    do {
                        let energy = try await backend.request("/garden/energy", payload: nil)
                        let object = try JSONSerialization.jsonObject(with: energy) as? [String: Any] ?? [:]
                        let rows = try JSONSerialization.data(withJSONObject: object["processes"] ?? [])
                        let processes = try JSONDecoder().decode([EnergyProcess].self, from: rows)
                        var apps: [Int32: (name: String, regular: Bool)] = [:]
                        for app in NSWorkspace.shared.runningApplications { apps[app.processIdentifier] = (app.localizedName ?? "App", app.activationPolicy == .regular) }
                        update(\.energyApps, EnergyUsage.group(processes, previous: energyApps, responsible: EnergyUsage.responsiblePID, apps: apps)); update(\.energyError, "")
                    } catch { update(\.energyApps, []); update(\.energyError, "Energy sampler unavailable: " + error.localizedDescription) }
                }
            }
            if gardenReady, let batteryMode = powerModes["battery"] as? String, let adapterMode = powerModes["adapter"] as? String {
                update(\.lowPowerBattery, batteryMode == "low")
                update(\.lowPowerAdapter, adapterMode == "low")
            } else {
                let power = await execute("/usr/bin/pmset", ["-g", "custom"])
                let sections = power.output.components(separatedBy: "AC Power:")
                update(\.lowPowerBattery, sections.first?.range(of: #"lowpowermode\s+1"#, options: .regularExpression) != nil)
                update(\.lowPowerAdapter, sections.count > 1 && sections[1].range(of: #"lowpowermode\s+1"#, options: .regularExpression) != nil)
            }
        }
    }
    func perform(_ request: AutomationRequest) async throws {
        guard !busy else { throw AutomationError.command("Another charging operation is running. Try again shortly.") }
        guard ready else { throw AutomationError.helperUnavailable }
        guard !request.action.needsTarget || (20...100).contains(request.target) else { throw AutomationError.invalidTarget }
        if request.action.needsTarget && !chargeLimitRange.contains(request.target) { throw AutomationError.unsupported("Enable Allow Charge Limits Below 80% in Charge Control first.") }
        let power = polling ? await refreshBatteryReadout(background: false) : battery
        guard !busy else { throw AutomationError.command("Another charging operation is running. Try again shortly.") }
        guard ready else { throw AutomationError.helperUnavailable }
        switch request.action {
        case .topUp:
            if calibrationActive { throw blocked("Top Up Not Possible", "Top Up isn't possible while Calibration Mode is running. Stop Calibration Mode before starting Top Up.") }
            if !power.physicalAdapter { throw blocked("Top Up Not Possible", "Top Up is only possible when the power adapter is connected.") }
        case .discharge:
            // "Discharge to" a level at or above the current one just sets the limit (the Mac charges toward it).
            if case .setLimit(let target) = ChargePolicy.dischargePlan(target: request.target, percent: power.percent) {
                return try await perform(.init(action: .setLimit, target: target))
            }
            if !power.physicalAdapter { throw blocked("Discharge Not Possible", "Discharge is only possible when the power adapter is connected.") }
        case .pause:
            // Spec: Pause Charging sets the charge limit to the current battery percentage.
            return try await perform(.init(action: .setLimit, target: ChargePolicy.pauseTarget(percent: power.percent)))
        case .calibration:
            if !power.physicalAdapter { throw blocked("Calibration Not Possible", "Calibration Mode is only available when the power adapter is connected.") }
        default: break
        }
        if (request.action == .highPowerOn || request.action == .highPowerOff) && powerModes["highSupported"] as? Bool == false { throw AutomationError.unsupported("High Power Mode isn't available on this Mac.") }
        if request.action == .lowPowerOn || request.action == .lowPowerOff, !lowPowerSupported { throw AutomationError.unsupported("Low Power Mode isn't available on this Mac.") }
        if careValues["systemOverride"] as? Bool == true && !request.action.leavesChargingAlone { throw AutomationError.unsupported("macOS automatic calibration currently owns charging.") }
        if calibrationActive && !request.action.leavesChargingAlone { throw AutomationError.unsupported("Finish or cancel calibration before changing charge modes.") }
        busy = true; defer { busy = false }
        switch request.action {
        case .setLimit:
            guard capabilities.chargingControl else { throw AutomationError.unsupported("This firmware does not expose charge control.") }
            try requireGarden()
            _ = try await backend.request("/garden", payload: ["action": "target", "target": request.target])
            state.preferences.target = request.target; persist()
        case .topUp:
            try requireGarden(); _ = try await backend.request("/garden", payload: ["action": "topup"])
        case .pause: break // handled above as a limit change
        case .stopCharging:
            try requireGarden(); guard directControl else { throw AutomationError.unsupported("Stopping charging directly is unavailable on this firmware.") }
            _ = try await backend.request("/garden", payload: ["action": "pause"])
        case .resume:
            try requireGarden(); _ = try await backend.request("/garden", payload: ["action": "cancel"])
        case .discharge:
            try requireGarden(); guard capabilities.adapterControl else { throw AutomationError.unsupported("This firmware does not support adapter control.") }
            _ = try await backend.request("/garden", payload: ["action": "target", "target": request.target, "discharge": true])
            state.preferences.target = request.target; persist()
        case .calibration:
            guard capabilities.calibration else { throw AutomationError.unsupported("Calibration is unavailable on this hardware.") }
            if gardenReady { _ = try await backend.request("/garden", payload: ["action": "cancel"]) }
            _ = try await backend.cli(["calibration", "start"])
        case .lowPowerOn, .lowPowerOff, .highPowerOn, .highPowerOff:
            try requireGarden()
            let mode = request.action == .highPowerOn ? "high" : request.action == .lowPowerOn ? "low" : "automatic"
            _ = try await backend.request("/garden/power", payload: ["source": "both", "mode": mode])
        case .ledGreen, .ledOrange, .ledBlink, .ledOff, .ledAutomatic:
            try requireHelper(version: 4)
            guard capabilities.magSafeLED else { throw AutomationError.unsupported("This Mac has no MagSafe LED ChargeGarden can control.") }
            _ = try await backend.request("/garden", payload: ["ledOverride": request.action.ledColor ?? ""])
        }
    }
    /// Launch-time over-limit check and once-per-episode macOS calibration reconnect prompt.
    private func evaluateNotices() {
        if !launchCheckDone && gardenReady {
            launchCheckDone = true
            let limit = currentLimit
            if Date().timeIntervalSince(launchDate) < 180, Self.chargedOverLimit(percent: battery.percent, limit: limit, topUp: care?.topUp == true, calibrating: calibrationActive, systemOverride: careValues["systemOverride"] as? Bool == true) {
                let notice = overLimitNotice(percent: battery.percent, limit: limit)
                launchNotice = notice
                Notifier.post(notice.title, "The battery is at \(battery.percent)%, above your \(limit)% limit. Open ChargeGarden for details.", id: notice.id)
            }
        }
        let reconnect = needsCableReconnect
        if reconnect && !reconnectNotified { Notifier.post("Reconnect your charging cable", "macOS calibration is charging past your limit. Unplug and reconnect the cable to restore charge control.", id: "reconnect") }
        reconnectNotified = reconnect
    }
    func requireGarden() throws { if !gardenReady { throw AutomationError.helperUnavailable } }
    func requireHelper(version: Int) throws {
        guard ready, (care?.version ?? 0) >= version else { throw AutomationError.unsupported("This needs the updated charging helper. Use Update helper… in the dashboard first.") }
    }
    @discardableResult
    func run(_ request: AutomationRequest) async -> String? {
        let failure: String?
        do {
            try await perform(request)
            failure = nil
            message = request.action.title + " requested."
        } catch {
            failure = error.localizedDescription
            message = error.localizedDescription
        }
        log(request.action.title, message, success: failure == nil)
        await refresh()
        return failure
    }
    @discardableResult
    func changeCare(_ values: [String: Any]) async -> String? {
        guard !busy else { return "Another charging operation is running. Try again shortly." }
        busy = true
        let failure: String?
        do {
            try requireGarden()
            _ = try await backend.request("/garden", payload: values)
            failure = nil
            message = "Battery-care settings saved."
        } catch {
            failure = error.localizedDescription
            message = error.localizedDescription
        }
        busy = false
        await refresh()
        return failure
    }
    func backendSetting(_ arguments: [String]) async {
        guard ready && !busy else { return }; busy = true
        do { _ = try await backend.cli(arguments); message = "Setting applied." }
        catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func setSailing(_ delta: Int) async {
        guard canSetChargeLimit, care?.topUp != true else { return }
        await backendSetting(["lower-limit-delta", String(min(max(0, delta), max(0, chargeLimitTarget - 20)))])
    }
    func saveSchedule(_ task: ScheduledTask) {
        var task = task; task.nextRun = task.firstRun(now: Date())
        if let i = state.schedules.firstIndex(where: { $0.id == task.id }) { state.schedules[i] = task } else { state.schedules.append(task) }
        persist()
    }
    func deleteSchedule(_ id: UUID) { state.schedules.removeAll { $0.id == id }; persist() }
    func runDueSchedules(now: Date) async {
        // Another user's session is on screen: their ChargeGarden owns charging (Fast User Switching).
        guard ready && !busy && SessionPolicy.automationsAllowed(sessionActive: sessionActive) else { return }
        let dueIDs = state.schedules.filter { $0.enabled && $0.nextRun <= now }.map(\.id)
        for id in dueIDs {
            // An earlier helper call may have suspended while this task was edited or disabled.
            guard ready && !busy && SessionPolicy.automationsAllowed(sessionActive: sessionActive) else { return }
            guard let index = state.schedules.firstIndex(where: { $0.id == id }) else { continue }
            let task = state.schedules[index]
            guard task.enabled, task.nextRun <= now else { continue }
            let missed = now.timeIntervalSince(task.nextRun) > 120
            if let next = task.next(after: now) { state.schedules[index].nextRun = next }
            else { state.schedules[index].enabled = false }
            // Advance before execution, so reentrant ticks and restarts cannot run the same occurrence twice.
            persist()
            if missed && !task.catchUp { log(task.name, "Missed occurrence skipped. Enable catch-up to run missed tasks after waking.", success: false); continue }
            do { try await perform(.init(action: task.action, target: task.target)); log(task.name, "Completed", success: true) }
            catch { log(task.name, error.localizedDescription, success: false) }
        }
    }
    func toggleLogin(_ enabled: Bool) {
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginEnabled = SMAppService.mainApp.status == .enabled }
        catch { message = "Login item: " + error.localizedDescription }
    }
    func install() async {
        guard !busy else { return }
        let competing = NSWorkspace.shared.runningApplications.first { $0.bundleURL?.lastPathComponent == "AlDente.app" }
        if competing != nil { message = "Quit AlDente before installing ChargeGarden's charging helper so the two apps do not compete over charging."; return }
        let installed = LiveBackend.installed
        let plist = "/Library/LaunchDaemons/cc.chlc.batt.plist"
        if FileManager.default.fileExists(atPath: plist) {
            let data = (try? Data(contentsOf: URL(fileURLWithPath: plist))) ?? Data()
            let object = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
            let arguments = object?["ProgramArguments"] as? [String] ?? []
            guard arguments.first == installed else { message = "An existing batt installation belongs to another app. It was left untouched; remove or configure that installation before setting up ChargeGarden."; return }
        }
        guard let source = Bundle.main.path(forResource: "batt", ofType: nil) else { message = "The bundled helper is missing. Rebuild the app."; return }
        let freshInstall = !FileManager.default.fileExists(atPath: installed)
        busy = true
        func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = """
        set -e
        /usr/bin/install -d -o root -g wheel -m 755 '/Library/Application Support/ChargeGarden'
        if [ -f \(quote(installed)) ]; then /bin/cp \(quote(installed)) \(quote(installed + ".previous")); fi
        /bin/launchctl bootout system \(quote(plist)) 2>/dev/null || true
        /usr/bin/install -o root -g wheel -m 755 \(quote(source)) \(quote(installed + ".new"))
        /bin/mv \(quote(installed + ".new")) \(quote(installed))
        if ! \(quote(installed)) install --allow-non-root-access; then
          if [ -f \(quote(installed + ".previous")) ]; then /bin/mv \(quote(installed + ".previous")) \(quote(installed)); \(quote(installed)) install --allow-non-root-access; fi
          exit 1
        fi
        """
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
        let result = await execute("/usr/bin/osascript", ["-e", "do shell script \"\(escaped)\" with administrator privileges"], timeout: 180)
        busy = false
        if result.code == 0 {
            for _ in 0..<20 {
                await refresh()
                if helperCurrent { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            if !helperCurrent { message = "Setup ran, but the expected helper did not connect. Check the diagnostic report." }
            else if freshInstall { await run(.init(action: .setLimit, target: state.preferences.target)); Notifier.post("Helper Installed", "The charging helper was installed and ChargeGarden now manages your \(state.preferences.target)% limit.") }
            else { message = "Charging helper updated and connected." }
        } else { message = "Setup did not complete: " + String(result.output.suffix(900)) }
    }
}

extension BatteryModel {
    func setPowerMode(_ mode: String, source: String) async {
        guard gardenReady && !busy else { return }; busy = true
        do { _ = try await backend.request("/garden/power", payload: ["source": source, "mode": mode]); message = "Energy mode updated."; lastActivityRead = .distantPast }
        catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func setLowPowerPolicy(_ policy: LowPowerPolicy) async {
        do { try await applyEnergyPolicy(policy.rawValue, high: false); message = "Low Power Mode: " + policy.title + "."; lastActivityRead = .distantPast }
        catch { message = error.localizedDescription }
        await refresh()
    }
    func manualSleep(_ enabled: Bool, minutes: Int? = nil) async {
        guard gardenReady && !busy else { return }
        if enabled && state.preferences.sleepOnUnplug {
            let reading = await refreshBatteryReadout(background: false)
            if !reading.physicalAdapter {
                message = blocked("Prevent Sleep isn't available while unplugged", "\"Re-enable Sleep when Unplugged\" is turned on, so sleep can't be prevented manually while the charger is disconnected.").localizedDescription
                return
            }
        }
        busy = true
        do {
            _ = try await backend.request("/garden/sleep", payload: ["enabled": enabled, "threshold": state.preferences.sleepBatteryThreshold, "onUnplug": state.preferences.sleepOnUnplug, "minutes": enabled ? (minutes ?? state.preferences.manualSleepDurationMinutes) : 0])
            message = enabled ? "Manual sleep prevention enabled." : "Normal sleep restored."
        } catch { message = error.localizedDescription }
        busy = false; await refresh()
    }
    func stopManualSleepForQuit() async throws {
        guard gardenReady, careValues["manualSleep"] as? Bool == true else { return }
        _ = try await backend.request("/garden/sleep", payload: ["enabled": false, "threshold": state.preferences.sleepBatteryThreshold, "onUnplug": state.preferences.sleepOnUnplug, "minutes": 0])
    }
    func finishUI() {
        sleepExtras.restoreMute(); awake.update(system: false, display: false); telemetry.flush()
        dailyStats.flush()
    }
    /// Text for a menu bar item or Specifications row. The menu bar passes its own, more frequently
    /// read snapshot so live values refresh without republishing the whole model.
    func metric(_ key: String, battery b: BatterySnapshot? = nil) -> String {
        let battery = b ?? self.battery
        switch key {
        case "lastFull": return milestones.lastFullCharge?.formatted(date: .abbreviated, time: .shortened) ?? "Not observed yet"
        case "percentage": return BatteryReadoutCopy.percentageText(percent: battery.percent, available: battery.available)
        // Spec: whole percent, "--" when the battery management system value can't be read.
        case "hardware": return battery.hardwarePercent.map { String(format: "%.0f%%", $0.rounded(.down)) } ?? "--"
        case "temperature": return temperatureText(battery.temperature)
        case "power": return battery.available ? String(format: "%+.1f W", battery.watts) : "—"
        case "voltage": return battery.available ? String(format: "%.2f V", battery.voltage) : "—"
        case "current": return battery.available ? String(format: "%+.2f A", battery.voltage > 0 ? battery.watts / battery.voltage : 0) : "—"
        case "cycles": return battery.cycleCountReported ? String(battery.cycles) : "—"
        case "health": return battery.healthAvailable ? "\(battery.maximumHealth)%" : "—"
        case "capacity": return battery.nominalCapacityAvailable ? "\(battery.capacity) mAh" : "—"
        case "condition": return battery.conditionReported ? battery.condition : "—"
        case "system": return battery.systemWatts.map { String(format: "%.1f W", $0) } ?? "—"
        case "adapterPower": return battery.adapterWatts.map { String(format: "%.1f W", $0) } ?? "—"
        // Adapter readings are only real while a charger is physically attached; without one
        // the menu bar shows nothing (the item hides) instead of live-looking zeros.
        case "adapterVoltage": return battery.physicalAdapter ? String(format: "%.2f V", battery.adapterVoltage) : ""
        case "adapterCurrent": return battery.physicalAdapter ? String(format: "%.2f A", battery.adapterCurrent) : ""
        // The OS time estimate is directional and only valid for the condition it describes.
        // A retained value is withheld here (the graph names it last known) so the menu bar
        // cannot present a pre-wake, pre-unplug or failed-refresh estimate as live.
        case "remaining": return systemTimeEstimateReadout().menuText
        // Status items appear only while the feature is actually doing something.
        case "calibration": return calibrationActive ? "Calibrating" : ""
        case "heat": return care?.heatHeld == true ? "Cooling" : ""
        case "sailing":
            // The only metric that needs the policy inputs; build them here instead of on
            // every menu-bar update for every item.
            var inputs = policyInputs; inputs.percent = battery.percent; inputs.charging = battery.charging
            inputs.physicalAdapter = battery.physicalAdapter; inputs.externalPower = battery.plugged; inputs.batteryWatts = battery.watts
            return ChargePolicy.sailingActive(inputs) ? "Sailing" : ""
        case "topUp": return care?.topUp == true ? "Top Up" : ""
        default: return "—"
        }
    }
    @discardableResult
    func moveWidget(_ source: String, relativeTo target: String, placement: WidgetOrder.Placement = .before) -> Bool {
        guard let order = WidgetOrder.moving(source, relativeTo: target, in: state.preferences.widgetOrder, placement: placement) else { return false }
        state.preferences.widgetOrder = order
        persist()
        return true
    }
    func exportDiagnostics() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "ChargeGarden-Diagnostics.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let report = "ChargeGarden 3\n" + ProcessInfo.processInfo.operatingSystemVersionString + "\nBattery: \(battery.percent)% · \(temperatureText)\n\n" + details
        do { try report.write(to: url, atomically: true, encoding: .utf8); message = "Diagnostics saved." } catch { message = error.localizedDescription }
    }
    func backupSettings() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "ChargeGarden-Settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try StateStore(url: url).save(state, explicitlyReplacing: true); message = "Settings backup saved." } catch { message = error.localizedDescription }
    }
    func restoreSettings() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try replaceSettings(StateStore(url: url).load(), backupExtension: "before-restore")
            message = "Settings restored. Hardware controls are unchanged until applied."
        } catch { message = "Settings were not restored: " + error.localizedDescription }
    }
}

extension BatteryModel {
    func applyEnergyMode(_ mode: String, source: String) async throws {
        guard gardenReady else { throw AutomationError.helperUnavailable }
        guard !busy else { throw AutomationError.command("Another operation is running.") }
        busy = true; defer { busy = false }
        _ = try await backend.request("/garden/power", payload: ["source": source, "mode": mode])
    }
    func applyEnergyPolicy(_ policy: String, high: Bool) async throws {
        let enabledMode = high ? "high" : "low"
        guard policy == "battery" || policy == "adapter" else {
            return try await applyEnergyMode(policy == "always" ? enabledMode : "automatic", source: "both")
        }

        guard gardenReady else { throw AutomationError.helperUnavailable }
        guard !busy else { throw AutomationError.command("Another operation is running.") }
        busy = true
        defer { busy = false }

        let snapshot = try await backend.request("/garden/power", payload: nil)
        guard let modes = try JSONSerialization.jsonObject(with: snapshot) as? [String: Any],
              let batteryMode = modes["battery"] as? String,
              let adapterMode = modes["adapter"] as? String else {
            throw AutomationError.command("The helper did not report both power modes.")
        }
        let changes = [
            (source: "battery", original: batteryMode, mode: policy == "battery" ? enabledMode : "automatic"),
            (source: "adapter", original: adapterMode, mode: policy == "adapter" ? enabledMode : "automatic"),
        ]
        do {
            for change in changes {
                _ = try await backend.request("/garden/power", payload: ["source": change.source, "mode": change.mode])
            }
        } catch let writeError {
            var failedSources: [String] = []
            for change in changes {
                do {
                    _ = try await backend.request("/garden/power", payload: ["source": change.source, "mode": change.original])
                } catch { failedSources.append(change.source) }
            }
            if !failedSources.isEmpty {
                throw AutomationError.command(writeError.localizedDescription + " Could not restore the original power mode for " + failedSources.joined(separator: " and ") + ".")
            }
            throw writeError
        }
    }
    /// Applies both MagSafe controls; Off During Sleep needs the garden helper, the mode only batt.
    func applyMagSafeSettings(indicate: Bool, setting: MagSafeSettings.LEDSetting) async {
        state.preferences.magSafeIndicate = indicate; persist()
        await backendSetting(["magsafe-led", MagSafeSettings.helperMode(indicate: indicate, setting: setting)])
        if setting != .alwaysOff, (care?.magSafeOffDuringSleep ?? false) != (setting == .offDuringSleep) {
            await changeCare(["magSafeOffDuringSleep": setting == .offDuringSleep])
        }
    }
}
