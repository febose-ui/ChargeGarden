import SwiftUI
import AppKit

/// The hero's colour field: a diagonal wash of the state colour with a soft glow behind the ring.

struct HeroBackdrop: View {
    var hue: Color
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .fill(LinearGradient(colors: [hue.opacity(dark ? SurfaceTint.heroDark : SurfaceTint.heroLight), Hue.deep(hue).opacity(dark ? SurfaceTint.heroDeepDark : SurfaceTint.heroDeepLight), .clear],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .fill(RadialGradient(colors: [hue.opacity(dark ? SurfaceTint.heroGlowDark : SurfaceTint.heroGlowLight), hue.opacity(0)], center: .center, startRadius: 4, endRadius: 150))
                .frame(width: 300, height: 300)
                .offset(x: -70, y: -90)
                .blur(radius: 6)
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Small-caps label over a group of controls; VoiceOver reads the plain title. Its grey is
/// chosen against the surface it sits on (the card's tint, or the window) to reach 4.5:1.

struct HeroSectionLabel: View {
    var title: String
    var onWindow = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    var body: some View {
        let dark = colorScheme == .dark
        let background = onWindow ? Contrast.window(dark: dark) : Contrast.cardBackground(hue: cardHue, dark: dark)
        Text(title.uppercased()).dsFont(size: DS.Font.sectionLabelSize, weight: .semibold).kerning(0.6)
            .foregroundStyle(Contrast.muted(on: background, dark: dark).color)
            .accessibilityLabel(title).accessibilityAddTraits(.isHeader)
    }
}
/// The hero's headline numbers. Every value comes from the same readouts the menu bar uses, so
/// an unknown value is a dash, never a zero, and a retained time estimate is not shown as live.

struct DashboardStats: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        let battery = model.battery
        let sailing = model.activeSailingBand.map { Int($0.lowerBound) }
        let timeFreshness = model.systemTimeEstimateReadout().freshness
        let calculatedTime = model.measuredTimeEstimate()
        let pluggedIn = battery.available && battery.sourceKnown && battery.plugged
        let estimateUsable: Bool = {
            switch timeFreshness {
            case .live, .lastKnown: return true
            case .waiting, .unavailable: return false
            }
        }()
        let shownTime = estimateUsable ? calculatedTime : nil
        let timeValue = shownTime.map { BatteryTimeCalculationCopy.compactDurationText($0) } ?? (pluggedIn ? AppText.WidgetCharge.onPower : "—")
        let calculatedTimeDetail: String? = calculatedTime.map { estimate in
            let direction: String
            switch estimate.kind {
            case .chargingToLimit: direction = AppText.WidgetCharge.toLimit(model.currentLimit)
            case .runtimeIfUnplugged: direction = AppText.WidgetCharge.ifUnplugged
            case .runtimeOnBattery: direction = pluggedIn ? AppText.Snapshots.pluggedOnBattery : AppText.Insights.onBattery
            }
            var detail = estimate.lowConfidence ? direction + " · " + AppText.WidgetCharge.roughEstimate : direction
            if case .lastKnown(_, let attemptFailed) = timeFreshness {
                detail += " · " + (attemptFailed ? AppText.WidgetCharge.lastKnownFailed : AppText.WidgetCharge.lastKnown)
            }
            return detail
        }
        let timeDetail: String? = estimateUsable ? (calculatedTimeDetail ?? (pluggedIn ? AppText.WidgetCharge.noTimeEstimate : nil)) : (pluggedIn ? AppText.WidgetCharge.noTimeEstimate : nil)
        let health = model.metric("health")
        let mac = model.metric("system")
        let adapter = model.metric("adapterPower")
        let heat = model.care?.heatEnabled == true ? AppText.WidgetCharge.heatLimit(model.temperatureText(model.care?.maxTemperature)) : nil
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.minimumTileWidth(for: dynamicTypeSize)), spacing: DS.Space.s)], spacing: DS.Space.s) {
            StatTile(label: AppText.WidgetCharge.limit, value: DisplayFormat.percent(Double(model.currentLimit)),
                     detail: model.limitEnforcement == .notEnforced ? AppText.WidgetCharge.notEnforced : model.limitEnforcement == .unsupported || model.batteryHardwareMissing ? AppText.FeatureDirectory.unavailableOnThisMac : sailing.map { AppText.WidgetCharge.sailsFrom($0) } ?? AppText.WidgetCharge.chargingStopsHere,
                     symbol: "battery.75percent", color: Hue.charge)
            StatTile(label: AppText.WidgetCharge.time, value: timeValue, detail: timeDetail, symbol: "clock.fill", color: Hue.time)
            StatTile(label: AppText.WidgetCharge.health, value: health, detail: battery.cycleCountReported ? AppText.WidgetCharge.cyclesDetail(battery.cycles) : nil, symbol: "heart.fill", color: Hue.health)
            StatTile(label: AppText.WidgetCharge.temperature, value: model.metric("temperature"), detail: heat, symbol: "thermometer.medium", color: Hue.heat)
            StatTile(label: AppText.WidgetCharge.macPower, value: mac, detail: adapter == "—" ? nil : AppText.WidgetCharge.adapterDetail(adapter), symbol: "bolt.fill", color: Hue.power)
        }
    }

    /// Adaptive tiles use the width the window really has: five across only when the row is
    /// wide enough, three or four at the supported minimum, and two at accessibility sizes.
    /// Fixed-count columns looked calm in English but truncated Portuguese details at 920 pt.
    static func minimumTileWidth(for size: DynamicTypeSize) -> CGFloat { size.isAccessibilitySize ? 220 : 150 }
}

extension BatteryModel {
    /// Presentation-only health rows from the last successful snapshot. A later failed refresh
    /// keeps those values and changes only the note to "Last known"; a valid level-only sample
    /// leaves each missing health field unavailable instead of showing its 0/"Unknown" default.
    var healthReadout: BatteryHealthReadout {
        BatteryHealthReadout(snapshot: battery, lastFullCharge: metric("lastFull"),
                             lastKnown: battery.available && readoutAttemptFailed)
    }
}
