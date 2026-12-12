import Foundation

/// Portuguese/pseudo-locale contract. The English copy remains the stable key, but every key
/// used by the app must have a non-empty European Portuguese translation whose interpolation
/// placeholders are byte-for-byte the source names. Identical translations are allowed only for
/// product names, units/technical abbreviations and language endonyms.
@MainActor func localisationContractChecks() {
    let root = URL(fileURLWithPath: #file).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let native = root.appendingPathComponent("NativeApp")
    let fm = FileManager.default
    var keys = Set<String>()

    func unescape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }
    func collectPattern(_ pattern: String, in text: String, into keys: inout Set<String>) {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) where match.numberOfRanges > 1 {
            if let keyRange = Range(match.range(at: 1), in: text) { keys.insert(unescape(String(text[keyRange]))) }
        }
    }

    /// Reads a Swift string literal starting at `start` (which must be a quote), returning its
    /// content with backslash escapes flattened and the index just past the closing quote.
    func stringLiteral(in text: String, at start: String.Index) -> (value: String, end: String.Index)? {
        var index = text.index(after: start)
        var value = ""
        while index < text.endIndex {
            let ch = text[index]
            if ch == "\"" { return (value, text.index(after: index)) }
            if ch == "\\" {
                let next = text.index(after: index)
                guard next < text.endIndex else { return nil }
                value.append(text[next])
                index = text.index(after: next)
                continue
            }
            value.append(ch)
            index = text.index(after: index)
        }
        return nil
    }

    // Scan every production Swift source rather than only the copy tables: dynamic readout,
    // specification and policy copy is user-facing too, and routing it through CopyText must
    // make the Portuguese table incomplete instead of silently falling back to English.
    let files = ((try? fm.contentsOfDirectory(atPath: native.path)) ?? []).filter {
        $0.hasSuffix(".swift") && !$0.hasPrefix("Checks") && !$0.hasPrefix("ParityChecks")
    }
    expect(!files.isEmpty, "localisation: copy sources found")
    for file in files {
        guard let text = try? String(contentsOf: native.appendingPathComponent(file), encoding: .utf8) else {
            expect(false, "localisation: \(file) readable")
            continue
        }
        collectPattern("CopyText\\.(?:tr|format)\\(\"((?:[^\"\\\\]|\\\\.)*)\"", in: text, into: &keys)
        // Keys chosen by a ternary sit inside the call rather than as its first token —
        // `CopyText.format(condition ? "key one" : "key two", …)`. A regex for the first
        // argument cannot see them, and they silently escaped translation before this scan
        // existed ("Sleep comes back at {percent}." was the first proof). Walk each call
        // forward and collect every literal up to `values:` instead.
        for callStart in text.ranges(of: "CopyText.format(") + text.ranges(of: "CopyText.tr(") {
            var index = callStart.upperBound
            var depth = 1
            while index < text.endIndex, depth > 0 {
                let ch = text[index]
                if ch == "(" { depth += 1 }
                if ch == ")" { depth -= 1 }
                if depth >= 1, ch == "\"", let literal = stringLiteral(in: text, at: index) {
                    keys.insert(literal.value)
                    index = literal.end
                    continue
                }
                if depth == 1, text[index...].hasPrefix("values:") { break }
                if depth == 0 { break }
                index = text.index(after: index)
            }
        }
        collectPattern("\"(\\{count\\} (?:days?|raw samples?|daily rows?)[^\"\\n]+)\"", in: text, into: &keys)
        collectPattern("(?:titleKey|detailKey): \"((?:[^\"\\\\]|\\\\.)*)\"", in: text, into: &keys)
    }
    expect(keys.count == PortugueseCopy.table.count, "localisation: every referenced key is translated exactly once (referenced \(keys.count), table \(PortugueseCopy.table.count))")

    let placeholderPattern = try? NSRegularExpression(pattern: "\\{[^{}]+\\}")
    func placeholders(_ text: String) -> [String] {
        guard let placeholderPattern else { return [] }
        return placeholderPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }

    var missing: [String] = []
    var empty: [String] = []
    var unexpectedIdentical: [String] = []
    var mismatchedPlaceholders: [String] = []
    for key in keys.sorted() {
        guard let translated = PortugueseCopy.table[key] else { missing.append(key); continue }
        if translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { empty.append(key) }
        if translated == key && !PortugueseCopy.identicalAllowed.contains(key) { unexpectedIdentical.append(key) }
        if placeholders(key) != placeholders(translated) { mismatchedPlaceholders.append(key) }
    }
    expect(missing.isEmpty, "localisation: no missing Portuguese keys\(missing.prefix(3).isEmpty ? "" : " — " + missing.prefix(3).joined(separator: " | "))")
    expect(empty.isEmpty, "localisation: no empty Portuguese strings")
    expect(unexpectedIdentical.isEmpty, "localisation: identical strings are explicitly allow-listed\(unexpectedIdentical.prefix(3).isEmpty ? "" : " — " + unexpectedIdentical.prefix(3).joined(separator: " | "))")

    // Feature names the user sees translated on buttons and tabs must not leak back into
    // Portuguese sentences in English — "use o Top Up" when the button says "Carga completa"
    // strands the reader. MagSafe is excluded by design: it is an Apple trademark.
    let featureTerms = ["Top Up", "Sailing", "Heat Protection", "Low Power Mode", "Charge Control", "Full", "Compact", "Sleep Control"]
    var embeddedEnglish: [String] = []
    for (key, value) in PortugueseCopy.table {
        for term in featureTerms where value.range(of: "\\b" + NSRegularExpression.escapedPattern(for: term) + "\\b", options: .regularExpression) != nil {
            embeddedEnglish.append("\(term) in \(key.prefix(60))")
        }
    }
    expect(embeddedEnglish.isEmpty, "localisation: Portuguese values never embed English feature names\(embeddedEnglish.prefix(3).isEmpty ? "" : " — " + embeddedEnglish.prefix(3).joined(separator: " | "))")
    expect(mismatchedPlaceholders.isEmpty, "localisation: interpolation placeholders preserved\(mismatchedPlaceholders.prefix(2).isEmpty ? "" : " — " + mismatchedPlaceholders.prefix(2).joined(separator: " | "))")

    CopyText.setPreference("portuguese")
    expect(CopyText.language == .portuguese, "localisation: Portuguese preference resolves")
    expect(CopyText.locale.identifier == "pt_PT", "localisation: Portuguese uses the pt-PT display locale")
    expect(CopyText.tr("Settings") == "Definições", "localisation: Portuguese static lookup")
    let formatted = CopyText.format("Target: {target}", values: ["target": DisplayFormat.percent(80)])
    expect(formatted.contains("80") && !formatted.contains("{target}"), "localisation: Portuguese template interpolates values")
    CopyText.setPreference("pseudo")
    let pseudo = CopyText.tr("Settings")
    expect(pseudo.count >= Int((Double("Settings".count) * 1.4).rounded(.up)), "localisation: pseudo-locale stretches copy by 40%")
    expect(pseudo.contains("Settings"), "localisation: pseudo-locale keeps source text identifiable")
    CopyText.setPreference("english")
    expect(CopyText.tr("Settings") == "Settings", "localisation: English override is exact")

    // Persisted task history stored rendered sentences before structured history existed. Re-render
    // exact copy and known templates in the active language in either direction, but leave arbitrary
    // user/error text unchanged rather than pretending it is translatable app copy.
    CopyText.setPreference("portuguese")
    expect(StoredCopyLocalization.localized("Completed") == "Concluído", "stored copy: exact English history result renders in Portuguese")
    expect(StoredCopyLocalization.localized("Concluído") == "Concluído", "stored copy: exact Portuguese history result remains stable in Portuguese")
    expect(StoredCopyLocalization.localized("Could not resume charging: helper unavailable") == "Não foi possível retomar a carga: helper unavailable",
           "stored copy: English history template renders in Portuguese while preserving dynamic detail")
    expect(TaskHistory(title: "Monthly calibration", result: "Completed", success: true, titleOrigin: .user).displayTitle == "Monthly calibration",
           "stored copy: user-editable schedule names are not machine-translated")
    expect(TaskHistory(title: "Shortcut · Set charge limit", result: "Completed", success: true, titleOrigin: .application).displayTitle == "Atalho · Definir limite de carga",
           "stored copy: generated shortcut history titles and their action values render in Portuguese")
    expect(TaskHistory(title: "Lock Screen", result: "Completed", success: true).displayTitle == "Bloquear ecrã",
           "stored copy: unambiguous legacy generated titles render in Portuguese")
    expect(StoredCopyLocalization.localized("Morning top-up") == "Morning top-up", "stored copy: arbitrary user task names are not machine-translated")
    CopyText.setPreference("english")
    expect(StoredCopyLocalization.localized("Não foi possível retomar a carga: auxiliar indisponível") == "Could not resume charging: auxiliar indisponível",
           "stored copy: Portuguese history template renders in English after a language switch")
    expect(StoredCopyLocalization.localized("Ocorrência perdida ignorada. Ative a recuperação para executar tarefas perdidas após a reativação.") == "Missed occurrence skipped. Enable catch-up to run missed tasks after waking.",
           "stored copy: exact Portuguese history result renders in English after a language switch")
    let statusModel = BatteryModel(backend: RefusingHelper(), store: StateStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("status-copy-\(UUID().uuidString).json")), startPolling: false)
    CopyText.setPreference("english")
    statusModel.setHelperConnectionMessage(.connected)
    CopyText.setPreference("portuguese")
    expect(statusModel.message == "Charging helper connected" && statusModel.displayMessage == "Auxiliar de carregamento ligado",
           "helper status: display text follows a live language switch even before the next helper poll")
    statusModel.message = "Completed"
    expect(statusModel.helperMessageKind == .transient && statusModel.displayMessage == "Completed",
           "helper status: transient action copy is not replaced by a connection state")
        let automationSource = (try? String(contentsOf: native.appendingPathComponent("SettingsViews.swift"), encoding: .utf8)) ?? ""
    expect(automationSource.contains("item.displayTitle") && automationSource.contains("item.displayResult"),
           "stored copy: task-history rows use display-time localization rather than raw persisted sentences")
    let rendererSource = (try? String(contentsOf: root.appendingPathComponent("scripts/offscreen-render/Render.swift"), encoding: .utf8)) ?? ""
    expect(rendererSource.contains("l10nhistory") && rendererSource.contains("\"-pseudo\", \"pseudo\""),
           "localisation render: focused task-history evidence includes the pseudo-locale pass")
    CopyText.setPreference("system")
}

/// Settings-search ranking contract: exact and prefix matches win, Portuguese and English both
/// resolve through the translation-aware catalog, and help/detail text is searchable.
@MainActor func settingsSearchChecks() {
    CopyText.setPreference("english")
    expect(SettingsSearchCatalog.search("Charge Limit").first?.id == "charge-limit", "settings search: exact English title first")
    expect(SettingsSearchCatalog.search("char").first?.id == "charge-limit", "settings search: English prefix first")
    expect(SettingsSearchCatalog.search("temperature").contains { $0.id == "heat" }, "settings search: English help text matches")
    CopyText.setPreference("portuguese")
    expect(SettingsSearchCatalog.search("limite de carga").first?.id == "charge-limit", "settings search: exact Portuguese title first")
    expect(SettingsSearchCatalog.search("oscila").first?.id == "sailing", "settings search: Portuguese prefix title first")
    expect(SettingsSearchCatalog.search("Charge Limit").first?.id == "charge-limit", "settings search: English still matches in Portuguese")
    expect(SettingsSearchCatalog.search("temperatura").contains { $0.id == "heat" }, "settings search: Portuguese help text matches")
    expect(SettingsSearchCatalog.search("zzzz-not-a-setting").isEmpty, "settings search: no false positive")

    // Keyboard navigation: Down enters at the first match, arrows wrap at both ends, Escape is
    // wired in the field, Return uses the clamped selection and the selected row is visibly and
    // accessibly distinct. These movement rules are pure so they do not depend on key-event injection.
    expect(SettingsSearchKeyboard.movedIndex(current: nil, direction: 1, count: 3) == 0, "settings search keyboard: Down starts at the first result")
    expect(SettingsSearchKeyboard.movedIndex(current: 1, direction: 1, count: 3) == 2, "settings search keyboard: Down advances")
    expect(SettingsSearchKeyboard.movedIndex(current: 2, direction: 1, count: 3) == 0, "settings search keyboard: Down wraps to the first result")
    expect(SettingsSearchKeyboard.movedIndex(current: nil, direction: -1, count: 3) == 2, "settings search keyboard: Up starts at the last result")
    expect(SettingsSearchKeyboard.movedIndex(current: 0, direction: -1, count: 3) == 2, "settings search keyboard: Up wraps to the last result")
    expect(SettingsSearchKeyboard.movedIndex(current: 1, direction: 1, count: 0) == nil, "settings search keyboard: no results has no selection")
    expect(SettingsSearchKeyboard.clamped(9, count: 2) == 1 && SettingsSearchKeyboard.clamped(nil, count: 2) == nil, "settings search keyboard: selection is clamped after the result count changes")
    let searchSource = (try? String(contentsOf: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp/SettingsSearch.swift"), encoding: .utf8)) ?? ""
    expect(searchSource.contains(".onKeyPress(keys: [.downArrow, .upArrow])") && searchSource.contains(".onKeyPress(keys: [.escape])"),
           "settings search keyboard: text field handles Up/Down/Escape")
    expect(searchSource.contains("SettingsSearchKeyboard.clamped(selectedResult, count: results.count).map { results[$0] }"),
           "settings search keyboard: Return opens the clamped selected result")
    expect(searchSource.contains(".accessibilityAddTraits(selected ? .isSelected : [])") && searchSource.contains("model.accentColor.opacity(selected ? 0.55 : 0)"),
           "settings search keyboard: selected result is visually and accessibly distinct")

    // Exact-jump contract: every result names a real canonical settings page and has a stable
    // source anchor on a control. This is deliberately a source/structure proof as well as a data
    // test; a search row must never jump merely to the top of a multi-card page because someone
    // forgot to annotate the control it describes.
    let root = URL(fileURLWithPath: #file).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let native = root.appendingPathComponent("NativeApp")
    let sourceText = (((try? FileManager.default.contentsOfDirectory(atPath: native.path)) ?? []).filter { $0.hasSuffix(".swift") }.compactMap {
        try? String(contentsOf: native.appendingPathComponent($0), encoding: .utf8)
    }).joined(separator: "\n")
    expect(!sourceText.isEmpty, "settings search: production sources readable for anchor audit")
    for entry in SettingsSearchCatalog.entries {
        let target = entry.target
        expect(target.id == entry.id && target.page == entry.page, "settings search: \(entry.id) target carries its entry identity")
        expect(NavSection.all.contains { $0.tabs.contains { $0.id == target.page } }, "settings search: \(entry.id) target page exists")
        expect(target.anchor == "settings-search-\(entry.id)", "settings search: \(entry.id) anchor is stable and language-independent")
        expect(sourceText.contains(".settingsSearchAnchor(\"\(entry.id)\")"), "settings search: \(entry.id) has an exact control anchor")
    }

    // Live switching: catalogues and helper-missing copy must not have captured English in a
    // static constant before the preference changed.
    CopyText.setPreference("english")
    let englishWidget = PopoverCatalog.title("status")
    let englishNav = NavSection.all.first { $0.id == "dashboard" }?.title
    let englishMissing = LimitEnforcementCopy.detail
    CopyText.setPreference("portuguese")
    expect(PopoverCatalog.title("status") != englishWidget, "live language: popover catalogue copy follows the preference")
    expect(NavSection.all.first { $0.id == "dashboard" }?.title != englishNav, "live language: navigation copy follows the preference")
    expect(LimitEnforcementCopy.detail != englishMissing, "live language: helper-missing copy follows the preference")
    expect(LimitEnforcementCopy.compactSummary == "A monitorização da bateria e as informações continuam disponíveis; os controlos de carga requerem o auxiliar.",
           "live language: compact helper availability copy follows the preference")
    expect(LimitEnforcementCopy.worksTitle == "Continua disponível" && LimitEnforcementCopy.pausedTitle == "Requer o auxiliar",
           "live language: helper availability fact titles follow the preference")
    expect(CareAction.topUp.title == "Carregar até 100%", "live language: automation action titles follow the preference")
    expect(AutomationError.invalidTarget.errorDescription == "Os objetivos de carga devem estar entre 20 e 100 por cento.", "live language: automation errors follow the preference")
    expect(TelemetryExportCopy.preview(count: 1, range: .oneHour) == "1 amostra em bruto no intervalo de 1 hora — sem redução do gráfico.", "live language: telemetry export previews follow the preference")
    expect(TelemetryExportCopy.dailyCount([DailyStat(day: "2026-12-09", health: 90, capacity: 3700, cycles: 669, designCapacity: 4629)]) == "1 linha diária registada.", "live language: telemetry daily counts follow the preference")
    expect(AppText.ActionCopy.lowPowerPolicy(LowPowerPolicy.always.title) == "Modo de baixo consumo: Sempre ligado.", "live language: action result composition localises interpolated policy names")
    expect(AppText.ActionCopy.helperSocket(operation: AppText.ActionCopy.helperSocketTimedOut, error: "I/O") == "Socket do auxiliar — tempo limite excedido: I/O", "live language: helper transport failures follow the preference")
    CopyText.setPreference("system")
}

/// Dynamic-copy localisation (post-relay work): the energy sampler error written by the model
/// and the prefix `contentState` matches on must stay consistent in every language, or the
/// detailed reason is silently swallowed — the pre-fix state in Portuguese. Calibration phase
/// titles must be non-empty and never the raw helper identifier.
@MainActor func dynamicCopyLocalisationChecks() {
    for (language, raw) in [(CopyLanguage.english, "english"), (CopyLanguage.portuguese, "portuguese")] {
        CopyText.setPreference(raw)
        let prefix = AppText.WidgetEnergy.energySamplerUnavailable
        let written = AppText.WidgetEnergy.energySamplerUnavailableReason("boom")
        expect(written.hasPrefix(prefix), "dynamic copy: sampler error keeps its prefix in \(language)")
        expect(written.contains("boom"), "dynamic copy: sampler error keeps the underlying detail in \(language)")
        // "Idle" is the app's own display fallback, not a helper identifier, so the leak
        // check applies to the helper's camelCase phase names and to unknown future ones.
        for phase in ["InitialChargeToFull", "DischargeToThreshold", "ChargeToFull", "HoldAfterFull", "DischargeAfterHold", "RestoreAndFinish", "Error", "UnknownFuturePhase"] {
            let title = AppText.ActionCopy.calibrationPhase(phase)
            expect(!title.isEmpty, "dynamic copy: calibration phase \(phase) has a title in \(language)")
            expect(title != phase, "dynamic copy: calibration phase \(phase) never leaks the raw identifier in \(language)")
        }
        expect(!AppText.ActionCopy.calibrationPhase("Idle").isEmpty, "dynamic copy: Idle fallback has a title in \(language)")
        expect(AppText.ActionCopy.calibrationPhase("UnknownFuturePhase") == CopyText.tr("Calibrating"), "dynamic copy: unknown phases fall back to a neutral Calibrating title in \(language)")
        expect(AppText.ActionCopy.batteryAboveLimitNotification(percent: 84, limit: 80).contains("84"), "dynamic copy: over-limit notification embeds the percent in \(language)")
        expect(AppText.ActionCopy.batteryAboveLimitNotification(percent: 84, limit: 80).contains("80"), "dynamic copy: over-limit notification embeds the limit in \(language)")
        let weekdays = CopyCalendar.current.shortWeekdaySymbols
        expect(weekdays.count == 7, "dynamic copy: weekday symbols exist in \(language)")
        if language == .portuguese {
            expect(!weekdays.contains("Mon"), "dynamic copy: Portuguese weekdays are not English (found \(weekdays))")
            expect(weekdays.contains("seg") || weekdays.contains("seg."), "dynamic copy: Portuguese Monday is seg — \(weekdays)")
        }
        if language == .english {
            expect(weekdays.contains("Mon"), "dynamic copy: English Monday is Mon — \(weekdays)")
        }
        // Chart x-axis ticks follow the copy language rather than the system locale (A6):
        // short windows read as clock times, medium windows carry the copy language's month
        // abbreviations, long histories show the year.
        let axisDate = Date(timeIntervalSince1970: 1_750_000_000) // mid-June 2025, fixed instant
        let shortOut = axisDate.formatted(TelemetryChart.xAxisFormat(spanHours: 24))
        expect(!shortOut.contains("Jun") && !shortOut.lowercased().contains("jun"),
               "x axis: short windows read as clock times in \(language) — \(shortOut)")
        let mediumOut = axisDate.formatted(TelemetryChart.xAxisFormat(spanHours: 24 * 30))
        let enRef = axisDate.formatted(Date.FormatStyle.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_US")))
        let ptRef = axisDate.formatted(Date.FormatStyle.dateTime.day().month(.abbreviated).locale(Locale(identifier: "pt_PT")))
        expect(enRef != ptRef, "x axis: reference month abbreviations differ between en and pt — fixture is meaningful")
        if language == .english {
            expect(mediumOut == enRef, "x axis: English medium window uses en month — \(mediumOut)")
        } else {
            expect(mediumOut == ptRef, "x axis: Portuguese medium window uses pt month, not system locale — \(mediumOut)")
        }
        let longOut = axisDate.formatted(TelemetryChart.xAxisFormat(spanHours: 24 * 400))
        expect(longOut.contains("2025") || longOut.contains("25"), "x axis: long histories show the year in \(language) — \(longOut)")
        // Runtime-estimate caption is fully localised (A7): prefix, average lead, last-known
        // suffix and every unavailable reason go through the copy system.
        let fixedNow = Date(timeIntervalSince1970: 1_750_000_000)
        let unavailableCaption = BatteryRuntimeEstimateCopy.text(.unavailable(.noBatteryReading, basis: .currentSnapshot), freshness: .fresh)
        let lastKnownCaption = BatteryRuntimeEstimateCopy.text(.hours(3.5, basis: .currentSnapshot), freshness: .lastKnown(fixedNow))
        let averageLead = BatteryRuntimeEstimateCopy.averagePrefix(minutes: 30)
        for reason in [BatteryRuntimeEstimate.Unavailable.noBatteryReading, .incompleteBatteryReading, .noCurrentStateOfCharge, .noMeasuredConsumption, .noSamplesInWindow, .noMeasuredConsumptionInWindow, .noStateOfChargeInWindow] {
            let text = BatteryRuntimeEstimateCopy.unavailableReason(reason)
            expect(!text.isEmpty, "runtime estimate: reason \(reason) has copy in \(language)")
            expect(text != reason.rawValue || language == .english, "runtime estimate: reason \(reason) never leaks its English raw value in \(language)")
        }
        if language == .portuguese {
            expect(!unavailableCaption.contains("Battery-only"), "runtime estimate: prefix is localised — \(unavailableCaption)")
            expect(unavailableCaption.contains("bateria"), "runtime estimate: Portuguese reason present — \(unavailableCaption)")
            expect(!lastKnownCaption.contains("Last known"), "runtime estimate: last-known suffix is localised — \(lastKnownCaption)")
            expect(!averageLead.contains("Battery-only"), "runtime estimate: average lead is localised — \(averageLead)")
        }
        if language == .english {
            expect(unavailableCaption.contains("no current battery reading"), "runtime estimate: English reason present — \(unavailableCaption)")
            expect(averageLead.contains("Battery-only average"), "runtime estimate: English average lead present — \(averageLead)")
        }
        // Trend explanations are keyed copy and never re-parsed by the view (A10).
        let collectingCopy = AppText.Insights.trendReason(.collecting(done: 5, total: 21))
        expect(collectingCopy.contains("5") && collectingCopy.contains("21"), "trend reason embeds the counts in \(language) — \(collectingCopy)")
        if language == .portuguese {
            expect(!collectingCopy.contains("Collecting"), "trend reason is localised — \(collectingCopy)")
            expect(AppText.Insights.trendReason(.noNewCycles) != "No new cycles in the recorded window.", "cycle trend reason is localised in \(language)")
        }

        // Chart inspection copy is fully localised (A9): field names, gap notes, inspection
        // values, details and accessibility text all go through the copy system.
        expect(ChartInspection.fieldName("powerGraph") != "Power" || language == .english, "inspection: power field name localised in \(language)")
        if language == .portuguese {
            expect(ChartInspection.fieldName("healthGraph") == CopyText.tr("Health"), "inspection: health field uses the shared key in \(language)")
            expect(ChartInspection.fieldName("levelGraph") == "Nível da bateria", "inspection: level field is Portuguese in \(language)")
        }
        do {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-insp-loc-\(UUID().uuidString)")
            let inspModel = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")),
                                         startPolling: false, now: { fixedNow }, dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
            CopyText.setPreference(raw)
            inspModel.state.preferences.graphMinutes = 60
            let inspHistory = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
            inspHistory.points = inspectionFixture(start: fixedNow - 1800)
            let graph = TelemetryGraph(model: inspModel, history: inspHistory, kind: "levelGraph", endTime: fixedNow)
            let window = graph.selectedWindow.points
            let levelValue: (TelemetryPoint) -> Double? = { $0.percent }
            if let readout = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: inspHistory.points[2].time), window: window, value: levelValue) {
                let detail = graph.inspectionDetailText(readout)
                let a11y = graph.inspectionAccessibilityText(readout)
                if language == .portuguese {
                    expect(!detail.contains("sample") || detail.contains("amostra"), "inspection: detail position is localised — \(detail)")
                    expect(!a11y.contains("measured"), "inspection: accessibility sentence is localised — \(a11y)")
                    expect(a11y.contains("mediu"), "inspection: Portuguese measured sentence present — \(a11y)")
                } else {
                    expect(detail.contains("sample"), "inspection: English detail present — \(detail)")
                }
            } else { expect(false, "inspection fixture readout exists") }
        }

        // Session time ranges follow the copy language, not the system locale (A7): English
        // uses 12-hour AM/PM, Portuguese 24-hour — structure differs at any hour.
        let session = InsightsMath.ChargingSession(start: fixedNow - 3600, end: fixedNow, startPercent: 20, endPercent: 80, averageChargeWatts: nil)
        let sessionRange = InsightsPage.timeRange(session)
        if language == .english {
            expect(sessionRange.contains("AM") || sessionRange.contains("PM"), "session range: English uses 12-hour clock — \(sessionRange)")
            // Family-level pin (A2/A6/A7): production sources never opt back into the system
            // locale for user-visible formatting. Calendar.current stays legal — date math, not copy.
            let fm = FileManager.default
            let root = URL(fileURLWithPath: #file).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let native = root.appendingPathComponent("NativeApp")
            var offenders: [String] = []
            for file in (try? fm.contentsOfDirectory(atPath: native.path)) ?? [] where file.hasSuffix(".swift") && !file.hasPrefix("Checks") && !file.hasPrefix("ParityChecks") {
                guard let text = try? String(contentsOf: native.appendingPathComponent(file), encoding: .utf8) else { continue }
                for pattern in ["locale: .current", "Locale.current", ".autoupdatingCurrent"] {
                    // `NSLocale.currentLocaleDidChangeNotification` is a notification name (relay5
                    // R5-9 observes it to drop the cached system language), not a locale use.
                    let uses = text.replacingOccurrences(of: "NSLocale.currentLocaleDidChangeNotification", with: "")
                    if uses.contains(pattern) { offenders.append("\(file): \(pattern)") }
                }
            }
            expect(offenders.isEmpty, "system-locale scan: no production source uses the system locale (found \(offenders))")
        } else {
            expect(!sessionRange.contains("AM") && !sessionRange.contains("PM"), "session range: Portuguese uses 24-hour clock — \(sessionRange)")
        }
    }
    CopyText.setPreference("system")
}
