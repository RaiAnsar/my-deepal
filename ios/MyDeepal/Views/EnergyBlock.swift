import DeepalKit
import SwiftUI

/// Quiet inline freshness and sleep/power readout tucked directly under the navigation title.
struct StatusLine: View {
    let state: ServiceState

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            let stale = Format.isStale(state.updatedAt, now: context.date)
            HStack(spacing: 7) {
                Circle()
                    .fill(dotColor(stale: stale))
                    .frame(width: 7, height: 7)
                Text(text(now: context.date, stale: stale))
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(stale ? Theme.warn : Theme.muted)
            .padding(.horizontal, 2)
            .accessibilityElement(children: .combine)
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
        if state.powerOn == true { return updated + " · Car is on" }
        if let awake = state.awake { return updated + (awake ? " · Awake" : " · Sleeping") }
        return updated
    }
}

/// Left half of the 50/50 hero: EV battery, charging pace, fuel tank, and combined range.
struct EnergyPanel: View {
    let state: ServiceState
    let settings: ServiceSettings?

    var body: some View {
        let b = state.battery
        let batteryLow = !state.isPlugged && (b?.percent ?? 100) <= Double(settings?.lowBatteryPercent ?? 20)

        VStack(alignment: .leading, spacing: 10) {
            // Top section: Electric battery & live charging
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: state.isCharging ? "bolt.fill" : "bolt")
                        .font(.caption.weight(.semibold))
                    Text(state.isCharging ? "Charging" : "Electric")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(batteryLow ? Theme.warn : (state.isCharging ? Theme.charging : Theme.muted))

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(b?.percent.map { String(Int($0.rounded())) } ?? "–")
                        .font(.system(.largeTitle, weight: .bold))
                        .monospacedDigit()
                        .tracking(-0.8)
                    Text("%")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)

                LevelBar(
                    fraction: b?.percent.map { $0 / 100 },
                    color: batteryLow ? Theme.warn : (state.isCharging ? Theme.charging : Color.accentColor),
                    height: 7
                )

                if let km = b?.rangeKm {
                    Text("\(Format.km(km)) electric")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(batteryLow ? Theme.warn : Theme.muted)
                        .monospacedDigit()
                }

                if state.isCharging {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chargePaceLine(b))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.charging)
                            .monospacedDigit()
                        if let minutes = b?.minutesToFull {
                            TimelineView(.periodic(from: .now, by: 60)) { context in
                                Text("\(Format.duration(minutes: minutes)) · \(Format.fullAt(minutes: minutes, now: context.date))")
                                    .font(.caption)
                                    .foregroundStyle(Theme.muted)
                                    .monospacedDigit()
                            }
                        }
                    }
                    .padding(.top, 2)
                } else if state.isPlugged {
                    Text(Format.chargeStateWords(b))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.muted)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(batterySpoken)

            Spacer(minLength: 4)

            if let fuel = state.fuel, let percent = fuel.percent {
                fuelSection(fuel, percent)
            } else if let total = state.totalRangeKm {
                HairlineDivider()
                HStack(alignment: .firstTextBaseline) {
                    Text("Range")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                    Spacer(minLength: 4)
                    Text(Format.km(total))
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                }
            }
        }
        .card(padding: 14)
    }

    private func fuelSection(_ fuel: ServiceState.Fuel, _ percent: Double) -> some View {
        let low = percent <= Double(settings?.lowFuelPercent ?? 15)
        return VStack(alignment: .leading, spacing: 6) {
            HairlineDivider()
                .padding(.bottom, 2)

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "fuelpump.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(low ? Theme.warn : Theme.muted)
                Text("Fuel")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(low ? Theme.warn : Theme.muted)
                Spacer(minLength: 4)
                Text(Format.percent(percent))
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(low ? Theme.warn : Color.primary)
            }

            LevelBar(
                fraction: percent / 100,
                color: low ? Theme.warn : Color.primary.opacity(0.38),
                height: 5
            )

            VStack(alignment: .leading, spacing: 2) {
                if let km = fuel.rangeKm {
                    Text("\(Format.km(km)) fuel")
                        .font(.caption)
                        .foregroundStyle(low ? Theme.warn : Theme.muted)
                        .monospacedDigit()
                }
                if let total = state.totalRangeKm {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("Total")
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                        Spacer(minLength: 4)
                        Text(Format.km(total))
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                    }
                    .padding(.top, 2)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Fuel \(Int(percent.rounded())) percent"
                + (fuel.rangeKm.map { ", \(Int($0.rounded())) kilometres" } ?? "")
                + (state.totalRangeKm.map { ", \(Int($0.rounded())) kilometres total range" } ?? "")
        )
    }

    private func chargePaceLine(_ b: ServiceState.Battery?) -> String {
        let mode: String = switch b?.chargeState {
        case .chargingDC: "DC"
        case .chargingAC: "AC"
        default: "Charging"
        }
        if let amps = b?.currentA { return "\(mode) · \(Format.amps(amps))" }
        return Format.chargeStateWords(b)
    }

    private var batterySpoken: String {
        guard let b = state.battery, let percent = b.percent else { return "Battery unknown" }
        var text = "Battery \(Int(percent.rounded())) percent. \(Format.chargeStateWords(b))."
        if let km = b.rangeKm { text += " \(Int(km.rounded())) kilometres electric." }
        if state.isCharging {
            if let amps = b.currentA { text += " \(Format.amps(amps).replacingOccurrences(of: " A", with: " amps"))." }
            if let minutes = b.minutesToFull { text += " \(Format.spokenDuration(minutes: minutes)) to full." }
        }
        return text
    }
}
