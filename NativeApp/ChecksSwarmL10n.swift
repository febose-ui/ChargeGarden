import Foundation

#if SELF_TEST
/// SW04 localisation quality ratchet. Unlike the structural contract, these checks enforce the
/// human pt-PT glossary in docs/swarm-dec12/glossary.md: no Brazilian terms, no machine-translation
/// calques, canonical feature names, and locale-correct unit spacing. The forbidden terms are read
/// from the glossary itself so documentation and enforcement cannot drift apart.
@MainActor func swarmL10nQualityChecks() {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let glossaryURL = root.appendingPathComponent("docs/swarm-dec12/glossary.md")
    guard let glossary = try? String(contentsOf: glossaryURL, encoding: .utf8) else {
        expect(false, "l10n glossary: docs/swarm-dec12/glossary.md is readable")
        return
    }
    expect(glossary.contains("modo de pausa") && glossary.contains("adaptador de corrente") && glossary.contains("cópia de segurança"),
           "l10n glossary: canonical Apple pt-PT terms are documented")

    var forbidden: [(term: String, advice: String)] = []
    for line in glossary.split(separator: "\n") {
        guard line.hasPrefix("- forbidden: ") else { continue }
        let rest = line.dropFirst("- forbidden: ".count)
        let parts = rest.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let term = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
        let advice = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        if !term.isEmpty { forbidden.append((term, advice)) }
    }
    expect(forbidden.count >= 25, "l10n glossary: machine-enforced forbidden-term rules are present (\(forbidden.count))")

    func violates(_ value: String, term: String) -> Bool {
        let lower = value.lowercased()
        let needle = term.lowercased()
        if needle == "barra de menu" {
            return lower.replacingOccurrences(of: "barra de menus", with: "").contains(needle)
        }
        return lower.contains(needle)
    }
    var violations: [String] = []
    for (key, value) in PortugueseCopy.table {
        for rule in forbidden where violates(value, term: rule.term) {
            violations.append("\(rule.term) in ‘\(key.prefix(48))’ — \(rule.advice)")
        }
    }
    expect(violations.isEmpty,
           "l10n glossary: Portuguese copy contains no forbidden pt-BR/calque/inconsistent terms (\(violations.count)): \(violations.prefix(10).joined(separator: " | "))")

    let canonical: [String: String] = [
        "Sleep": "Pausa",
        "Sleep Control": "Controlo do modo de pausa",
        "Manual Sleep Control": "Controlo manual do modo de pausa",
        "Power & Sleep": "Energia e pausa",
        "Power Adapter": "Adaptador de corrente",
        "High Power Mode": "Modo de alta potência",
        "Low Power Mode": "Modo de baixo consumo",
        "Power Flow": "Fluxo de potência",
        "Display": "Ecrã",
        "Holding": "A manter",
        "Plugged in": "Ligado à corrente",
        "Unplugged": "Desligado da corrente",
        "Back Up Settings…": "Criar cópia de segurança das definições…",
        "Settings Backup": "Cópia de segurança das definições",
        "Target": "Objetivo",
        "Target: {target}": "Objetivo: {target}",
        "Charge Control": "Controlo de carga",
        "Charge control": "Controlo de carga",
        "Live Status": "Estado em tempo real",
        "Charge Before…": "Carregar antes de…",
        "Low Power": "Baixo consumo",
        "On Battery": "Com bateria",
        "On Power Adapter": "Com adaptador de corrente",
        "Skip Setup": "Ignorar",
        "Get Started": "Começar",
        "Quick Setup Survey": "Inquérito de configuração rápida",
    ]
    var wrongCanonical: [String] = []
    for (key, expected) in canonical where PortugueseCopy.table[key] != expected {
        wrongCanonical.append("\(key) => \(PortugueseCopy.table[key] ?? "<missing>")")
    }
    expect(wrongCanonical.isEmpty, "l10n glossary: canonical feature/status translations are consistent: \(wrongCanonical.sorted().prefix(8).joined(separator: " | "))")

    // Duplicate keys in a Swift dictionary literal compile silently and discard one translation.
    // The runtime table cannot see the loser, so scan the source lines as text as well.
    let nativeURL = root.appendingPathComponent("NativeApp")
    let portugueseFiles = ((try? FileManager.default.contentsOfDirectory(atPath: nativeURL.path)) ?? []).filter {
        $0.hasPrefix("AppTextPortuguese") && $0.hasSuffix(".swift")
    }.sorted()
    expect(portugueseFiles.count == 9, "l10n table: Portuguese copy is split into eight surface files plus the aggregator (found \(portugueseFiles.count))")
    var seen: Set<String> = []
    var duplicates: [String] = []
    for file in portugueseFiles {
        let tableSource = (try? String(contentsOf: nativeURL.appendingPathComponent(file), encoding: .utf8)) ?? ""
        for line in tableSource.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\""), let colon = trimmed.range(of: "\":") else { continue }
            let rawKey = String(trimmed[..<colon.lowerBound])
            if !seen.insert(rawKey).inserted { duplicates.append(rawKey) }
        }
    }
    expect(duplicates.isEmpty, "l10n table: no duplicate Portuguese keys in the split source literals: \(duplicates.prefix(5))")
    let expectedSurfaces = ["popover", "settings", "insights", "charts", "guidance", "intents", "errors", "common"]
    expect(PortugueseCopy.copySurfaces.map(\.name) == expectedSurfaces, "l10n table: surface groups are exactly popover/settings/insights/charts/guidance/intents/errors/common")
    expect(PortugueseCopy.copySurfaces.allSatisfy { !$0.table.isEmpty }, "l10n table: every Portuguese surface group is non-empty")
    expect(PortugueseCopy.copySurfaces.reduce(0) { $0 + $1.table.count } == PortugueseCopy.table.count,
           "l10n table: surface groups partition every Portuguese key exactly once")

    func visibleCopyTokens(_ text: String) -> Set<String> {
        var scrubbed = text.replacingOccurrences(of: #"\{[^{}]+\}"#, with: " ", options: .regularExpression)
        for filename in ["state.json.before-reset", "state.json.before-restore", "state.json"] {
            scrubbed = scrubbed.replacingOccurrences(of: filename, with: " ")
        }
        guard let wordRegex = try? NSRegularExpression(pattern: #"\p{L}[\p{L}\p{M}]{2,}"#) else { return [] }
        return Set(wordRegex.matches(in: scrubbed, range: NSRange(scrubbed.startIndex..., in: scrubbed)).compactMap { match in
            Range(match.range, in: scrubbed).map { scrubbed[$0].lowercased() }
        })
    }
    let sharedAllowed: Set<String> = [
        "chargegarden", "aldente", "mac", "macs", "macos", "apple", "intel", "magsafe", "led", "usb", "cpu", "gpu", "neural", "engine", "soc", "mah",
        "url", "csv", "json", "png", "plist", "firmware", "hardware", "software", "daemon", "socket", "web", "chip", "batt", "powermetrics", "mediaanalysisd",
        "readme", "dock", "escape", "fahrenheit", "english", "português", "portugal", "popover", "widget", "widgets", "layout", "layouts", "design",
        "item", "manual", "normal", "use", "configure", "zero", "menu", "pause", "linear", "original", "editor", "regular",
    ]
    var untranslatedShared: [String] = []
    for (key, value) in PortugueseCopy.table {
        let leaked = visibleCopyTokens(key).intersection(visibleCopyTokens(value)).subtracting(sharedAllowed)
        if !leaked.isEmpty { untranslatedShared.append("\(leaked.sorted().joined(separator: ",")) in ‘\(key.prefix(54))’") }
    }
    expect(untranslatedShared.isEmpty,
           "l10n native reading: Portuguese values contain no untranslated English words shared with their keys (\(untranslatedShared.count)): \(untranslatedShared.prefix(8).joined(separator: " | "))")

    // pt-PT units use decimal comma and a non-breaking space between number and unit. This is a
    // formatter contract, not something individual copy call sites may concatenate differently.
    let pt = Locale(identifier: "pt_PT")
    let nbsp = "\u{00A0}"
    expect(DisplayFormat.decimal(12.5, digits: 1, locale: pt) == "12,5", "l10n formatting: pt-PT decimal comma")
    expect(DisplayFormat.watts(12.5, locale: pt) == "12,5\(nbsp)W", "l10n formatting: watts use a non-breaking unit space — \(DisplayFormat.watts(12.5, locale: pt))")
    expect(DisplayFormat.volts(20.0, locale: pt) == "20,00\(nbsp)V", "l10n formatting: volts use a non-breaking unit space")
    expect(DisplayFormat.amps(-1.0, signed: true, locale: pt) == "-1,00\(nbsp)A", "l10n formatting: signed amps use locale minus and a non-breaking unit space")
    expect(DisplayFormat.temperature(29.7, fahrenheit: false, locale: pt) == "29,7\(nbsp)°C", "l10n formatting: Celsius uses a non-breaking unit space")
    expect(DisplayFormat.milliampHours(5103, locale: pt).hasSuffix("\(nbsp)mAh"), "l10n formatting: mAh uses a non-breaking unit space")
    expect(DisplayFormat.hours(2.0, locale: pt) == "2,0\(nbsp)h", "l10n formatting: hours use a non-breaking unit space")
    expect(DisplayFormat.percent(80, locale: pt) == "80%", "l10n formatting: Foundation pt-PT percent format is preserved")
    expect(DisplayFormat.compactDuration(minutes: 125, locale: pt) == "2h\(nbsp)05m", "l10n formatting: compact duration components do not break across lines")

    CopyText.setPreference("english")
    let englishCapacity = AppText.Insights.capacityDecline(mAhPerDay: 2, date: Date(timeIntervalSince1970: 1_800_000_000), measuredDays: 21, spanDays: 30)
    let englishCycles = AppText.Insights.cyclesMilestone(latestCycles: 600, ratePerDay: 0.5, date: Date(timeIntervalSince1970: 1_800_000_000), measuredDays: 14, spanDays: 20)
    let englishPlan = AppText.Insights.chargePlanSummary(rate: 40, neededPercent: 30, hoursNeeded: 0.75, start: Date(timeIntervalSince1970: 1_800_000_000), windowMinutes: 180)
    expect(englishCapacity.contains("based on 21 measured days spanning 30 days") && englishCapacity.contains("projection, not a guarantee"),
           "l10n insight honesty: English capacity copy names measured evidence, window and uncertainty — \(englishCapacity)")
    expect(englishCycles.contains("measured rate") && englishCycles.contains("14 measured days spanning 20 days"),
           "l10n insight honesty: English cycle copy names measured evidence and window — \(englishCycles)")
    expect(englishPlan.contains("over the last 3 hours") && englishPlan.contains("about"),
           "l10n insight honesty: English charge plan names its window and approximation — \(englishPlan)")
    expect(AppText.Insights.dayCount(1) == "1 day" && AppText.Insights.dayCount(2) == "2 days",
           "l10n insight honesty: English calendar-day plural rules")

    CopyText.setPreference("portuguese")
    let portugueseCapacity = AppText.Insights.capacityDecline(mAhPerDay: 2, date: Date(timeIntervalSince1970: 1_800_000_000), measuredDays: 21, spanDays: 30)
    let portuguesePlan = AppText.Insights.chargePlanSummary(rate: 40, neededPercent: 30, hoursNeeded: 0.75, start: Date(timeIntervalSince1970: 1_800_000_000), windowMinutes: 180)
    expect(portugueseCapacity.contains("com base em 21 dias medidos ao longo de 30 dias") && portugueseCapacity.contains("projeção"),
           "l10n insight honesty: Portuguese capacity copy names measured evidence, window and uncertainty — \(portugueseCapacity)")
    expect(portuguesePlan.contains("nas últimas 3 horas") && portuguesePlan.contains("cerca de"),
           "l10n insight honesty: Portuguese charge plan names its window and approximation — \(portuguesePlan)")
    expect(AppText.Insights.dayCount(1) == "1 dia" && AppText.Insights.dayCount(2) == "2 dias",
           "l10n insight honesty: Portuguese calendar-day plural rules")

    CopyText.setPreference("portuguese")
    expect(AppText.ReferenceLayout.maximumTemperature(35, fahrenheit: false) == "Temperatura máxima: 35\(nbsp)°C",
           "l10n dynamic formatting: maximum temperature uses the formatter in Celsius — \(AppText.ReferenceLayout.maximumTemperature(35, fahrenheit: false))")
    expect(AppText.ReferenceLayout.maximumTemperature(35, fahrenheit: true) == "Temperatura máxima: 95\(nbsp)°F",
           "l10n dynamic formatting: maximum temperature honours Fahrenheit — \(AppText.ReferenceLayout.maximumTemperature(35, fahrenheit: true))")
    expect(AppText.Insights.capacityWindowDelta(mAh: 12, percent: 1.5) == "+12\(nbsp)mAh · +1,5%",
           "l10n dynamic formatting: capacity deltas format signed values with units — \(AppText.Insights.capacityWindowDelta(mAh: 12, percent: 1.5))")
    expect(AppText.WidgetManualSleep.customDuration(minutes: 90) == "1h\(nbsp)30min" && AppText.WidgetManualSleep.customDuration(minutes: 60) == "1h",
           "l10n dynamic formatting: custom durations use localized abbreviated units — \(AppText.WidgetManualSleep.customDuration(minutes: 90)) / \(AppText.WidgetManualSleep.customDuration(minutes: 60))")
    expect(AppText.ActionCopy.batteryAboveLimitNotification(percent: 84, limit: 80) == "A bateria está a 84%, acima do seu limite de 80%. Abra o ChargeGarden para ver os detalhes.",
           "l10n dynamic formatting: over-limit notification formats percent values")
    CopyText.setPreference("system")

    let actionsSource = (try? String(contentsOf: root.appendingPathComponent("NativeApp/AppTextCopyActions.swift"), encoding: .utf8)) ?? ""
    expect(!actionsSource.contains(#"values: ["percent": "\(percent)", "limit": "\(limit)"]"#),
           "l10n dynamic formatting: notification percent/limit are not raw integer interpolation")
    let dynamicSource = (try? String(contentsOf: root.appendingPathComponent("NativeApp/AppTextDynamic.swift"), encoding: .utf8)) ?? ""
    expect(!dynamicSource.contains("Maximum Temperature: {temperature} °C") && !dynamicSource.contains("{mAh} mAh · {percent}%") && !dynamicSource.contains("{hours} h {minutes} min"),
           "l10n dynamic formatting: temperature, capacity and duration copy do not concatenate raw units")
    var rawPercentFiles: [String] = []
    for name in ["Policy.swift", "ReadoutHealth.swift", "AppTextDynamic.swift", "AppTextCopyActions.swift"] {
        let source = (try? String(contentsOf: root.appendingPathComponent("NativeApp/" + name), encoding: .utf8)) ?? ""
        if ["{limit}%", "{target}%", "{lower}%", "{rate}%", "{needed}%"].contains(where: source.contains) {
            rawPercentFiles.append(name)
        }
    }
    expect(rawPercentFiles.isEmpty, "l10n dynamic formatting: percent signs are not concatenated after numeric placeholders in \(rawPercentFiles)")

    let localisationSource = (try? String(contentsOf: root.appendingPathComponent("NativeApp/Localisation.swift"), encoding: .utf8)) ?? ""
    for literal in ["+ \" W\"", "+ \" V\"", "+ \" A\"", "+ \" h\"", "+ \" mAh\"", "\" °C\"", "\" °F\""] {
        expect(!localisationSource.contains(literal), "l10n formatting: DisplayFormat does not concatenate breakable unit spacing (\(literal))")
    }
}
#endif
