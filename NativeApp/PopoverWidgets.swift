import SwiftUI
import AppKit

/// The shared readout-freshness line. The model invalidates visible SwiftUI through
/// readoutRevision whenever a read finishes or is announced as pending, and while it is pending
/// both this line and the menu tooltip describe the same "refreshing now" state.
struct BatteryReadoutLine: View {
    @ObservedObject var model: BatteryModel
    var body: some View {
        let now = model.now()
        let status = model.readoutStatus(now: now)
        let refreshing = model.readoutRefreshing
        let failed = model.readoutAttemptFailed
        let needsRetry = model.readoutNeedsRetry(now: now)
        let line = model.readoutLine(now: now)
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: failed ? BatteryReadoutStatus.unavailable.symbol : status.symbol)
                .dsFont(size: DS.Font.caption2Size)
                .readableForeground(failed ? .red : color(status))
                .accessibilityHidden(true)
            Text(line)
                .dsFont(size: DS.Font.caption2Size)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(line)
            Spacer(minLength: 4)
            if needsRetry {
                Button {
                    _ = model.requestBatteryRetry()
                } label: {
                    Text(BatteryReadoutCopy.buttonTitle(refreshing: refreshing))
                }
                .controlSize(.small)
                .fixedSize()
                .disabled(refreshing)
                .help(BatteryReadoutCopy.accessibilityHint(refreshing: refreshing))
                .accessibilityLabel(BatteryReadoutCopy.accessibilityLabel(refreshing: refreshing))
                .accessibilityHint(BatteryReadoutCopy.accessibilityHint(refreshing: refreshing))
                .accessibilityValue(refreshing ? AppText.Popover.readInProgress : failed ? AppText.Popover.latestRefreshFailed : status.title)
            }
        }
    }
    private func color(_ status: BatteryReadoutStatus) -> Color? {
        switch status {
        case .current: return nil
        case .delayed: return .orange
        case .unavailable: return .red
        }
    }
}

/// Plain-words description of what ChargeGarden is doing right now.
struct StatusWidget: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
    @Environment(\.cardDensity) private var density
    var body: some View {
        if density == .compact { compactBody } else { regularBody }
    }
    /// The popover header already names the state, so the compact card leads with the reason.
    private var compactBody: some View {
        let status = model.statusReadout
        let symbols = StatusIcon.symbol(for: model.liveState, powerSource: model.powerSourceReadout)
        return HStack(alignment: .top, spacing: DS.Space.m) {
            SymbolTile(symbol: symbols.base, size: 24, color: model.stateHue)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(status.title).dsFont(size: DS.Font.compactCardTitleSize, weight: .semibold)
                Text(status.explanation).dsFont(size: DS.Font.captionSize).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(hue: model.stateHue)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(AppText.Popover.statusAccessibility(title: status.title, explanation: status.explanation))
    }
    @ViewBuilder private var regularBody: some View {
        let state = model.liveState
        let powerSource = model.powerSourceReadout
        let status = model.statusReadout
        let symbols = StatusIcon.symbol(for: state, powerSource: powerSource)
        let activePulse = model.uiVisible && !reduce && !powerSource.isNeutral && (state == .charging || model.care?.topUp == true || model.calibrationActive)
        CareCard(title: AppText.Popover.status, symbol: "leaf") {
            HStack(alignment: .top, spacing: DS.Space.m) {
                ZStack(alignment: .bottomTrailing) {
                    ZStack {
                        if activePulse && !ProcessInfo.processInfo.isLowPowerModeEnabled {
                            TimelineView(.animation(minimumInterval: 1 / 12, paused: !activePulse)) { timeline in
                                let t = timeline.date.timeIntervalSinceReferenceDate
                                let wave = (t * 0.7).truncatingRemainder(dividingBy: 1)
                                Circle()
                                    .stroke(model.accentColor.opacity((1 - wave) * 0.55), lineWidth: 1.5)
                                    .frame(width: 30 + CGFloat(wave) * 14, height: 30 + CGFloat(wave) * 14)
                            }
                            Circle()
                                .fill(model.accentColor.opacity(0.14))
                                .frame(width: 32, height: 32)
                        }
                        Image(systemName: symbols.base)
                            .dsFont(style: .title)
                            .readableForeground(model.accentColor)
                            .symbolEffect(.pulse, options: .repeating, isActive: activePulse)
                    }
                    if let badge = StatusIcon.badge(heat: model.care?.heatHeld == true, topUp: model.care?.topUp == true, calibrating: model.calibrationActive, freshness: model.readoutStatus(), attemptFailed: model.readoutAttemptFailed, hasSample: model.battery.available) ?? symbols.badge {
                        Image(systemName: badge).dsFont(style: .caption, weight: .bold).padding(DS.Inset.badgeCompact).background(Circle().fill(.background))
                    }
                }.frame(width: 36)
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(status.title).dsFont(style: .headline)
                    Text(status.explanation).dsFont(style: .caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(AppText.Popover.statusAccessibility(title: status.title, explanation: status.explanation))
    }
}
