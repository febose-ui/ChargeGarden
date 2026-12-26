import SwiftUI
import AppKit
import ServiceManagement

// Split from Model.swift (relay3 item 3): polling timers, coalesced refreshes, helper reads and samplers.
extension BatteryModel {
    var details: String {
        if let lastDetailsError { return lastDetailsError }
        guard let lastConfigData else { return "" }
        return String(decoding: lastConfigData, as: UTF8.self) + (lastCareData.map { "\n\n" + CopyText.tr("Care policy:") + "\n" + String(decoding: $0, as: UTF8.self) } ?? "")
    }

    /// Drops every reading that came from the helper. Used when the socket dies or the helper is
    /// removed: without this the published dictionaries kept their last values, so the app went on
    /// showing a calibration phase, config toggles and power modes from a helper that no longer
    /// exists.
    func clearHelperReadings() {
        update(\.helperCurrent, false)
        // This runs on every poll while the helper cannot be reached, so only real changes publish.
        if care != nil { care = nil }
        if !config.isEmpty { config = [:] }
        if !calibration.isEmpty { calibration = [:] }
        update(\.calibrationReadFailed, false)
        if !careValues.isEmpty { careValues = [:] }
        if !powerModes.isEmpty { powerModes = [:] }
        update(\.powerModesReadFailed, false)
        lastConfigData = nil; lastCareData = nil; lastCalibrationData = nil; lastPowerData = nil
        lastHelperVersionCheckedFor = nil; lastHelperCurrent = false
        lastVersionPoll = .distantPast; lastCalibrationPoll = .distantPast; lastBackgroundHelperPoll = .distantPast; lastConfigPoll = .distantPast
    }

    func restartTimer() {
        guard polling else { return }
        let interval = pollInterval
        if let timer, timer.isValid, timer.timeInterval == interval { return }
        timer?.invalidate()
#if SELF_TEST
        let probe = timerFireProbe
        let next = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            probe.increment()
            Task { @MainActor in
                probe.taskStarted()
                self?.timerTaskStarts += 1
                await self?.refresh(background: true)
            }
        }
#else
        let next = Timer(timeInterval: interval, repeats: true) { [weak self] _ in Task { @MainActor in await self?.refresh(background: true) } }
#endif
        // Generous tolerance lets macOS coalesce wakeups with other work.
        next.tolerance = visibleUI ? min(1, interval * 0.1) : interval * 0.3
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    /// Kernel process-table lookup (~4 ms, off the main thread). App launch/quit observers or
    /// NSWorkspace KVO would subscribe the app to every LaunchServices change in the system,
    /// which measured as the largest remaining background cost.
    nonisolated static func aldenteRunning() -> Bool { processRunning(executableContaining: "/AlDente.app/Contents/MacOS/") }
    func checkCompetingController() {
        let interval: TimeInterval = visibleUI ? 30 : 120
        guard Date().timeIntervalSince(lastCompetingCheck) >= interval else { return }
        lastCompetingCheck = Date()
        Task { [weak self] in
            let running = await Task.detached(priority: .utility) { BatteryModel.aldenteRunning() }.value
            self?.update(\.competingController, running)
        }
    }

    func sampleSoCPower() {
        let uptime = monotonicNow()
        guard !socSampling, SoCPowerSampling.due(lastUptime: lastSoCPowerSampleUptime, now: uptime, requestedInterval: pollInterval) else { return }
        socSampling = true
        lastSoCPowerSampleUptime = uptime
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

    func log(_ title: String, _ result: String, success: Bool, titleOrigin: TaskHistoryTitleOrigin = .application) {
        state.history.insert(TaskHistory(title: title, result: result, success: success, titleOrigin: titleOrigin), at: 0)
        state.history = Array(state.history.prefix(100)); persist()
    }

    /// `background` marks timer- and notification-driven refreshes. While no ChargeGarden UI is on
    /// screen these publish only battery changes the menu bar can show, because every published
    /// change re-lays out the (hidden but alive) dashboard window and its charts.
    func refresh(background: Bool = false) async {
#if SELF_TEST
        refreshEntries += 1
#endif
        let visible = uiVisible
        if visible != visibleUI { visibleUI = visible; visibilityRevision += 1; telemetry.publishesChanges = visible; restartTimer() }
        if visible { telemetry.visiblePublishInterval = TelemetryHistory.visiblePublishInterval(pollInterval: pollInterval) }
        let previousFingerprint = readout.snapshot.menuFingerprint
        let snapshot = await refreshBatteryReadout(background: background)
        let fingerprintChanged = readout.snapshot.menuFingerprint != previousFingerprint
        if visible && onScreen["flow", default: 0] > 0 { sampleSoCPower() }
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
            // Care configuration is almost static compared with the visible battery readout.
            // User-initiated refreshes still fetch it immediately; background ticks reuse it for
            // 30 s on screen (120 s hidden), avoiding a socket round-trip and JSON parse on every
            // visible idle tick while still noticing CLI/external edits promptly.
            if !background || lastConfigData == nil || Date().timeIntervalSince(lastConfigPoll) >= (visible ? 30 : 120) {
                lastConfigPoll = Date()
                let data = try await backend.request("/config", payload: nil)
                if data != lastConfigData { config = (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]; lastConfigData = data }
            }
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
                        do {
                            let data = try await backend.request("/version", payload: nil)
                            let release = try JSONDecoder().decode(String.self, from: data)
                            if release.range(of: #"^\d+\.\d+\.\d+-chargegarden\.\d+\.\d+$"#, options: .regularExpression) != nil {
                                current = release.compare(expectedHelperRelease, options: .numeric) != .orderedAscending
                            }
                        } catch {
                            AppLog.helper.error("Could not read helper version: \(error.localizedDescription, privacy: .private)")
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
            // Calibration progress is live only while a calibration runs; otherwise a CLI-started
            // calibration is discovered on a 20 s cadence on screen (120 s hidden) instead of
            // paying a socket round-trip on every single visible tick.
            // An unknown calibration state is conservative for control safety, but it is not evidence
            // of an active calibration worth a socket request on every visible tick; keep it on the
            // normal cadence until a successful read proves the phase is live.
            if (calibrationActive && !calibrationReadFailed) || Date().timeIntervalSince(lastCalibrationPoll) >= (visible ? 20 : 120) {
                lastCalibrationPoll = Date()
                do {
                    let data = try await backend.request("/telemetry?power=0", payload: nil)
                    if data != lastCalibrationData {
                        do {
                            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AutomationError.daemon(.invalidJSON) }
                            calibration = object["calibration"] as? [String: Any] ?? [:]
                            if calibrationReadFailed { calibrationReadFailed = false }
                            lastCalibrationData = data
                        } catch {
                            if !calibration.isEmpty { calibration = [:] }
                            if !calibrationReadFailed { calibrationReadFailed = true }
                            lastCalibrationData = nil
                            AppLog.helper.error("Could not decode calibration telemetry: \(error.localizedDescription, privacy: .private)")
                        }
                    }
                } catch {
                    if !calibration.isEmpty { calibration = [:] }
                    if !calibrationReadFailed { calibrationReadFailed = true }
                    lastCalibrationData = nil
                    AppLog.helper.error("Could not read calibration telemetry: \(error.localizedDescription, privacy: .private)")
                }
            }
            if let error = care?.lastError {
                setHelperConnectionMessage(.helperError(error))
            } else if helperMessageKind != .transient {
                setHelperConnectionMessage(helperCurrent ? .connected : gardenReady ? .updateAvailable : .needsUpdate)
            }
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
            if helperMessageKind != .transient { setHelperConnectionMessage(.installOrReconnect) }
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
                do {
                    let powerData = try await backend.request("/garden/power", payload: nil)
                    if powerData != lastPowerData {
                        do {
                            guard let decoded = try JSONSerialization.jsonObject(with: powerData) as? [String: Any],
                                  decoded["battery"] is String && decoded["adapter"] is String else { throw AutomationError.daemon(.invalidJSON) }
                            powerModes = decoded
                            if powerModesReadFailed { powerModesReadFailed = false }
                            lastPowerData = powerData
                        } catch {
                            if !powerModes.isEmpty { powerModes = [:] }
                            if !powerModesReadFailed { powerModesReadFailed = true }
                            lastPowerData = nil
                            AppLog.helper.error("Could not decode power modes: \(error.localizedDescription, privacy: .private)")
                        }
                    }
                } catch {
                    if !powerModes.isEmpty { powerModes = [:] }
                    if !powerModesReadFailed { powerModesReadFailed = true }
                    lastPowerData = nil
                    AppLog.helper.error("Could not read power modes: \(error.localizedDescription, privacy: .private)")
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
                    } catch { update(\.energyApps, []); update(\.energyError, AppText.WidgetEnergy.energySamplerUnavailableReason(error.localizedDescription)) }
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
}
