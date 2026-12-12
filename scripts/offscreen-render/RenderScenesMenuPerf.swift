import SwiftUI
import AppKit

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
