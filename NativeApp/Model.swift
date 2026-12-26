import SwiftUI
import AppKit
import ServiceManagement

/// Which family the status line currently belongs to. Connection states are regenerated in the
/// active copy language on each helper poll; every action/error message marks itself transient so
/// a later connection refresh cannot silently overwrite it.
enum HelperConnectionMessage: Equatable {
    case connecting, helperError(DaemonErrorCode), connected, updateAvailable, needsUpdate, installOrReconnect, transient
}

@MainActor final class BatteryModel: ObservableObject {
    private static let productionShared = BatteryModel()
#if SELF_TEST
    /// Headless checks replace the singleton before calling the real App Intent entry points.
    /// Production keeps the same lazily created shared model and never sees this override.
    static var sharedOverride: BatteryModel?
#endif
    static var shared: BatteryModel {
#if SELF_TEST
        if let sharedOverride { return sharedOverride }
#endif
        return productionShared
    }
    @Published var battery = BatterySnapshot()
    /// Canonical battery-readout state shared by the menu bar and popover. It is deliberately
    /// not @Published: menu-only reads must not re-layout a hidden dashboard. StatusBarController
    /// listens through readoutDidChange, while visible SwiftUI surfaces are invalidated through
    /// `battery` and readoutRevision.
    var readout = BatteryReadout()
    /// Visible-only invalidation for time-only freshness changes and successful-refresh times.
    /// It increments only while popover/dashboard UI is on screen; hidden SwiftUI windows continue
    /// to rely on the selective battery publication below instead of redrawing for menu reads.
    @Published var readoutRevision = 0
    /// One invalidation when a window/popover appears or disappears. Continuous decorative
    /// animation reads `uiVisible`; without this publication a hidden TimelineView could keep
    /// its last visible `paused: false` schedule alive even though nothing is on screen.
    @Published var visibilityRevision = 0
    var readoutDidChange: (@MainActor () -> Void)?
    let batteryReader: @Sendable () async -> BatterySnapshot
    /// Injectable wall clock for deterministic ordering checks and for dating a read when it began.
    let now: () -> Date
    /// Monotonic clock used only for throttling duplicate reads. Wall-clock freshness and display
    /// timestamps deliberately stay on `now`; a wall-clock correction must not stretch or compress
    /// the provider throttle.
    let monotonicNow: () -> TimeInterval
    /// The maximum age of an automatic successful read reused by another automatic trigger. Two
    /// seconds never exceeds the fastest user-selectable update interval, so it only collapses
    /// truly duplicate timer/notification bursts rather than lowering the requested sample rate.
    static let automaticReadoutReuseWindow: TimeInterval = 2
    var lastReusableRead: (uptime: TimeInterval, snapshot: BatterySnapshot)?
    var inFlightRead: BatteryReadFlight?
#if SELF_TEST
    /// Thread-safe probe for renderer evidence: the timer closure itself is not actor-isolated,
    /// so a plain MainActor integer cannot distinguish "timer fired" from "task never started".
    final class TimerFireProbe: @unchecked Sendable {
        private let lock = NSLock()
        private var fires = 0
        private var tasks = 0
        func increment() { lock.lock(); fires += 1; lock.unlock() }
        func taskStarted() { lock.lock(); tasks += 1; lock.unlock() }
        func count() -> Int { lock.lock(); defer { lock.unlock() }; return fires }
        func taskCount() -> Int { lock.lock(); defer { lock.unlock() }; return tasks }
    }
    let timerFireProbe = TimerFireProbe()
    var timerTaskStarts = 0
    var refreshEntries = 0
    var readoutEntries = 0
    /// Counts UI-originated retry requests before the pending-read guard, so the hosted-control
    /// check can prove a disabled control swallowed a second click instead of merely coalescing it.
    var manualRetryRequests = 0
    /// Marks the hosted readout line as visible so it is invalidated exactly like an open popover,
    /// without starting the visibility refresh (which would add provider calls to the fixture).
    var readoutVisibleForChecks = false
#endif
    @Published var state = SavedState()
    @Published var ready = false
    @Published var gardenReady = false
    /// The connected helper supports the current protocol and is at least the bundled release.
    @Published var helperCurrent = false
    /// A request to the helper has failed since the last successful one: it is not installed,
    /// not running or not answering. Stays false while the first connection is still pending.
    @Published var helperUnreachable = false
    static let currentHelperProtocol = 5
    let expectedHelperRelease: String?
    @Published var competingController = false
    @Published var busy = false
    var helperMessageKind: HelperConnectionMessage = .connecting
    @Published var message = CopyText.tr("Connecting to charging helper…") {
        didSet {
            if message != helperConnectionMessageText(helperMessageKind) { helperMessageKind = .transient }
        }
    }
    /// User-visible footer text. Connection states are regenerated from their semantic kind so a
    /// live language switch never leaves English behind until the next helper poll; action/error
    /// messages are transient event copy and remain as recorded.
    var displayMessage: String {
        helperMessageKind == .transient ? message : helperConnectionMessageText(helperMessageKind)
    }

    @Published var capabilities = Capabilities()
    @Published var care: GardenStatus?
    @Published var config: [String: Any] = [:]
    @Published var calibration: [String: Any] = [:]
    /// Live calibration state is safety-critical. A failed optional telemetry read is therefore
    /// explicit rather than looking like Idle or keeping a stale phase alive.
    @Published var calibrationReadFailed = false
    @Published var careValues: [String: Any] = [:]
    @Published var energyApps: [EnergyApp] = []
    @Published var energyError = AppText.ActionCopy.installHelperForMeasuredEnergy
    @Published var powerModes: [String: Any] = [:]
    /// Energy-mode controls must not silently reuse a stale mode after the helper read fails.
    @Published var powerModesReadFailed = false
    let telemetry = TelemetryHistory()
    let milestones = BatteryMilestones()
    /// One row per day of health/capacity/cycles — the long-term record behind Insights.
    let dailyStats: DailyStatsStore
    let sleepExtras = SleepExtras()
    var lastDetailsError: String?
    @Published var lowPowerBattery = false
    @Published var lowPowerAdapter = false
    @Published var loginEnabled = false
    @Published var selectedTab = "dashboard"
    /// Dashboard layout edit mode; Settings → Appearance can open the dashboard directly into it.
    @Published var dashboardLayoutEditing = false
    /// Exact control requested by settings search; consumed by the window scroll view once shown.
    @Published var settingsSearchTarget: SettingsSearchTarget?
    /// False while another user's session is on screen (Fast User Switching).
    @Published var sessionActive = true
    var appClosedResumeChecked = false
    var reportingExternalDisplay = false
    var timer: Timer?
    var refreshing = false
    let backend: ChargingBackend
    let store: StateStore
    let awake = AwakeController()
    private var observers: [NSObjectProtocol] = []
    var lastActivityRead = Date.distantPast
    // Power-efficiency state: the app polls quickly only while a window or the popover is on
    // screen, re-reads static data rarely and only republishes values that actually changed, so
    // SwiftUI and the menu bar do not redraw on every tick.
    private(set) var polling = false
    var visibleUI = false
    var lastCompatibilityRead = Date.distantPast
    var lastConfigData: Data?
    var lastConfigPoll = Date.distantPast
    var lastCareData: Data?
    var lastCalibrationData: Data?
    var lastPowerData: Data?
    var pendingRefresh: Task<Void, Never>?
    private var powerSourceMonitor: PowerSourceMonitor?
    /// Chip power breakdown for Power Flow; sampled only while that widget can be seen.
    @Published var socPower: SoCPower?
    let socSampler: SoCPowerSampler
    var socSampling = false
    var lastSoCPowerSampleUptime: TimeInterval?
    /// The cap macOS itself enforces (Charge Limit / Optimized Battery Charging), if any.
    @Published var macOSPolicy: MacOSChargePolicy?
    /// "Charged above the limit" notice, evaluated once shortly after launch.
    @Published var launchNotice: AppNotice?
    let launchDate = Date()
    var launchCheckDone = false
    var reconnectNotified = false
    var lastPolicyRead = Date.distantPast
    var lastHelperVersionCheckedFor: Int?
    var lastHelperCurrent = false
    var lastVersionPoll = Date.distantPast
    var lastCalibrationPoll = Date.distantPast
    var lastBackgroundHelperPoll = Date.distantPast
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
    var pollInterval: Double {
        visibleUI ? max(2, min(20, state.preferences.updateInterval)) : TelemetryHistory.storedSampleSpacing
    }
    func update<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<BatteryModel, T>, _ value: T) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }
    /// Records the latest battery read. The display snapshot is the last *successful* reading:
    /// an unavailable attempt must not erase honest values, but freshness will degrade and the
    /// user gets a read-only retry. `time` is when the read began, and `generation` is the
    /// transition generation at that moment, so a read that completes after a newer wake/unplug
    /// event is still dated before it. Returns the attempted reading itself for safety-sensitive
    /// precondition checks, which must not use a stale successful value as if it were live.
    /// Reads the battery through the injected source and records it in the shared readout.
    /// Overlapping triggers await one in-flight provider call instead of issuing another, and the

    /// Assign one of the helper-connection status lines without letting the `message` observer
    /// misclassify it as an action result. The observer compares against the current kind, so an
    /// action message automatically becomes transient even when assigned in another file.
    func setHelperConnectionMessage(_ kind: HelperConnectionMessage) {
        helperMessageKind = kind
        update(\.message, helperConnectionMessageText(kind))
    }

    func helperConnectionMessageText(_ kind: HelperConnectionMessage) -> String {
        switch kind {
        case .connecting:
            return CopyText.tr("Connecting to charging helper…")
        case .helperError(let code):
            return CopyText.format("Helper: {error}", values: ["error": DaemonErrorCopy.text(code)])
        case .connected:
            return CopyText.tr("Charging helper connected")
        case .updateAvailable:
            return CopyText.tr("Charging helper connected · an update is available.")
        case .needsUpdate:
            return CopyText.tr("Update the helper to enable the new battery-care features.")
        case .installOrReconnect:
            return CopyText.tr("Install or reconnect the charging helper to enable controls.")
        case .transient:
            return ""
        }
    }

    /// read runs off the main actor so a held or slow provider cannot block either surface.
    /// Automatic triggers within `automaticReadoutReuseWindow` reuse the successful read they
    /// already share; wake and power-source transitions invalidate it immediately, and explicit
    /// retries pass `allowReuse: false` so a user click always means a real provider read.
    /// A caller that joins a read begun before the latest transition waits for exactly one fresh
    /// follow-up read, so neither surface can be released while it still shows pre-event values as
    /// current. At most one follow-up is started per call; if the provider keeps failing or events
    /// keep arriving, the normal timer retries later rather than spinning.
    /// This is intentionally battery-only: it never invokes the privileged helper, never sends
    /// a helper command, and never writes charging or power state.
    /// UI-originated retry. A click while the shared read is pending returns nil and starts
    /// nothing, so the disabled popover control and the disabled menu item have a matching guard
    /// even if a platform delivers a duplicate action. Internal callers use retryBatteryRead()
    /// directly, which still joins the shared flight and performs the one post-transition follow-up.
    /// User-visible safe retry. It is the same read-only path used by the menu bar timer and
    /// performs no helper RPC at all, so it cannot change charge limits or hardware state.
    init(backend: ChargingBackend = LiveBackend(), store: StateStore = .standard, startPolling: Bool = true, expectedHelperRelease: String? = nil, batteryReader: @escaping @Sendable () async -> BatterySnapshot = { BatterySnapshot.read() }, now: @escaping () -> Date = { Date() }, dailyStats: DailyStatsStore? = nil, monotonicNow: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, socSampler: SoCPowerSampler = SoCPowerSampler()) {
        self.backend = backend; self.store = store; self.batteryReader = batteryReader; self.now = now; self.monotonicNow = monotonicNow; self.socSampler = socSampler
        self.dailyStats = dailyStats ?? DailyStatsStore()
        self.expectedHelperRelease = expectedHelperRelease ?? Bundle.main.url(forResource: "chargegarden-helper-version", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        do { state = try store.load() }
        catch { message = AppText.ActionCopy.savedSettingsUnreadable(error.localizedDescription) }
        CopyText.setPreference(state.preferences.copyLanguage)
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
    var lastCompetingCheck = Date.distantPast
}
