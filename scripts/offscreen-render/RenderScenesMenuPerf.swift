import SwiftUI
import AppKit
import Combine


/// Lets the poll measurement vary the synthetic wattage between reads. nil keeps the fixture exact.
final class PollBatterySource: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Double?
    var watts: Double? {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
    func reading(from fixed: BatterySnapshot) -> BatterySnapshot {
        guard let watts else { return fixed }
        var reading = fixed; reading.watts = watts
        return reading
    }
}
let pollSource = PollBatterySource()

/// Counts read-only battery-provider entries during the hosted idle measurement. The provider
/// itself is a fixed synthetic snapshot; the count is the evidence that a timer/notification
/// actually woke the model and performed work.
final class IdleBatteryReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var reads = 0
    private let snapshot: BatterySnapshot
    init(snapshot: BatterySnapshot) { self.snapshot = snapshot }
    func read() -> BatterySnapshot {
        lock.lock(); reads += 1; lock.unlock()
        return snapshot
    }
    func count() -> Int {
        lock.lock(); defer { lock.unlock() }
        return reads
    }
}

/// Counting wrapper around the renderer's read-only helper. It measures endpoint cadence while
/// preserving the fixture responses and the write-refusal contract.
final class IdleCountingBackend: ChargingBackend {
    private let wrapped = ReadOnlyHelper()
    private let lock = NSLock()
    private var hitCounts: [String: Int] = [:]
    private var writeDescriptions: [String] = []
    private func record(_ endpoint: String) {
        lock.lock(); hitCounts[endpoint, default: 0] += 1; lock.unlock()
    }
    private func recordWrite(_ endpoint: String, detail: String) {
        lock.lock(); writeDescriptions.append(detail.isEmpty ? endpoint : "\(endpoint)[\(detail)]"); lock.unlock()
    }
    func request(_ endpoint: String, payload: [String: Any]?) async throws -> Data {
        record(endpoint)
        if let payload { recordWrite(endpoint, detail: payload.keys.sorted().joined(separator: ";")) }
        return try await wrapped.request(endpoint, payload: payload)
    }
    func rawRequest(_ endpoint: String, method: String, body: Data?) async throws -> Data {
        record(endpoint)
        recordWrite(endpoint, detail: method)
        return try await wrapped.rawRequest(endpoint, method: method, body: body)
    }
    var totalHits: Int {
        lock.lock(); defer { lock.unlock() }
        return hitCounts.values.reduce(0, +)
    }
    func hitSnapshot() -> [String: Int] {
        lock.lock(); defer { lock.unlock() }
        return hitCounts
    }
    func hitDeltaDescription(since start: [String: Int]) -> String {
        lock.lock(); defer { lock.unlock() }
        let parts = Set(hitCounts.keys).union(start.keys).sorted().compactMap { key -> String? in
            let delta = (hitCounts[key] ?? 0) - (start[key] ?? 0)
            return delta > 0 ? "\(key)=\(delta)" : nil
        }
        return parts.isEmpty ? "none" : parts.joined(separator: ",")
    }
    var writes: [String] {
        lock.lock(); defer { lock.unlock() }
        return writeDescriptions
    }
}

/// Process-local CPU and resident-memory sample for the idle model measurement. Using rusage
/// avoids any external monitor process and keeps the measurement inside the headless fixture.
struct IdleProcessSample {
    var cpuSeconds: Double
    var residentBytes: UInt64
    static func read() -> IdleProcessSample {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
        let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
            }
        }
        return IdleProcessSample(cpuSeconds: user + system, residentBytes: result == KERN_SUCCESS ? info.resident_size : 0)
    }
}

extension RenderContext {
    /// Measures a real production BatteryModel polling loop with fake read-only inputs. No window
    /// is attached, the helper is the same write-refusing fixture as the visual renders, and all
    /// state files live under the renderer's temporary directory. The first read is warm-up; the
    /// measurement window starts only after that initial launch work has drained.
    @MainActor func renderIdlePerf() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        let requestedSeconds = Double(ProcessInfo.processInfo.environment["CG_IDLE_SECONDS"] ?? "") ?? 125
        let seconds = max(5, requestedSeconds)
        let idleTemp = temp.appendingPathComponent("idleperf")
        try? FileManager.default.createDirectory(at: idleTemp, withIntermediateDirectories: true)
        let counter = IdleBatteryReadCounter(snapshot: fixed)
        let countingBackend = IdleCountingBackend()
        let idleModel = BatteryModel(backend: countingBackend,
                                     store: StateStore(url: idleTemp.appendingPathComponent("state.json")),
                                     startPolling: true,
                                     expectedHelperRelease: helper.bundled,
                                     batteryReader: { counter.read() },
                                     now: { Date() },
                                     dailyStats: DailyStatsStore(url: idleTemp.appendingPathComponent("daily.json")),
                                     monotonicNow: { ProcessInfo.processInfo.systemUptime },
                                     socSampler: FixtureSoCSampler())
        idleModel.state.preferences.onboardingCompleted = true

        func pump(_ slice: TimeInterval = 0.05) {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(slice))
        }
        // A timer closure runs directly on the run loop, but the refresh it creates is a
        // MainActor task. This measurement function is itself on the MainActor; if it immediately
        // re-enters a blocking run-loop turn, the queued task can never start. Yield after every
        // pump until timer tasks and refresh state have had a chance to drain. In the real app the
        // NSApplication event loop performs this interleaving naturally.
        func drainMainActorWork() async {
            let deadline = Date().addingTimeInterval(1)
            while Date() < deadline {
                let tasksSettled = idleModel.timerFireProbe.taskCount() >= idleModel.timerFireProbe.count()
                if tasksSettled && !idleModel.refreshing && idleModel.inFlightRead == nil { return }
                await Task.yield()
            }
        }
        let warmupDeadline = Date().addingTimeInterval(5)
        while counter.count() == 0 && Date() < warmupDeadline {
            pump()
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        // Let the launch-time helper/config burst finish before opening the measurement window.
        let settleEnd = Date().addingTimeInterval(1)
        while Date() < settleEnd {
            pump()
            try? await Task.sleep(nanoseconds: 5_000_000)
        }

        let startDate = Date()
        let startTimerFireDate = idleModel.timer?.fireDate
        let startSample = IdleProcessSample.read()
        let startReads = counter.count()
        let startHits = countingBackend.totalHits
        let startHitCounts = countingBackend.hitSnapshot()
        let startWrites = countingBackend.writes
        while Date().timeIntervalSince(startDate) < seconds {
            // Block in the run loop rather than spin it. The loop itself is only the host for the
            // production timer; frequent artificial pumping would be measured as model idle CPU.
            // Each return is followed by a MainActor yield so timer-created work can actually run.
            let remaining = seconds - Date().timeIntervalSince(startDate)
            pump(min(5, max(0.05, remaining)))
            await drainMainActorWork()
        }
        let elapsed = Date().timeIntervalSince(startDate)
        let endSample = IdleProcessSample.read()
        let readDelta = counter.count() - startReads
        let hitDelta = countingBackend.totalHits - startHits
        let endWrites = countingBackend.writes
        let writeDelta = Array(endWrites.dropFirst(startWrites.count))
        let cpuDelta = endSample.cpuSeconds - startSample.cpuSeconds
        let memoryDelta = Int64(endSample.residentBytes) - Int64(startSample.residentBytes)
        print(String(format: "idleperf duration: %.3f s", elapsed))
        print("idleperf warm-up helper requests: \(startHits) \(startHitCounts.keys.sorted().map { "\($0)=\(startHitCounts[$0] ?? 0)" }.joined(separator: ","))")
        print("idleperf warm-up helper writes attempted: \(startWrites.count) \(startWrites)")
        print(String(format: "idleperf battery provider reads: %d (%.2f/hour)", readDelta, Double(readDelta) * 3600 / elapsed))
        print(String(format: "idleperf helper requests: %d (%.2f/hour) %@", hitDelta, Double(hitDelta) * 3600 / elapsed, countingBackend.hitDeltaDescription(since: startHitCounts)))
        print(String(format: "idleperf cpu: %.4f s over %.3f s (%.4f%%)", cpuDelta, elapsed, cpuDelta * 100 / elapsed))
        print("idleperf resident memory: \(startSample.residentBytes / 1_048_576) MiB -> \(endSample.residentBytes / 1_048_576) MiB (delta \(memoryDelta / 1024) KiB)")
        print("idleperf helper writes attempted: \(writeDelta.count) \(writeDelta)")
        print("idleperf timer: valid=\(idleModel.timer?.isValid == true) interval=\(idleModel.timer?.timeInterval ?? -1) fireDateDelta=\(idleModel.timer?.fireDate.timeIntervalSince(startTimerFireDate ?? startDate) ?? -999) refreshing=\(idleModel.refreshing) inFlight=\(idleModel.inFlightRead != nil) visible=\(idleModel.visibleUI) pollInterval=\(idleModel.pollInterval) fires=\(idleModel.timerFireProbe.count()) probeTasks=\(idleModel.timerFireProbe.taskCount()) taskStarts=\(idleModel.timerTaskStarts) refreshEntries=\(idleModel.refreshEntries) readoutEntries=\(idleModel.readoutEntries)")
        idleModel.timer?.invalidate()
        // Long runs are expected to cross at least one hidden 60 s polling boundary (including
        // tolerance because the timer was created before the measurement window). A fire without
        // a started task or provider read means the host starved the refresh path again; that is
        // invalid performance evidence and must fail rather than produce a reassuring near-zero.
        if seconds >= 100 && (idleModel.timerFireProbe.count() == 0 || idleModel.timerFireProbe.taskCount() == 0 || readDelta == 0) {
            print("idleperf ERROR: timer cadence did not execute the refresh path")
            exit(1)
        }
        exit(0)
    }
}

extension RenderContext {
    @MainActor func renderMenuBar() async {
        // Menu-bar variant review. These are not full-screen or real status-item captures: the
        // sheet uses the same images, font, spacing and attributed-title assembly as the live item,
        // then clips that content inside simulated trailing widths. That makes narrow-menu and
        // notch-adjacent crowding reviewable without putting anything in the user's menu bar.
        var menuReading = fixed
        menuReading.percent = 72
        menuReading.hardwarePercent = 71.8
        menuReading.plugged = false
        menuReading.physicalAdapter = false
        menuReading.charging = false
        menuReading.watts = -12.5
        let percent = MetricFormatting.text("percentage", battery: menuReading, fahrenheit: false) ?? "—"
        let remaining = model.measuredTimeEstimate(snapshot: menuReading, now: now).map { BatteryTimeCalculationCopy.menuText($0) } ?? "—"
        let power = MetricFormatting.text("power", battery: menuReading, fahrenheit: false) ?? "—"
        let variants: [(name: String, values: [(key: String, value: String)], spacing: Double, hidden: [String], mainIcon: Bool)] = [
            ("icon only", [], 5, [], true),
            ("percent", [("percentage", percent)], 5, [], true),
            ("time remaining", [("remaining", remaining)], 5, [], true),
            ("compact", [("percentage", percent), ("remaining", remaining), ("power", power)], 5, ["remaining", "power"], false),
        ]
        for theme in ["light", "dark"] {
            let dark = theme == "dark"
            let ink: NSColor = dark ? .white : NSColor(calibratedWhite: 0.04, alpha: 1)
            let base = StatusIcon.image(base: "leaf", badge: nil, description: "ChargeGarden menu bar fixture")
            let icon = base.map { StatusIcon.tinted($0, color: ink, key: "menubar-review|\(theme)") }
            let rows = variants.map { variant -> MenuBarReviewRow in
                let title = MenuBarLayout.attributedTitle(values: variant.values, menuSpacing: variant.spacing, hiddenIcons: variant.hidden, color: ink, tintKey: theme)
                return MenuBarReviewRow(name: variant.name, icon: variant.mainIcon ? icon : nil, title: title)
            }
            writeMenuBarReview(rows: rows, dark: dark, to: out.appendingPathComponent("\(theme)-menubar-variants.png"))
        }
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderMenuCatalog() async {
        // Menu-bar item catalog with some metrics selected (relay5 R5-2): selection must be
        // visible, and long Portuguese metric names must not truncate, at default and large type.
        model.state.preferences.menuItems = ["percentage", "health", "temperature", "remaining", "adapterPower", "heat"]
        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            for (suffix, size) in [("", DynamicTypeSize.large), ("-a11y1", DynamicTypeSize.accessibility1)] {
                await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                    ScrollView { VStack(alignment: .leading, spacing: 16) { MenuBarSettings(model: model) }.padding(18) }
                        .toggleStyle(SettingsSwitchStyle()).buttonStyle(PillButtonStyle())
                }.dynamicTypeSize(size), size: CGSize(width: 760, height: size == .large ? 1_150 : 1_700), dark: theme == "dark",
                            to: out.appendingPathComponent("\(theme)-menucatalog\(suffix).png"))
            }
        }
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderPerf() async {
        // Hosted-view timing (relay5 area D): offscreen NSHostingView creation, layout and draw
        // for the popover and dashboard, and the cost of one live battery update on an already
        // hosted tree. A realistic full day of history: the last hour at 5 s, the rest at the
        // one-minute compaction spacing (~2,100 points), shown in the 24 h window.
        setvbuf(stdout, nil, _IOLBF, 0)
        var day: [TelemetryPoint] = []
        var t = now.addingTimeInterval(-86_400)
        var i = 0
        while t <= now {
            let pct = 50 + 30 * sin(Double(i) / 90)
            day.append(TelemetryPoint(time: t, percent: pct, temperature: 29 + sin(Double(i) / 40), batteryWatts: 10 * sin(Double(i) / 30),
                                      systemWatts: 14 + 4 * sin(Double(i) / 17), health: 79, cycles: 676, healthAvailable: true, cyclesAvailable: true, plugged: true))
            t = t.addingTimeInterval(now.timeIntervalSince(t) > 3_600 ? 60 : 5); i += 1
        }
        model.telemetry.points = day
        model.state.preferences.graphMinutes = 1_440
        model.state.preferences.theme = "light"
        print("perf fixture points: \(day.count)")
        func median(_ values: [Double]) -> Double { let s = values.sorted(); return s[s.count / 2] }
        func host<V: View>(_ view: V, size: CGSize) -> (NSHostingView<AnyView>, NSWindow) {
            let host = NSHostingView(rootView: AnyView(view.frame(width: size.width, height: size.height)))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host; window.orderBack(nil)
            return (host, window)
        }
        // Main-thread cost (SwiftUI graph update + layout) is timed separately from the
        // software rasterisation `cacheDisplay` performs: in the running app Core Animation
        // draws shadows and blurs on the GPU, so only the first number is main-thread work.
        func pump() { RunLoop.current.run(mode: .default, before: Date()) }
        /// An offscreen window has no display link, so a live timeline otherwise re-enters layout as
        /// fast as the run loop turns. One turn per 120 Hz tick reproduces the pace of a real screen.
        func displayTick() { pump(); usleep(8_333) }
        func layout(_ host: NSView) { pump(); host.layoutSubtreeIfNeeded() }
        func raster(_ host: NSView) {
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: rep) }
        }
        /// Wall timings balloon whenever another process preempts the offscreen renderer (this
        /// build machine often runs several compiles at once). These closures are synchronous
        /// main-thread work, so thread CPU time is the meaningful and reproducible cost.
        func mainThreadTime() -> CFAbsoluteTime {
            var value = timespec()
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &value)
            return CFAbsoluteTime(value.tv_sec) + CFAbsoluteTime(value.tv_nsec) / 1_000_000_000
        }
        func report(_ name: String, _ values: [Double]) {
            print(String(format: "PERF %-50@ median %8.2f ms  (min %.2f, max %.2f)", name as NSString, median(values), values.min()!, values.max()!))
        }
        func cold<V: View>(_ name: String, size: CGSize, runs: Int = 7, _ make: () -> V) {
            var layoutTimes: [Double] = [], rasterTimes: [Double] = []
            for _ in 0..<runs {
                let start = mainThreadTime()
                let (h, w) = host(make(), size: size)
                layout(h)
                let mid = mainThreadTime()
                raster(h)
                layoutTimes.append((mid - start) * 1000); rasterTimes.append((mainThreadTime() - mid) * 1000)
                w.orderOut(nil)
            }
            report(name + " · host+update+layout", layoutTimes)
            report(name + " · software raster", rasterTimes)
        }
        func update<V: View>(_ name: String, size: CGSize, runs: Int = 15, recordHistory: Bool = false, wattsOnly: Bool = false, _ make: () -> V) async {
            let (h, w) = host(make(), size: size)
            layout(h); raster(h)
            try? await Task.sleep(nanoseconds: 300_000_000)
            var times: [Double] = []
            for run in 0..<runs {
                var reading = fixed
                if wattsOnly {
                    // High-frequency reads mostly move watts while percent stays constant for many
                    // minutes. Keep the sign negative too: flipping charge/discharge every sample is
                    // a mode transition, not ordinary live jitter.
                    reading.percent = 64; reading.plugged = false; reading.physicalAdapter = false; reading.charging = false
                    reading.watts = -(6 + Double(run % 5) * 0.35)
                } else {
                    reading.percent = 60 + run % 20; reading.watts = Double(run % 7) - 3
                }
                let start = mainThreadTime()
                _ = model.recordBatterySnapshot(reading, at: now.addingTimeInterval(Double(run + 1)))
                if recordHistory { model.telemetry.append(reading, minimumSpacing: 0) }
                layout(h)
                times.append((mainThreadTime() - start) * 1000)
            }
            w.orderOut(nil)
            report(name + " · update+layout", times)
        }
        // CG_PERF_FOCUS=dashupdate loops only the dashboard update, long enough to `sample`.
        if ProcessInfo.processInfo.environment["CG_PERF_FOCUS"] == "dashupdate" {
            model.selectedTab = "dashboard"
            await update("dashboard live battery update (focus loop)", size: CGSize(width: 1000, height: 1300), runs: 400) { ReferenceAppView(model: model) }
            exit(0)
        }
        // CG_PERF_FOCUS=poll drives whole production refreshes (battery read, helper reads, chip
        // sample) and reports how many separate layout passes one poll costs. Properties published
        // in one run-loop turn share a pass; publications split by an await each pay for their own.
        if ProcessInfo.processInfo.environment["CG_PERF_FOCUS"] == "poll" {
            for (name, dashboard) in [("dashboard", true), ("popover", false)] {
                model.selectedTab = "dashboard"
                let (h, w) = dashboard ? host(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 1300))
                                       : host(PopoverRoot(model: model), size: PopoverLayout.preferredSize)
                layout(h); raster(h)
                try? await Task.sleep(nanoseconds: 300_000_000)
                func field(_ view: NSView) -> NSTextField? {
                    if let text = view as? NSTextField, text.isEditable, text.stringValue == String(model.chargeLimitTarget) { return text }
                    return view.subviews.lazy.compactMap(field).first
                }
                let original = field(h)
                // SwiftUI lays out from a run-loop observer while this function is suspended, so
                // the honest number is all main-thread CPU spent during the poll's window.
                var turns = 0, pending = false, pollTimes: [Double] = [], fieldKept = 0
                let watch = model.objectWillChange.sink { _ in
                    guard !pending else { return }
                    pending = true; turns += 1
                    DispatchQueue.main.async { pending = false }
                }
                let polls = 12
                for run in 0..<polls {
                    model.lastReusableRead = nil
                    pollSource.watts = 6 + Double(run % 5) * 0.35
                    let start = mainThreadTime()
                    await model.refresh(background: true)
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    layout(h)
                    pollTimes.append((mainThreadTime() - start) * 1000)
                    if let original, field(h) === original { fieldKept += 1 }
                }
                watch.cancel(); w.orderOut(nil)
                report("\(name) whole poll · main-thread CPU", pollTimes)
                print(String(format: "PERF %@ publishing turns per poll %.2f · charge field kept %d of %d polls", name as NSString, Double(turns) / Double(polls), fieldKept, polls))
            }
            exit(0)
        }
        // CG_PERF_FOCUS=interact measures what a user waits for: each frame of a live window resize,
        // and opening every page from the sidebar.
        if ProcessInfo.processInfo.environment["CG_PERF_FOCUS"] == "interact" {
            model.selectedTab = "dashboard"
            let loops = ProcessInfo.processInfo.environment["CG_PERF_LOOPS"].flatMap(Int.init) ?? 1 // more, to `sample`
            // Unlike `host`, no fixed frame: the content must follow the window.
            let h = NSHostingView(rootView: ReferenceAppView(model: model))
            h.sizingOptions = []
            let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1000, height: 1300), styleMask: [.borderless], backing: .buffered, defer: false)
            w.contentView = h; w.orderBack(nil)
            layout(h); raster(h)
            try? await Task.sleep(nanoseconds: 300_000_000)
            func resize(_ name: String) {
                var frames: [Double] = []
                for step in (0..<loops).flatMap({ _ in 0..<48 }) {
                    let start = mainThreadTime()
                    let width = 900 + 8 * CGFloat(step < 24 ? step : 48 - step)
                    w.setContentSize(CGSize(width: width, height: 1300))
                    layout(h)
                    precondition(h.frame.width == width, "the hosted view did not follow the window")
                    frames.append((mainThreadTime() - start) * 1000)
                }
                report("\(name) live resize · per frame", frames)
            }
            let only = ProcessInfo.processInfo.environment["CG_PERF_SURFACE"] // "resize" or one page
            if only == nil || only == "resize" { resize("dashboard") }
            for tab in only.map({ $0 == "resize" ? [] : [$0] }) ?? ["insights", "charge", "sleep", "energy", "schedule", "shortcuts", "menubar", "popover", "appearance", "magsafe", "general", "features", "dashboard"] {
                var opens: [Double] = []
                for _ in 0..<(5 * loops) {
                    model.selectedTab = tab == "support" ? "general" : "support"
                    layout(h); pump()
                    let start = mainThreadTime()
                    model.selectedTab = tab
                    layout(h)
                    opens.append((mainThreadTime() - start) * 1000)
                }
                report("open \(tab)", opens)
                if tab == "insights", only == nil { resize("insights") }
            }
            w.orderOut(nil)
            exit(0)
        }
        // CG_PERF_FOCUS=animate leaves the UI untouched and reports the main-thread share its
        // continuous animations use. Needs a build whose timelines were not pinned for snapshots.
        if ProcessInfo.processInfo.environment["CG_PERF_FOCUS"] == "animate" {
            let only = ProcessInfo.processInfo.environment["CG_PERF_SURFACE"]
            for (name, charging) in [("charging", true), ("on battery", false)] {
                var reading = fixed
                reading.percent = 64; reading.plugged = charging; reading.physicalAdapter = charging; reading.charging = charging; reading.watts = charging ? 22 : -9
                _ = model.recordBatterySnapshot(reading, at: now)
                for (surface, dashboard) in [("dashboard", true), ("popover", false)] where only.map({ surface == $0 }) ?? true {
                    let (h, w) = dashboard ? host(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 1300))
                                           : host(PopoverRoot(model: model), size: PopoverLayout.preferredSize)
                    layout(h)
                    let settle = Date().addingTimeInterval(1)
                    while Date() < settle { displayTick() }
                    let start = mainThreadTime(), wall = Date()
                    while Date().timeIntervalSince(wall) < 3 { displayTick() }
                    print(String(format: "PERF animate %@ %@ main thread %.2f%%", surface as NSString, name as NSString, (mainThreadTime() - start) * 100 / Date().timeIntervalSince(wall)))
                    w.orderOut(nil)
                    w.contentView = nil // or its timelines keep running under the next measurement
                }
            }
            exit(0)
        }
        // CG_PERF_FOCUS=popovercold repeats only hosted popover creation/update/layout. It omits
        // software rasterisation deliberately so a sample attributes the main-thread cost a user
        // waits for when the popover's warm hosting controller has expired.
        if ProcessInfo.processInfo.environment["CG_PERF_FOCUS"] == "popovercold" {
            var popoverColdTimes: [Double] = []
            for _ in 0..<240 {
                // Drain each host/window before the next iteration. Without this the loop measures
                // autorelease-pool growth rather than the repeatable cold-open cost.
                autoreleasepool {
                    let start = mainThreadTime()
                    let (h, w) = host(PopoverRoot(model: model), size: PopoverLayout.preferredSize)
                    layout(h)
                    popoverColdTimes.append((mainThreadTime() - start) * 1000)
                    w.orderOut(nil)
                }
            }
            report("popover cold (focus loop) · host+update+layout", popoverColdTimes)

            // Reattaching the same hosted view to a new window is the closest offscreen model of
            // production's warm-hosting-controller/cold-popover-window reopen. It separates SwiftUI
            // graph reuse from the unavoidable new window/surface cost.
            var reattachTimes: [Double] = []
            autoreleasepool {
                let (h, w) = host(PopoverRoot(model: model), size: PopoverLayout.preferredSize)
                layout(h)
                w.orderOut(nil)
                w.contentView = nil
                for _ in 0..<120 {
                    autoreleasepool {
                        let start = mainThreadTime()
                        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: PopoverLayout.preferredSize.width, height: PopoverLayout.preferredSize.height), styleMask: [.borderless], backing: .buffered, defer: false)
                        window.contentView = h
                        window.orderBack(nil)
                        layout(h)
                        reattachTimes.append((mainThreadTime() - start) * 1000)
                        window.orderOut(nil)
                        window.contentView = nil
                    }
                }
            }
            report("popover warm host/cold window · attach+layout", reattachTimes)
            exit(0)
        }
        cold("popover cold", size: PopoverLayout.preferredSize) { PopoverRoot(model: model) }
        await update("popover live battery update", size: PopoverLayout.preferredSize) { PopoverRoot(model: model) }
        model.selectedTab = "dashboard"
        cold("dashboard cold (24 h)", size: CGSize(width: 1000, height: 1300)) { ReferenceAppView(model: model) }
        await update("dashboard live battery update (24 h)", size: CGSize(width: 1000, height: 1300)) { ReferenceAppView(model: model) }
        await update("dashboard live watts update (24 h)", size: CGSize(width: 1000, height: 1300), wattsOnly: true) { ReferenceAppView(model: model) }
        await update("dashboard live telemetry update (24 h)", size: CGSize(width: 1000, height: 1300), recordHistory: true) { ReferenceAppView(model: model) }
        model.selectedTab = "insights"
        cold("insights cold", size: CGSize(width: 1000, height: 1300)) { ReferenceAppView(model: model) }
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }
}
