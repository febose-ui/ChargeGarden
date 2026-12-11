import Foundation

/// Relay8b native-control font scaling contract. Native Picker/Menu faces and the text portion
/// of Stepper freeze at the default macOS control size, so production surfaces must use the
/// scaled wrappers. The wrappers still use real menus/stepper buttons underneath; this is a
/// typography regression scan, not a rejection of native interaction.
@MainActor func scaledSettingsControlChecks() {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
    var offenders: [String] = []
    for name in names where name.hasSuffix(".swift") && !name.hasPrefix("Checks") && !name.hasPrefix("ParityChecks") && name != "ControlStyles.swift" {
        guard let text = try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8) else { continue }
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let source = String(line)
            if scaledControlConstructor(source, "Picker") { offenders.append("\(name):\(index + 1) raw Picker") }
            if scaledControlConstructor(source, "Stepper") { offenders.append("\(name):\(index + 1) raw Stepper") }
            if scaledControlConstructor(source, "Menu") { offenders.append("\(name):\(index + 1) raw Menu") }
            if scaledControlConstructor(source, "DatePicker") { offenders.append("\(name):\(index + 1) raw DatePicker") }
            if source.contains("pickerStyle(.segmented)") { offenders.append("\(name):\(index + 1) segmented control") }
        }
    }
    expect(offenders.isEmpty, "scaled controls: no unscaled Picker/Menu/Stepper/DatePicker/segmented call sites remain — \(offenders.joined(separator: " | "))")

    guard let styles = try? String(contentsOf: root.appendingPathComponent("ControlStyles.swift"), encoding: .utf8) else {
        expect(false, "scaled controls: ControlStyles.swift is readable")
        return
    }
    expect(styles.contains("Stepper(value: $value") && styles.contains("Text(title).dsFont(size: DS.Font.pageSubtitleSize)"),
           "scaled controls: stepper keeps native buttons while scaling its value label")
    expect(styles.contains("struct ScaledMenuPicker") && styles.contains("struct ScaledMenuButton") && styles.contains("struct ScaledChoiceChips") && styles.contains("struct ScaledDatePicker"),
           "scaled controls: menu picker, menu button, segmented-choice and date-picker replacements exist")
    expect(styles.contains("lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)") && styles.contains("fixedSize(horizontal: false, vertical: true)"),
           "scaled controls: menu values wrap rather than truncate at accessibility sizes")
    expect(styles.contains(".accessibilityValue(selectedTitle)") && styles.contains(".accessibilityAddTraits(option.value == selection ? .isSelected : [])"),
           "scaled controls: replacement controls expose value and selection to VoiceOver")

    expect(styles.contains("struct SettingsSwitch") && styles.contains("DS.Font.typeScale(dynamicTypeSize)") && styles.contains(".scaleEffect(scale, anchor: .center)"),
           "scaled controls: settings switches keep native interaction while their artwork follows the text scale")
    expect(styles.contains(".frame(width: 54 * scale, height: 24 * scale)"),
           "scaled controls: scaled switch layout reserves the enlarged artwork size")

    // Scanner self-tests on the exact shapes that shipped before relay8b.
    func flagged(_ line: String) -> Bool {
        scaledControlConstructor(line, "Picker") || scaledControlConstructor(line, "Stepper") || scaledControlConstructor(line, "Menu") || scaledControlConstructor(line, "DatePicker") || line.contains("pickerStyle(.segmented)")
    }
    expect(flagged(#"Picker("Language", selection: language) { Text("System").tag("system") }"#), "scaled controls: scanner self-test catches raw Picker")
    expect(flagged(#"Stepper("Target", value: target, in: 20...100)"#), "scaled controls: scanner self-test catches raw Stepper")
    expect(flagged(#"Menu("Prevent") { Button("1 hour") {} }"#), "scaled controls: scanner self-test catches raw Menu")
    expect(flagged(#"Picker("Style", selection: style) {}.pickerStyle(.segmented)"#), "scaled controls: scanner self-test catches segmented picker")
    expect(!flagged(#"ScaledMenuPicker(title: title, selection: selection, options: options)"#), "scaled controls: scanner self-test passes scaled menu picker")
    expect(!flagged(#"ScaledStepper(title: title, value: value, range: 1...5)"#), "scaled controls: scanner self-test passes scaled stepper")
    expect(flagged(#"DatePicker("Start", selection: start)"#), "scaled controls: scanner self-test catches raw DatePicker")
    expect(!flagged(#"ScaledDatePicker(title: title, selection: start)"#), "scaled controls: scanner self-test passes scaled date picker")
    expect(!flagged(#"item.menu = makeContextMenu()"#), "scaled controls: scanner self-test ignores AppKit context-menu factory names")

    guard let ring = try? String(contentsOf: root.appendingPathComponent("EnhancementsChargeRing.swift"), encoding: .utf8) else {
        expect(false, "scaled controls: EnhancementsChargeRing.swift is readable")
        return
    }
    expect(ring.contains(".dsFont(size: size * 0.24, weight: .bold, design: .rounded)") && ring.contains(".dsFont(style: .title3, weight: .semibold)"),
           "scaled controls: charge-ring percentage uses scaled type in hero and compact sizes")
    expect(ring.contains(".dsFont(style: .caption)") && ring.contains(".dsFont(style: .caption2)"),
           "scaled controls: charge-ring target caption uses scaled type in hero and compact sizes")
    expect(!ring.contains(".font(size > 100 ?") && !ring.contains(".font(size > 100 ? .caption"),
           "scaled controls: frozen semantic charge-ring fonts do not return")
}

/// True only for a SwiftUI constructor token at a token boundary. `makeContextMenu()`,
/// `ScaledMenuPicker()` and `DatePicker()` contain the same letters but are not raw SwiftUI
/// constructors of that control type.
func scaledControlConstructor(_ line: String, _ token: String) -> Bool {
    guard let regex = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_])"# + token + #"\("#) else { return false }
    return regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
}
