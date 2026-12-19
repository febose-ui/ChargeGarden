import Foundation
import SwiftUI

/// Whole-app raw-copy audit (relay5 R5-1). `userFacingStringSourceAudit` only reads view files,
/// and the localisation contract only sees strings that already go through `CopyText`. Copy built
/// in model/presentation files — chart empty states, the menu bar's VoiceOver sentence, task-
/// history titles, rollback error fragments — was invisible to both and shipped as raw English
/// inside the Portuguese UI. This audit closes that gap with one rule that needs no knowledge of
/// the call site: every prose-looking literal in production code must be a key of the Portuguese
/// table (so it is looked up), or sit in a line the allowlist proves is technical. Raw unit
/// interpolation (`"\(x)%"`, `"\(x) mAh"`) is flagged too, because it hard-codes one locale's
/// spacing and grouping instead of using `DisplayFormat`.
@MainActor func rawCopySourceAudit() {
    let appDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: appDirectory.path)) ?? []).sorted()
    expect(names.count > 50, "raw copy audit: NativeApp sources are readable")
    let keys = Set(PortugueseCopy.table.keys)
    var offenders: [String] = []
    for name in names where name.hasSuffix(".swift") && !name.hasPrefix("Checks") && !name.hasPrefix("ParityChecks") && !name.hasPrefix("AppTextPortuguese") && name != "LayoutScanning.swift" {
        guard let text = try? String(contentsOf: appDirectory.appendingPathComponent(name), encoding: .utf8) else {
            expect(false, "raw copy audit: cannot read \(name)")
            continue
        }
        offenders += rawCopyOffenders(file: name, text: text, keys: keys)
    }
    expect(offenders.isEmpty, "raw copy audit: \(offenders.count) raw-English or raw-unit literal(s) outside the copy table, first: \(offenders.prefix(12).joined(separator: " | "))")

    // Self-test: the audit must catch each shape that actually shipped before relay5, and must
    // not flag table keys, identifiers, log lines or App Intents metadata.
    let probeKeys: Set<String> = ["Known key with words"]
    func flags(_ line: String, file: String = "Probe.swift") -> Bool { !rawCopyOffenders(file: file, text: line, keys: probeKeys).isEmpty }
    expect(flags(#"if windowCount == 0 { return ("No readings in this time range", hint) }"#), "raw copy audit self-test: model-file empty-state prose is flagged")
    expect(flags(#"let d = percent + " · battery reading " + title"#), "raw copy audit self-test: spliced accessibility fragment is flagged")
    expect(flags(#"Text(available ? "\(health)%" : "—")"#), "raw copy audit self-test: raw percent interpolation is flagged")
    expect(flags(#"designCapacity = "\(snapshot.design) mAh""#), "raw copy audit self-test: raw mAh interpolation is flagged")
    expect(flags(#"model.log("Shortcut · " + action.rawValue, "Completed", success: true)"#, file: "Intents.swift"), "raw copy audit self-test: task-history lines in Intents.swift are still scanned")
    expect(!flags(#"CopyText.tr("Known key with words")"#), "raw copy audit self-test: table keys pass")
    expect(!flags(#"let id = "settings-search-\(id)""#), "raw copy audit self-test: identifiers pass")
    expect(!flags(#"Self.perfLog.info("popover shown in \(ms) ms")"#), "raw copy audit self-test: log lines pass")
    expect(!flags(#"Button(AppText.Common.stop) { Task { await model.backendDaemonSetting("/calibration/cancel", method: "POST", body: nil) } }"#), "raw copy audit self-test: HTTP method tokens pass on a Button line")
    expect(!flags(#"@Parameter(title: "Target percentage", default: 80) var target: Int"#, file: "Intents.swift"), "raw copy audit self-test: App Intents metadata passes")
    expect(!flags(#"// A comment with several english words"#), "raw copy audit self-test: comments pass")
    expect(flags(#"CareCard(title: "Fine-tune", symbol: "slider.horizontal.3") {"#), "raw copy audit self-test: hyphenated card title is flagged")
    expect(!flags(#"CareCard(title: AppText.Common.done, symbol: "slider.horizontal.3") {"#), "raw copy audit self-test: SF symbol names pass")
    expect(flags(#"Button("30 minutes") { start(30) }; Button("1 hour") { start(60) }"#), "raw copy audit self-test: raw duration menu items are flagged")
    expect(!flags(#"Text("\(flow.visibleBreakdown.count)")"#), "raw copy audit self-test: interpolation-only literals pass")
    expect(flags(#"Self.longevityFact(symbol: "paperplane", color: Hue.adapter, text: "45–50% sailing")"#), "raw copy audit self-test: digit-led copy passed as text: is flagged")
    // Relay7 blind spot: a raw literal whose exact text already exists in the Portuguese table
    // was treated as localised, even when the call site never looked it up. The Settings graph
    // picker shipped "15 minutes"/"1 hour"/"6 hours"/"24 hours" in English because of this.
    let durationKeys: Set<String> = ["15 minutes", "1 hour"]
    func flagsWithKeys(_ line: String, keys: Set<String>) -> Bool { !rawCopyOffenders(file: "Probe.swift", text: line, keys: keys).isEmpty }
    expect(flagsWithKeys(#"Picker("Graph") { Text("15 minutes").tag(15); Text("1 hour").tag(60) }"#, keys: durationKeys),
           "raw copy audit self-test: a raw presenter literal is flagged even when the same text is a table key")
    expect(!flagsWithKeys(#"Text(CopyText.tr("15 minutes"))"#, keys: durationKeys),
           "raw copy audit self-test: the same literal passes inside CopyText")
    expect(!flagsWithKeys(#"case "Check Battery": return CopyText.tr("Check Battery")"#, keys: ["Check Battery"]),
           "raw copy audit self-test: a switch match token is not copy")
    expect(!flagsWithKeys(#"case noBatteryReading = "no current battery reading""#, keys: []),
           "raw copy audit self-test: an enum source constant is not copy")
    expect(!flagsWithKeys(#".init(id: "x", titleKey: "Menu Bar", detailKey: "Configure", page: "p")"#, keys: ["Menu Bar"]),
           "raw copy audit self-test: settings-search catalog keys resolve through CopyText")
    expect(flags(#"return status + " · failed""#), "raw copy audit self-test: a one-word suffix joined with + is flagged")
    expect(flags(#"let text = "hours" + value"#), "raw copy audit self-test: a one-word prefix joined with + is flagged")
    expect(!flags(#"return hours + "h " + minutes + "m""#), "raw copy audit self-test: unit separators joined with + pass")
    expect(flags(#"Text("Recharge now").replacing("a", with: "b")"#), "raw copy audit self-test: a replacing( line with real copy is still flagged")
    expect(!flags(##"result = replacing(#"pattern"#, in: result, with: "x")"##), "raw copy audit self-test: diagnostics raw-regex replacement lines pass")
}

/// Lines whose literals are machine text, not copy: logging, AppleScript, popover-close reasons
/// (debug log only) and App Intents metadata. App Intents titles are extracted at build time by
/// the system metadata processor and localised through bundle string tables, not `CopyText`, so
/// they are an honest, documented gap rather than something this audit can fix.
func rawCopyTechnicalLine(file: String, line: String) -> Bool {
    let markers = ["perfLog.", "Logger(", "logger.", "privacy:", "closePopover(reason:", "do shell script", "DispatchQueue(label:", "installed + \""]
    if markers.contains(where: line.contains) { return true }
    // The diagnostics redactor builds raw-string regexes; its replacement templates are not copy.
    if line.contains("replacing(#\"") && line.contains("in: result, with:") { return true }
    if file == "Intents.swift" && !line.contains("log(") { return true }
    return false
}

/// Literals that are protocol tokens for macOS rather than copy: file-system paths, pmset and
/// IOReport channel names the parser must match byte-for-byte, AppKit's own defaults keys, and the
/// power-assertion name (an identifier `pmset -g assertions` prints, never shown in the app).
func rawCopyMachineLiteral(_ value: String) -> Bool {
    if value.contains("Application Support/") { return true }
    if value.hasPrefix("NSStatusItem ") { return true }
    if ["ChargeGarden · ", "ChargeGarden 3\n", "chargegarden.", "ChargeGarden.value."].contains(value) { return true }
    // HTTP method tokens on the helper socket are protocol bytes, never user-visible copy.
    if ["GET", "PUT", "POST"].contains(value) { return true }
    // The helper's dynamic care-status prefix; the visible sentence is built via CopyText.
    if value == "Discharging to " { return true }
    // Corruption-sidecar and atomic-write filename markers are machine bytes, never shown as prose.
    if value == ".corrupt-" || value == ".tmp-" { return true }
    // Pure unit suffixes are identical in both languages and are appended by the formatter.
    if [" mAh", " W", " V", " A", " h", " °C", " °F", "mAh", "W", "V", "A", "h", "°C", "°F", "h ", "m"].contains(value) { return true }
    return ["AC Power:", "Energy Model", "CPU Energy", "ChargeGarden Sleep Control"].contains(value)
}

func rawCopyOffenders(file: String, text: String, keys: Set<String>) -> [String] {
    guard let literalRegex = try? NSRegularExpression(pattern: #""((?:[^"\\\n]|\\.)*)""#),
          let proseRegex = try? NSRegularExpression(pattern: #"[A-Za-z]{2,} [A-Za-z]{2,}"#),
          // A literal handed straight to something a person reads — a view initialiser, a
          // title/message parameter, help/accessibility text or a task-history entry — is copy
          // even as a single word ("Completed") or hyphenated ("Fine-tune").
          let presentedRegex = try? NSRegularExpression(pattern: #"(?:\b(?:Text|Label|Button|Toggle|Picker|Menu|TextField)\(\s*|\b(?:title|message|detail|hint|caption|subtitle|withTitle|text)\s*:\s*|\.(?:help|accessibilityLabel|accessibilityValue|accessibilityHint)\(\s*|\blog\((?:[^"]*,\s*)?)$"#),
          // A table key is only localised when the call site actually asks for it. A raw literal
          // that merely matches some key elsewhere is still raw English (relay7 R7-3).
          let copyCallRegex = try? NSRegularExpression(pattern: #"CopyText\.(?:tr|format)\([^)]*$"#),
          // Literals that are match tokens or catalog keys, never copy at the call site: a value
          // after `switch … case` is compared with a machine token (macOS condition strings), and
          // `titleKey:`/`detailKey:` entries are resolved through CopyText by the settings search.
          let machinePrefixRegex = try? NSRegularExpression(pattern: #"(?:\bcase\s+|\bcase\s+\w+\s*=\s*|\b(?:titleKey|detailKey):\s*)$"#),
          let unitRegex = try? NSRegularExpression(pattern: #"\\\([^"]*\)\s?(?:%|mAh)$"#) else {
        return ["regex failed to compile"]
    }
    var offenders: [String] = []
    for (index, sub) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        let line = String(sub)
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("//") || rawCopyTechnicalLine(file: file, line: line) { continue }
        let ns = line as NSString
        for match in literalRegex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: match.range(at: 1))
            let value = raw.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\\", with: "\\")
            let prefix = ns.substring(to: match.range.location)
            let prefixRange = NSRange(location: 0, length: (prefix as NSString).length)
            let insideCopyCall = copyCallRegex.firstMatch(in: prefix, range: prefixRange) != nil
            if keys.contains(value) && insideCopyCall { continue }
            if machinePrefixRegex.firstMatch(in: prefix, range: prefixRange) != nil { continue }
            if rawCopyMachineLiteral(value) { continue }
            let range = NSRange(location: 0, length: (raw as NSString).length)
            let prose = proseRegex.firstMatch(in: copyAuditRemovingInterpolations(raw), range: NSRange(location: 0, length: (copyAuditRemovingInterpolations(raw) as NSString).length)) != nil
            let rawUnit = unitRegex.firstMatch(in: raw, range: range) != nil
            let presented = copyAuditRemovingInterpolations(raw).range(of: "^[A-Z][A-Za-z]+|[A-Za-z]{3,}", options: .regularExpression) != nil
                && presentedRegex.firstMatch(in: prefix, range: prefixRange) != nil
            // A suffix/prefix joined with `+` is copy even when it is one word: the power-flow
            // chip shipped " · failed" this way. Separators (" · ", "h ") carry no 3+ letter word.
            let after = ns.substring(from: match.range.upperBound)
            let joined = prefix.range(of: #"\+\s*$"#, options: .regularExpression) != nil
                || after.range(of: #"^\s*\+"#, options: .regularExpression) != nil
            let concatenated = joined && value.range(of: #"[A-Za-z]{3,}"#, options: .regularExpression) != nil
            if prose || rawUnit || presented || concatenated { offenders.append("\(file):\(index + 1) ‘\(raw.prefix(48))’") }
        }
    }
    return offenders
}

/// Behavioural pins for every surface R5-1 moved into the copy table: the Portuguese output must
/// contain the translation and none of the English fragments that used to leak, and the English
/// output must be byte-identical to what shipped before (so no existing check or habit breaks).
@MainActor func rawCopyBehaviourChecks() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-rawcopy-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp); CopyText.setPreference("system") }
    let now = Date(timeIntervalSinceReferenceDate: 790_000_000)
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 77
    reading.plugged = true; reading.sourceKnown = true; reading.charging = false; reading.chargingKnown = true
    reading.design = 5_103; reading.rawMaximumCapacity = 4_797; reading.cycles = 1_204; reading.cycleCountAvailable = true
    let fixed = reading
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { fixed }, now: { now },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    _ = model.recordBatterySnapshot(fixed, at: now)
    // A failed refresh puts every optional fragment into the VoiceOver sentence at once.
    model.readout.record(BatterySnapshot(), at: now.addingTimeInterval(1))
    expect(model.readoutAttemptFailed, "raw copy: fixture has a failed latest refresh")

    for language in ["english", "portuguese"] {
        // Re-applied after model construction: BatteryModel re-syncs the copy preference.
        CopyText.setPreference(language)
        let pt = language == "portuguese"
        let empty = TelemetryGraph.contentState(windowCount: 0, segmentCount: 0, field: "X")
        let missing = TelemetryGraph.contentState(windowCount: 3, segmentCount: 0, field: CopyText.tr("Battery Health"))
        let description = MenuBarReadoutText(model: model, battery: model.battery, now: now).description
        let health = BatteryHealthReadout(snapshot: fixed, lastFullCharge: "—", lastKnown: false)
        if pt {
            expect(empty?.message == "Sem leituras neste intervalo de tempo" && empty?.hint.contains("ChargeGarden") == true, "raw copy: Portuguese chart empty state — \(String(describing: empty))")
            expect(missing?.message.hasPrefix("Sem medições de ") == true && missing?.hint.contains("zero") == true, "raw copy: Portuguese chart unavailable state — \(String(describing: missing))")
            for english in ["battery reading", "latest refresh failed", "Last known", "refreshing"] {
                expect(!description.contains(english), "raw copy: Portuguese menu-bar VoiceOver sentence has no ‘\(english)’ — \(description)")
            }
            expect(description.contains("leitura da bateria") && description.contains("a última atualização falhou"), "raw copy: Portuguese menu-bar VoiceOver sentence is translated — \(description)")
            expect(AppText.ReferenceLayout.fineTune == "Ajuste fino", "raw copy: Portuguese Fine-tune card title")
            let ptLocale = Locale(identifier: "pt_PT")
            expect(health.healthPercent == DisplayFormat.percent(94, locale: ptLocale) && health.designCapacity == DisplayFormat.milliampHours(5_103, locale: ptLocale),
                   "raw copy: Portuguese health card uses pt-PT percent/number formatting — \(health.healthPercent) / \(health.designCapacity)")
            expect(ChargePreset.daily.title == DisplayFormat.percent(80, locale: ptLocale), "raw copy: Portuguese preset title uses pt-PT percent — \(ChargePreset.daily.title)")
            expect(AppText.ActionCopy.longevityRollbackLabel("preventIdleSleep") == "prevenção da pausa por inatividade", "raw copy: rollback labels are localised, not raw keys")
            expect(AppText.ActionCopy.shortcutHistoryTitle(CareAction.setLimit.title) == "Atalho · " + CareAction.setLimit.title, "raw copy: Portuguese Shortcut history title")
            expect(TelemetryExportRange.allCases.map(\.title) == ["15 minutos", "1 hora", "6 horas", "24 horas"], "raw copy: Portuguese graph-history picker titles — \(TelemetryExportRange.allCases.map(\.title))")
            expect(TelemetryExportRange.allCases.map(\.minutes) == [15, 60, 360, 1_440], "graph history: the picker tags keep their stored minutes")
            expect(FlowNode.spokenValue(value: "25,6\u{00A0}W", active: false) == "25,6 watts, inativo", "raw copy: Portuguese idle flow node is spoken in Portuguese — \(FlowNode.spokenValue(value: "25,6 W", active: false))")
            expect(StatTile.spokenValue(value: "2,0\u{00A0}h", detail: nil) == "2,0 horas", "raw copy: Portuguese stat tile speaks hours in Portuguese — \(StatTile.spokenValue(value: "2,0 h", detail: nil))")
            let report = DiagnosticsReport.make(osVersion: "macOS 15", percent: 77, temperature: "29,7\u{00A0}°C", details: "x", homeDirectory: "/Users/ops")
            expect(report.contains("Bateria: 77% · 29,7\u{00A0}°C") && !report.contains("Battery:"), "raw copy: Portuguese diagnostics header — \(report.prefix(60))")
            let insufficient = InsightsPage.healthWindowDetail(measuredDays: 0, confidence: AppText.Insights.notEnoughData, hasDelta: false)
            expect(insufficient == "0 dias medidos" && !insufficient.contains(AppText.Insights.notEnoughData), "raw copy: Portuguese health window does not repeat the empty-state phrase — \(insufficient)")
            expect(FeatureCatalog.matching("aplicacoes").contains { $0.title == "Aplicações que usam energia significativa" },
                   "feature finder: an unaccented Portuguese query finds an accented feature title")
            expect(FeatureCatalog.matching("zzzz").isEmpty && FeatureCatalog.matching("").count == FeatureCatalog.entries.count,
                   "feature finder: a miss is empty and an empty query keeps every entry")
            expect(FeatureCatalog.matching("calibracao").contains { $0.title == "Modo de calibração" },
                   "feature finder: an unaccented Portuguese query finds Calibração")
            expect(BatteryReadoutCopy.percentageAccessibility(percent: 77, available: true) == "77 por cento", "accessibility: Portuguese percentage is spoken in words — \(BatteryReadoutCopy.percentageAccessibility(percent: 77, available: true))")
            expect(BatteryReadoutCopy.chargeLevelAccessibility(percent: 77, target: 80, available: true) == "Bateria a 77 por cento do objetivo de 80 por cento", "accessibility: Portuguese charge level is spoken in words")
            expect(CopyText.format("{waiting} · failed", values: ["waiting": "à espera"]) == "à espera · falhou", "power flow: the waiting-failed chip is Portuguese")
            expect(DailyStat.displayDay("2026-12-10") == "10/12/2026", "insights: the machine day key is displayed as a Portuguese date")
            let ptCycles: [Int: String] = [0: "0 ciclos de carga", 1: "1 ciclo de carga", 2: "2 ciclos de carga", 5: "5 ciclos de carga"]
            for (count, expected) in ptCycles { expect(AppText.EnhancementsHealth.chargeCycles(count) == expected, "plural 0/1/2/5: Portuguese charge cycles \(count) — \(AppText.EnhancementsHealth.chargeCycles(count))") }
            let ptMeasured: [Int: String] = [0: "0 dias medidos", 1: "1 dia medido", 2: "2 dias medidos", 5: "5 dias medidos"]
            for (count, expected) in ptMeasured {
                expect(AppText.Insights.measuredDays(count) == expected, "plural 0/1/2/5: Portuguese measured days \(count)")
                expect(AppText.Insights.measuredDaysConfidence(count, confidence: "confiança") == "\(expected) · confiança", "plural 0/1/2/5: Portuguese measured-day confidence \(count)")
            }
            let ptDays: [Int: String] = [0: "0 dias", 1: "1 dia", 2: "2 dias", 5: "5 dias"]
            for (count, expected) in ptDays { expect(AppText.Insights.dayCount(count) == expected, "plural 0/1/2/5: Portuguese calendar days \(count)") }
            let ptStatCycles: [Int: String] = [0: "0 ciclos", 1: "1 ciclo", 2: "2 ciclos", 5: "5 ciclos"]
            for (count, expected) in ptStatCycles { expect(AppText.WidgetCharge.cyclesDetail(count) == expected, "plural 0/1/2/5: Portuguese stat cycles \(count)") }
            let ptRuns: [Int: String] = [0: "0 execuções separadas", 1: "1 execução separada", 2: "2 execuções separadas", 5: "5 execuções separadas"]
            for (count, expected) in ptRuns { expect(AppText.WidgetsChartsTelemetryChart.separatedRuns(count) == expected, "plural 0/1/2/5: Portuguese separated runs \(count) — \(AppText.WidgetsChartsTelemetryChart.separatedRuns(count))") }
            let ptImages: [Int: String] = [0: "0 imagens", 1: "1 imagem", 2: "2 imagens", 5: "5 imagens"]
            for (count, images) in ptImages {
                expect(AppText.Snapshots.failedToWriteImages(count: count, paths: "x") == "Instantâneos: não foi possível escrever \(images): x", "plural 0/1/2/5: Portuguese snapshot images \(count) — \(AppText.Snapshots.failedToWriteImages(count: count, paths: "x"))")
            }
            let ptRawSamples: [Int: String] = [0: "0 amostras em bruto", 1: "1 amostra em bruto", 2: "2 amostras em bruto", 5: "5 amostras em bruto"]
            for (count, expected) in ptRawSamples { expect(TelemetryExportCopy.preview(count: count, range: .oneHour).hasPrefix(expected), "plural 0/1/2/5: Portuguese raw samples \(count) — \(TelemetryExportCopy.preview(count: count, range: .oneHour))") }
            let ptChartSamples: [Int: String] = [0: "0 amostras medidas", 1: "1 amostra medida", 2: "2 amostras medidas", 5: "5 amostras medidas"]
            for (count, expected) in ptChartSamples {
                let text = AppText.WidgetsChartsTelemetryChart.accessibilitySentence(title: "Bateria", sampleCount: count, range: "1h", minimum: "1", maximum: "2", runs: "1 execução")
                expect(text.contains(expected), "plural 0/1/2/5: Portuguese chart measured samples \(count) — \(text)")
            }
            expect(AppText.EnhancementsHealth.chargeCycles(1) == "1 ciclo de carga" && AppText.EnhancementsHealth.chargeCycles(2) == "2 ciclos de carga", "plural: Portuguese charge-cycle singular")
            expect(AppText.ActionCopy.settingsSaveFailure(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)) == "O disco está cheio, pelo que as definições não foram guardadas.", "settings save: Portuguese disk-full reason")
            expect(AppText.ActionCopy.settingsSaveFailure(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)) == "O macOS não permite que o ChargeGarden guarde as definições. Verifique as permissões da pasta e tente novamente.", "settings save: Portuguese permission reason")
            expect(AppText.ActionCopy.settingsSaveFailure(NSError(domain: "probe", code: 1)) == "Não foi possível guardar as definições.", "settings save: Portuguese unknown failure is generic")
            expect(AppText.ActionCopy.careStatus("Maintaining charge limit") == "A manter o limite de carga" && AppText.ActionCopy.careStatus("Charging paused") == "Carregamento em pausa" && AppText.ActionCopy.careStatus("Discharging to 50%") == "A descarregar até 50%",
                   "helper status: Portuguese care statuses and the dynamic discharge target")
            expect(MetricFormatting.conditionText("Fair", reported: true) == "Razoável" && MetricFormatting.conditionText("Poor", reported: true) == "Pobre",
                   "diagnostics: Fair/Poor conditions are Portuguese")
            expect(StatTile.spokenValue(value: "1,0\u{00A0}h", detail: nil) == "1,0 hora" && StatTile.spokenValue(value: "2,0\u{00A0}h", detail: nil) == "2,0 horas",
                   "spoken units: one hour is singular in Portuguese")
            expect(AppText.Guidance.updateHelper == "Atualizar auxiliar…" && AppText.ReferenceLayout.applySailingRange == "Aplicar intervalo de oscilação",
                   "copy: Update Helper and Apply sailing range use verb + full noun")
            expect(AppText.Insights.measuredDays(1) == "1 dia medido" && AppText.Insights.measuredDays(2) == "2 dias medidos", "plural: Portuguese measured-day singular")
            expect(AppText.WidgetCharge.cyclesDetail(1) == "1 ciclo" && AppText.WidgetCharge.cyclesDetail(2) == "2 ciclos", "plural: Portuguese stat-tile cycle singular")
            let oneSample = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: Date(timeIntervalSinceReferenceDate: 790_000_000), value: 50)]], title: "Bateria")
            expect(oneSample.contains("1 amostra medida") && !oneSample.contains("1 amostras medidas"), "plural: Portuguese chart summary uses one measured sample — \(oneSample)")
            let detail = AppText.Insights.capacityDetail(capacity: 4600, health: 94, day: DailyStat.displayDay("2026-12-10"))
            expect(detail.contains("10/12/2026") && !detail.contains("2026-12-10"), "insights: capacity detail uses the localised day, not the raw key — \(detail)")
        } else {
            expect(empty?.message == "No readings in this time range" && empty?.hint == "Telemetry appears after ChargeGarden records samples.", "raw copy: English chart empty state unchanged")
            expect(missing?.message == "No Battery Health measurements in this time range", "raw copy: English unavailable state unchanged — \(String(describing: missing))")
            expect(description.contains(" · battery reading ") && description.contains(" · latest refresh failed"), "raw copy: English VoiceOver fragments unchanged — \(description)")
            expect(health.healthPercent == "94%" && health.designCapacity == "5,103\u{00A0}mAh" && health.cycleCount == "1,204",
                   "raw copy: English health card matches the menu-bar metric formatting — \(health.healthPercent) / \(health.designCapacity) / \(health.cycleCount)")
            expect(health.designCapacity == model.metric("capacity", battery: { var b = fixed; b.capacity = 5_103; return b }()),
                   "raw copy: health card and menu-bar capacity agree")
            expect(ChargePreset.longevity.title == "50%" && DisplayFormat.percent(12, signed: true) == "+12%" && DisplayFormat.percent(-3, signed: true) == "-3%",
                   "raw copy: English preset and signed session percentages unchanged")
            expect(AppText.ActionCopy.shortcutHistoryTitle(CareAction.setLimit.title) == "Shortcut · Set charge limit", "raw copy: English Shortcut history title uses the action's title, not its raw identifier")
            expect(AppText.ActionCopy.longevityRollbackLabel("care") == "heat and discharge settings", "raw copy: English rollback label")
            expect(TelemetryExportRange.allCases.map(\.title) == ["15 minutes", "1 hour", "6 hours", "24 hours"], "raw copy: English graph-history picker titles unchanged")
            expect(FlowNode.spokenValue(value: "25.6\u{00A0}W", active: false) == "25.6 watts, idle", "raw copy: English idle flow node unchanged — \(FlowNode.spokenValue(value: "25.6 W", active: false))")
            expect(StatTile.spokenValue(value: "2.0\u{00A0}h", detail: nil) == "2.0 hours", "raw copy: English stat tile spoken hours unchanged — \(StatTile.spokenValue(value: "2.0 h", detail: nil))")
            let report = DiagnosticsReport.make(osVersion: "macOS 15", percent: 77, temperature: "29.7\u{00A0}°C", details: "x", homeDirectory: "/Users/ops")
            expect(report.contains("Battery: 77% · 29.7\u{00A0}°C"), "raw copy: English diagnostics header unchanged — \(report.prefix(60))")
            expect(InsightsPage.healthWindowDetail(measuredDays: 0, confidence: AppText.Insights.notEnoughData, hasDelta: false) == "0 measured days", "raw copy: English health window detail unchanged")
            expect(AppText.ReferenceLayout.chargeControlModeText("legacy") == "direct control" && AppText.ReferenceLayout.chargeControlModeText("firmware") == "firmware control" && AppText.ReferenceLayout.chargeControlModeText("unknown") == "not reported",
                   "diagnostics: English hardware backend values read as words, not protocol identifiers")
            expect(AppText.ActionCopy.settingsFileInvalid == "That file isn't a ChargeGarden settings backup.", "settings restore: the invalid-file message is unchanged in English")
            expect(AppText.Guidance.setupProgress == "Setup progress" && AppText.Guidance.setupStep(step: 3, count: 6) == "Step 3 of 6", "onboarding: progress is announced in English")
            expect(AppText.Popover.addsWidget == "Adds this widget to the popover.", "popover: the add-widget hint is unchanged in English")
            expect(FeatureCatalog.matching("calibration").contains { $0.title == "Calibration Mode" },
                   "feature finder: English search still matches an English title")
            expect(BatteryReadoutCopy.percentageAccessibility(percent: 77, available: true) == "77 percent", "accessibility: English percentage unchanged")
            expect(BatteryReadoutCopy.chargeLevelAccessibility(percent: 77, target: 80, available: true) == "Battery 77 percent of 80 percent target", "accessibility: English charge level unchanged")
            expect(CopyText.format("{waiting} · failed", values: ["waiting": "waiting"]) == "waiting · failed", "power flow: the waiting-failed chip is unchanged in English")
            expect(DailyStat.displayDay("2026-12-10", locale: Locale(identifier: "en_US")) == "Dec 10, 2026", "insights: English day display unchanged")
            let enCycles: [Int: String] = [0: "0 charge cycles", 1: "1 charge cycle", 2: "2 charge cycles", 5: "5 charge cycles"]
            for (count, expected) in enCycles { expect(AppText.EnhancementsHealth.chargeCycles(count) == expected, "plural 0/1/2/5: English charge cycles \(count) — \(AppText.EnhancementsHealth.chargeCycles(count))") }
            let enMeasured: [Int: String] = [0: "0 measured days", 1: "1 measured day", 2: "2 measured days", 5: "5 measured days"]
            for (count, expected) in enMeasured {
                expect(AppText.Insights.measuredDays(count) == expected, "plural 0/1/2/5: English measured days \(count)")
                expect(AppText.Insights.measuredDaysConfidence(count, confidence: "confidence") == "\(expected) · confidence", "plural 0/1/2/5: English measured-day confidence \(count)")
            }
            let enDays: [Int: String] = [0: "0 days", 1: "1 day", 2: "2 days", 5: "5 days"]
            for (count, expected) in enDays { expect(AppText.Insights.dayCount(count) == expected, "plural 0/1/2/5: English calendar days \(count)") }
            let enStatCycles: [Int: String] = [0: "0 cycles", 1: "1 cycle", 2: "2 cycles", 5: "5 cycles"]
            for (count, expected) in enStatCycles { expect(AppText.WidgetCharge.cyclesDetail(count) == expected, "plural 0/1/2/5: English stat cycles \(count)") }
            let enRuns: [Int: String] = [0: "0 separated runs", 1: "1 separated run", 2: "2 separated runs", 5: "5 separated runs"]
            for (count, expected) in enRuns { expect(AppText.WidgetsChartsTelemetryChart.separatedRuns(count) == expected, "plural 0/1/2/5: English separated runs \(count) — \(AppText.WidgetsChartsTelemetryChart.separatedRuns(count))") }
            let enImages: [Int: String] = [0: "0 images", 1: "1 image", 2: "2 images", 5: "5 images"]
            for (count, images) in enImages {
                expect(AppText.Snapshots.failedToWriteImages(count: count, paths: "x") == "Snapshots: failed to write \(images): x", "plural 0/1/2/5: English snapshot images \(count) — \(AppText.Snapshots.failedToWriteImages(count: count, paths: "x"))")
            }
            let enRawSamples: [Int: String] = [0: "0 raw samples", 1: "1 raw sample", 2: "2 raw samples", 5: "5 raw samples"]
            for (count, expected) in enRawSamples { expect(TelemetryExportCopy.preview(count: count, range: .oneHour).hasPrefix(expected), "plural 0/1/2/5: English raw samples \(count) — \(TelemetryExportCopy.preview(count: count, range: .oneHour))") }
            let enChartSamples: [Int: String] = [0: "0 measured samples", 1: "1 measured sample", 2: "2 measured samples", 5: "5 measured samples"]
            for (count, expected) in enChartSamples {
                let text = AppText.WidgetsChartsTelemetryChart.accessibilitySentence(title: "Battery", sampleCount: count, range: "1h", minimum: "1", maximum: "2", runs: "1 run")
                expect(text.contains(expected), "plural 0/1/2/5: English chart measured samples \(count) — \(text)")
            }
            expect(AppText.EnhancementsHealth.chargeCycles(1) == "1 charge cycle" && AppText.EnhancementsHealth.chargeCycles(2) == "2 charge cycles", "plural: English charge-cycle singular")
            expect(AppText.ActionCopy.settingsSaveFailure(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)) == "The disk is full, so the settings weren't saved.", "settings save: English disk-full reason")
            expect(AppText.ActionCopy.settingsSaveFailure(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)) == "macOS won't let ChargeGarden save its settings. Check the folder's permissions and try again.", "settings save: English permission reason")
            expect(AppText.ActionCopy.settingsSaveFailure(NSError(domain: "probe", code: 1)) == "The settings couldn't be saved.", "settings save: unknown failures use generic copy, not a system sentence")
            expect(AppText.ActionCopy.careStatus("Maintaining charge limit") == "Maintaining charge limit" && AppText.ActionCopy.careStatus("Discharging to 50%") == "Discharging to 50%" && AppText.ActionCopy.careStatus("Future status") == nil,
                   "helper status: known care statuses are copy, dynamic discharge keeps its target, unknown values fall back")
            expect(MetricFormatting.conditionText("Fair", reported: true) == "Fair" && MetricFormatting.conditionText("Poor", reported: true) == "Poor",
                   "diagnostics: Fair/Poor conditions are localised instead of leaking the OS string")
            expect(StatTile.spokenValue(value: "1.0\u{00A0}h", detail: nil) == "1.0 hour" && StatTile.spokenValue(value: "2.0\u{00A0}h", detail: nil) == "2.0 hours",
                   "spoken units: one hour is singular")
            expect(AppText.Insights.measuredDays(1) == "1 measured day" && AppText.Insights.measuredDays(2) == "2 measured days", "plural: English measured-day singular")
            expect(AppText.WidgetCharge.cyclesDetail(1) == "1 cycle" && AppText.WidgetCharge.cyclesDetail(2) == "2 cycles", "plural: English stat-tile cycle singular")
            let oneSample = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: Date(timeIntervalSinceReferenceDate: 790_000_000), value: 50)]], title: "Battery")
            expect(oneSample.contains("1 measured sample") && !oneSample.contains("1 measured samples"), "plural: English chart summary uses one measured sample — \(oneSample)")
        }
    }
}

/// FlowLayout placement (R5-2): chips keep their ideal width, wrap only when the next one would
/// overflow, never overlap, keep reading order, and an over-long chip is clamped to the line.
func flowLayoutProperties() {
    let sizes = [CGSize(width: 120, height: 24), CGSize(width: 200, height: 24), CGSize(width: 90, height: 30), CGSize(width: 260, height: 24)]
    let result = FlowLayout.frames(sizes: sizes, maxWidth: 440, spacing: 8, lineSpacing: 8)
    expect(result.frames.map(\.width) == [120, 200, 90, 260], "flow layout: chips keep their ideal width (no truncation)")
    expect(result.frames.map(\.minY) == [0, 0, 0, 38], "flow layout: wraps only when the next chip would overflow — \(result.frames.map(\.minY))")
    expect(result.height == 62, "flow layout: line height is the tallest chip, plus line spacing — \(result.height)")
    let clamped = FlowLayout.frames(sizes: [CGSize(width: 900, height: 40)], maxWidth: 300, spacing: 8, lineSpacing: 8)
    expect(clamped.frames.first?.width == 300 && clamped.frames.first?.minX == 0, "flow layout: an over-long chip is clamped to the line width")
    expect(FlowLayout.frames(sizes: [], maxWidth: 300, spacing: 8, lineSpacing: 8).height == 0, "flow layout: no chips, no height")
    // Randomised: no overlaps, nothing past the line, order preserved (left-to-right, top-to-bottom).
    var rng = SystemRandomNumberGenerator()
    for _ in 0..<500 {
        let width = CGFloat(Int.random(in: 120...800, using: &rng))
        let items = (0..<Int.random(in: 0...20, using: &rng)).map { _ in CGSize(width: CGFloat(Int.random(in: 20...900, using: &rng)), height: CGFloat(Int.random(in: 18...60, using: &rng))) }
        let placed = FlowLayout.frames(sizes: items, maxWidth: width, spacing: 6, lineSpacing: 6).frames
        var ok = placed.allSatisfy { $0.minX >= 0 && $0.maxX <= width + 0.001 }
        for i in placed.indices { for j in placed.indices where j > i { if placed[i].intersects(placed[j]) { ok = false } } }
        for i in placed.indices.dropFirst() where !(placed[i].minY > placed[i - 1].minY || (placed[i].minY == placed[i - 1].minY && placed[i].minX > placed[i - 1].minX)) { ok = false }
        expect(ok, "flow layout: random line \(width) — no overlap, within line, reading order kept")
    }
}

/// R5-3 pins: spoken durations follow the copy language, the manual-sleep menu no longer uses
/// English literals, and the corrected Portuguese strings keep their meaning and sentence case.
@MainActor func spokenDurationChecks() {
    let en = Locale(identifier: "en_US"), pt = Locale(identifier: "pt_PT")
    expect(DisplayFormat.spokenDuration(minutes: 30, locale: en) == "30 minutes", "duration: English 30 minutes — \(DisplayFormat.spokenDuration(minutes: 30, locale: en))")
    expect(DisplayFormat.spokenDuration(minutes: 60, locale: en) == "1 hour", "duration: English 1 hour")
    expect(DisplayFormat.spokenDuration(minutes: 180, locale: en) == "3 hours", "duration: English 3 hours")
    expect(DisplayFormat.spokenDuration(minutes: 30, locale: pt) == "30 minutos", "duration: Portuguese 30 minutos — \(DisplayFormat.spokenDuration(minutes: 30, locale: pt))")
    expect(DisplayFormat.spokenDuration(minutes: 60, locale: pt) == "1 hora", "duration: Portuguese 1 hora — \(DisplayFormat.spokenDuration(minutes: 60, locale: pt))")
    expect(DisplayFormat.spokenDuration(minutes: 180, locale: pt) == "3 horas", "duration: Portuguese 3 horas")
    expect(DisplayFormat.spokenDuration(minutes: 90, locale: en).contains("30 minutes"), "duration: mixed hours and minutes keep both units")
    CopyText.setPreference("portuguese")
    expect(AppText.ReferenceLayout.longevitySailingRange == "Oscilação de 45–50%", "longevity card: Portuguese sailing row — \(AppText.ReferenceLayout.longevitySailingRange)")
    expect(CopyText.tr("Discharge to Charge Limit") == "Descarregar até ao limite de carga", "Portuguese: macOS-calibration option says discharge down to the limit")
    CopyText.setPreference("english")
    expect(AppText.ReferenceLayout.longevitySailingRange == "45–50% sailing", "longevity card: English sailing row unchanged")
    CopyText.setPreference("system")
}

/// R5-4: environment-formatted controls (DatePicker, Text(_:style:)) follow the copy language.
/// Hosted view trees cannot be inspected headless, so the pin is structural: every hosting root
/// and every sheet applies `copyLanguageEnvironment()`, and the modifier injects exactly the copy
/// locale and calendar.
@MainActor func copyLanguageEnvironmentChecks() {
    let appDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    func source(_ name: String) -> String { (try? String(contentsOf: appDirectory.appendingPathComponent(name), encoding: .utf8)) ?? "" }
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: appDirectory.path)) ?? []).filter { $0.hasSuffix(".swift") && !$0.hasPrefix("Checks") && !$0.hasPrefix("ParityChecks") }
    var uncovered: [String] = []
    for name in names {
        for (index, line) in source(name).split(separator: "\n", omittingEmptySubsequences: false).enumerated()
        where line.contains(".sheet(") && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && !line.contains("copyLanguageEnvironment()") {
            uncovered.append("\(name):\(index + 1)")
        }
    }
    expect(uncovered.isEmpty, "copy locale environment: every sheet applies copyLanguageEnvironment() — missing at \(uncovered)")
    expect(source("Popover.swift").contains("PopoverView(model: model)") && source("Popover.swift").contains(".copyLanguageEnvironment()"), "copy locale environment: popover root applies it")
    expect(source("ReferenceLayout.swift").contains(".environment(\\.cardAccent, model.accentColor)\n        .copyLanguageEnvironment()"), "copy locale environment: window root applies it")
    expect(source("ReferenceLayout.swift").contains("environment(\\.locale, CopyText.locale).environment(\\.calendar, CopyCalendar.current)"), "copy locale environment: modifier injects the copy locale and calendar")
    CopyText.setPreference("portuguese")
    expect(CopyCalendar.current.locale?.identifier == "pt_PT" && CopyText.locale.identifier == "pt_PT", "copy locale environment: Portuguese injects pt_PT")
    let sample = Date(timeIntervalSince1970: 1_796_731_200)
    expect(sample.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(CopyText.locale)) != sample.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "en_US"))),
           "copy locale environment: pt_PT and en_US date-picker formats differ, so the injection is observable")
    CopyText.setPreference("system")
}

/// R5-5: the root tint reaches text contrast everywhere it can be drawn, keeps its hue, and no
/// semantic font hides inside a conditional where A8's `.font(.style)` ratchet cannot see it.
@MainActor func accentTintAndFontChecks() {
    let accents: [(String, Color)] = [("green", Color(red: 0.54, green: 0.85, blue: 0.61)), ("blue", .cyan), ("orange", .orange), ("purple", .purple)]
    for (name, accent) in accents {
        for dark in [false, true] {
            let tint = Contrast.accentTint(accent, dark: dark)
            let surfaces = [Contrast.card(dark: dark), Contrast.window(dark: dark)] + Hue.all.map { Contrast.cardBackground(hue: $0, dark: dark) }
            let worst = surfaces.map { Contrast.ratio(tint, $0) }.min() ?? 0
            expect(worst >= Contrast.text, "accent tint: \(name) \(dark ? "dark" : "light") reaches 4.5:1 on every surface (worst \(String(format: "%.2f", worst)))")
            let raw = Contrast.RGB(accent)
            let moved = abs(tint.r - raw.r) + abs(tint.g - raw.g) + abs(tint.b - raw.b)
            expect(tint != .black && tint != .white && !(tint.r == tint.g && tint.g == tint.b), "accent tint: \(name) \(dark ? "dark" : "light") keeps a hue")
            let rawWorst = surfaces.map { Contrast.ratio(raw, $0) }.min() ?? 0
            if rawWorst >= Contrast.text { expect(moved < 0.0001, "accent tint: an accent readable on every surface is left unchanged (\(name))") }
            expect(moved < 1.2, "accent tint: \(name) \(dark ? "dark" : "light") moves no further than needed (Δ \(String(format: "%.2f", moved)))")
        }
    }
    print("Accent tint (worst surface, raw → tint): " + accents.flatMap { name, accent in [false, true].map { dark -> String in
        let surfaces = [Contrast.card(dark: dark), Contrast.window(dark: dark)] + Hue.all.map { Contrast.cardBackground(hue: $0, dark: dark) }
        let raw = surfaces.map { Contrast.ratio(Contrast.RGB(accent), $0) }.min() ?? 0
        let tinted = surfaces.map { Contrast.ratio(Contrast.accentTint(accent, dark: dark), $0) }.min() ?? 0
        return "\(name) \(dark ? "dark" : "light") \(String(format: "%.2f", raw))→\(String(format: "%.2f", tinted))"
    } }.joined(separator: "; "))
    let rawGreen = Contrast.ratio(Contrast.RGB(Color(red: 0.54, green: 0.85, blue: 0.61)), Contrast.card(dark: false))
    expect(rawGreen < 2, "accent tint: the default green is unreadable raw on a light card (\(String(format: "%.2f", rawGreen))) — the reason this exists")

    let appDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: appDirectory.path)) ?? []).filter { $0.hasSuffix(".swift") && !$0.hasPrefix("Checks") && !$0.hasPrefix("ParityChecks") }
    var conditional: [String] = []
    var rootTints: [String] = []
    var rawInk: [String] = []
    // R5-10: text and status symbols may not be drawn in a raw accent, orange or red; the
    // system colours measure as low as 1.30:1 (accent) and 1.72:1 (orange) on a light card and
    // red still lands at 3.55:1, under the 4.5:1 text minimum. They go through readableForeground
    // instead. A genuinely decorative non-text use can opt out with a `raw ink: decorative`
    // comment on the same line, so the exception is visible in review.
    let rawInkPatterns = [".foregroundStyle(.orange)", ".foregroundStyle(Color.orange)", ".foregroundStyle(.red)",
                          ".foregroundStyle(Color.red)", ".foregroundStyle(model.accentColor)",
                          ".foregroundColor(.orange)", ".foregroundColor(.red)"]
    for name in names {
        let text = (try? String(contentsOf: appDirectory.appendingPathComponent(name), encoding: .utf8)) ?? ""
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let source = String(line)
            // The charge ring's centre text is proportional to its fixed circle by design (A8
            // review) and is duplicated in accessible text; everything else must scale.
            if name != "EnhancementsChargeRing.swift",
               source.range(of: #"\.font\([^)]*[?:]\s*\.(largeTitle|title2|title3|title|headline|body|callout|subheadline|footnote|caption2|caption)\b"#, options: .regularExpression) != nil {
                conditional.append("\(name):\(index + 1)")
            }
            if source.contains(".tint(model.accentColor)") || source.contains(".tint(accent)") { rootTints.append("\(name):\(index + 1)") }
            if rawInkPatterns.contains(where: { source.contains($0) }) && !source.contains("raw ink: decorative") {
                rawInk.append("\(name):\(index + 1)")
            }
        }
    }
    expect(conditional.isEmpty, "font ratchet: no semantic font inside a conditional .font(…) — \(conditional)")
    expect(rootTints.isEmpty, "accent tint: roots use readableAccentTint, not the raw accent — \(rootTints)")
    expect(rawInk.isEmpty, "raw ink: text and status symbols use readableForeground, not a raw accent/orange/red — \(rawInk)")
    // The red path is as important as orange: raw .red text is 3.55:1 on a light card. The
    // resolved colour must clear 4.5:1 on every surface the modifier can be drawn on.
    for (name, color) in [("orange", Color.orange), ("red", Color.red)] {
        for dark in [false, true] {
            let surfaces = [Contrast.card(dark: dark), Contrast.window(dark: dark)] + Hue.all.map { Contrast.cardBackground(hue: $0, dark: dark) }
            let worst = surfaces.map { Contrast.ratio(Contrast.accentTint(color, dark: dark), $0) }.min() ?? 0
            expect(worst >= Contrast.text, "raw ink: \(name) \(dark ? "dark" : "light") reaches 4.5:1 after readableForeground (worst \(String(format: "%.2f", worst)))")
        }
    }
}

/// R5-7: a key with leading/trailing spaces is concatenated with neighbouring text, so its
/// translation must keep exactly those edge spaces. Three Portuguese entries had dropped them
/// ("SoC4,8\u{00A0}W", "Ciclos:676.", "…dias.Ciclos: 676."). Templates are preferred; this contract
/// makes any remaining edge-spaced fragment safe.
@MainActor func translationEdgeWhitespaceChecks() {
    func edges(_ s: String) -> (Int, Int) {
        (s.prefix { $0 == " " }.count, String(s.reversed()).prefix { $0 == " " }.count)
    }
    let broken = PortugueseCopy.table.filter { edges($0.key) != edges($0.value) }.map(\.key).sorted()
    expect(broken.isEmpty, "translation edges: Portuguese keeps every key's leading/trailing spaces — \(broken.prefix(5))")
    CopyText.setPreference("portuguese")
    expect(AppText.PowerFlow.socWatts(4.8) == "SoC 4,8\u{00A0}W", "translation edges: Portuguese SoC reading is spaced — \(AppText.PowerFlow.socWatts(4.8))")
    expect(AppText.Insights.cyclesLine("1204") == "Ciclos: 1204.", "translation edges: Portuguese cycles line is spaced")
    expect(AppText.Insights.cyclesAfterReason("Sem novos ciclos.", cycles: "676") == "Sem novos ciclos. Ciclos: 676.", "translation edges: reason and cycles are separated")
    CopyText.setPreference("english")
    expect(AppText.PowerFlow.socWatts(4.8) == "SoC 4.8\u{00A0}W" && AppText.Insights.cyclesLine("1,204") == "Cycles: 1,204.", "translation edges: English output unchanged")
    CopyText.setPreference("system")
}

/// R5-9: memoised catalogues and cached language resolution must still follow live switches.
@MainActor func copyCacheSwitchChecks() {
    for _ in 0..<3 {
        CopyText.setPreference("english")
        let enNav = NavSection.section(for: "menubar").title, enWidget = WidgetDefinition.all.first { $0.id == "healthGraph" }?.title
        expect(CopyText.locale.identifier == "en_US", "copy cache: English locale")
        CopyText.setPreference("portuguese")
        let ptNav = NavSection.section(for: "menubar").title, ptWidget = WidgetDefinition.all.first { $0.id == "healthGraph" }?.title
        expect(CopyText.locale.identifier == "pt_PT", "copy cache: Portuguese locale")
        expect(enNav == "Settings" && ptNav == "Definições", "copy cache: navigation catalogue follows the switch — \(enNav) / \(ptNav)")
        expect(enWidget != nil && ptWidget != nil && enWidget != ptWidget, "copy cache: widget catalogue follows the switch — \(String(describing: enWidget)) / \(String(describing: ptWidget))")
    }
    CopyText.setPreference("system")
    expect(CopyText.language == .english || CopyText.language == .portuguese, "copy cache: system mode resolves to a concrete language")
}
