import DeepalKit
import SwiftUI

/// Quiet inline freshness and sleep/power readout tucked directly under the navigation title.
struct StatusLine: View {
    let state: ServiceState
    let openEnergy: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            let stale = Format.isStale(state.updatedAt, now: context.date)
            let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 6))
            layout {
                HStack(spacing: 7) {
                    Circle()
                        .fill(dotColor(stale: stale))
                        .frame(width: 7, height: 7)
                    Text(text(now: context.date, stale: stale))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                if let km = state.odometerKm {
                    Button(action: openEnergy) {
                        HStack(spacing: 5) {
                            Text("ODO").font(.caption2.weight(.bold))
                            Text(km.formatted(.number.precision(.fractionLength(0...1))) + " km")
                        }
                            .monospacedDigit()
                            .foregroundStyle(Theme.muted)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Odometer, " + Format.km(km))
                    .accessibilityHint("Opens distance and energy history")
                }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(stale ? Theme.warn : Theme.muted)
            .padding(.horizontal, 2)
            .padding(.vertical, size >= .xxLarge ? 0 : -7)
        }
    }

    private func dotColor(stale: Bool) -> Color {
        if stale { return Theme.warn }
        if state.isCharging { return Theme.charging }
        if state.powerOn == true || state.awake == true { return Color.accentColor }
        return Theme.muted.opacity(0.55)
    }

    private func text(now: Date, stale: Bool) -> String {
        let updated = Format.updatedAgo(state.updatedAt, now: now).capitalizedFirst
        if stale { return updated + " · May be out of date" }
        if let power = state.powerOn { return updated + (power ? " · Power on" : " · Power off") }
        if let awake = state.awake { return updated + (awake ? " · Connected" : " · Sleeping") }
        return updated
    }
}

/// Battery and petrol always have separate gauges and units.
struct EnergyPanel: View {
    let state: ServiceState
    let settings: ServiceSettings?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let b = state.battery
        let low = !state.isPlugged && (b?.percent ?? 100) <= Double(settings?.lowBatteryPercent ?? 20)
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 22))
        VStack(spacing: 14) {
            layout {
                gauge("Electric", symbol: "bolt.fill", percent: b?.percent, km: b?.rangeKm,
                      tint: low ? Theme.warn : (state.isCharging ? Theme.charging : .accentColor))
                if let fuel = state.fuel, fuel.percent != nil || fuel.rangeKm != nil {
                    let lowFuel = (fuel.percent ?? 100) <= Double(settings?.lowFuelPercent ?? 15)
                    gauge("Fuel", symbol: "fuelpump.fill", percent: fuel.percent, km: fuel.rangeKm,
                          tint: lowFuel ? Theme.warn : Theme.muted)
                }
            }
            if state.isPlugged {
                HairlineDivider()
                if state.isCharging {
                    layout {
                        Label(pace, systemImage: "bolt.circle.fill")
                            .foregroundStyle(Theme.charging)
                        if let minutes = b?.minutesToFull {
                            let at = Format.fullAt(minutes: minutes, now: state.updatedDate ?? .now)
                            Text("\(Format.duration(minutes: minutes)) · \(at)")
                                .foregroundStyle(Theme.muted)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .accessibilityLabel("\(Format.spokenDuration(minutes: minutes)) to full, at \(at)")
                        }
                    }
                } else {
                    Label(Format.chargeStateWords(b), systemImage: "powerplug.fill")
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.footnote.weight(.medium))
        .monospacedDigit()
        .padding(16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var pace: String {
        let mode = state.battery?.chargeState == .chargingDC ? " DC" : (state.battery?.chargeState == .chargingAC ? " AC" : "")
        let current = state.battery?.currentA.map { " · " + Format.amps($0) } ?? ""
        return "Charging\(mode)" + current
    }

    private func gauge(_ title: String, symbol: String, percent: Double?, km: Double?, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(title).foregroundStyle(Theme.muted)
            }
            .font(.caption.weight(.semibold))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(percent.map(Format.percent) ?? "–")
                    .font(.system(.title2, design: .rounded, weight: .semibold))
                Spacer(minLength: 0)
                if let km {
                    Text(Format.km(km)).foregroundStyle(Theme.muted)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            LevelBar(fraction: percent.map { $0 / 100 }, color: tint, height: 6)
        }
        .frame(maxWidth: .infinity)
    }
}
