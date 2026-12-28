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
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                if let km = state.odometerKm {
                    let distance = km.formatted(.number.precision(.fractionLength(0...1))) + " km"
                    Button(action: openEnergy) {
                        HStack(spacing: 5) {
                            if !size.isAccessibilitySize {
                                Text("ODO").font(.caption2.weight(.bold))
                            }
                            Text((size.isAccessibilitySize ? "Odometer " : "") + distance)
                            Image(systemName: "chevron.forward").font(.caption2.bold())
                        }
                            .monospacedDigit()
                            .lineLimit(size.isAccessibilitySize ? nil : 1)
                            .multilineTextAlignment(.leading)
                            .layoutPriority(size >= .xxLarge ? 0 : 1)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Odometer, " + distance)
                    .accessibilityHint("Opens distance and energy history")
                }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(stale ? Theme.warn : Theme.muted)
            .padding(.horizontal, 2)
            .padding(.vertical, state.odometerKm == nil ? 5 : 0)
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
    let batteryOnly: Bool
    let saved: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { clock in
            panel(flow: !saved && !reduceMotion && phase == .active && state.showsChargeFlow(at: clock.date))
        }
    }

    private func panel(flow: Bool) -> some View {
        let b = state.battery
        let low = !state.isPlugged && (b?.percent ?? 100) <= Double(settings?.lowBatteryPercent ?? 20)
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 16))
        return VStack(spacing: 14) {
            layout {
                gauge(batteryOnly ? "Battery" : "Electric", symbol: "bolt.fill", percent: b?.percent, km: b?.rangeKm,
                      tint: low ? Theme.warn : (state.isCharging ? Theme.charging : .accentColor), flow: flow)
                if !batteryOnly, let fuel = state.fuel, fuel.percent != nil || fuel.rangeKm != nil {
                    let lowFuel = (fuel.percent ?? 100) <= Double(settings?.lowFuelPercent ?? 15)
                    gauge("Fuel", symbol: "fuelpump.fill", percent: fuel.percent, km: fuel.rangeKm,
                          tint: lowFuel ? Theme.warn : Theme.muted)
                }
            }
            if state.isPlugged {
                HairlineDivider()
                if state.isCharging {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 0) {
                            chargingDetails(horizontal: true)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            chargingDetails(horizontal: false)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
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

    @ViewBuilder private func chargingDetails(horizontal: Bool) -> some View {
        Label(pace, systemImage: "bolt.circle.fill")
            .foregroundStyle(Theme.charging)
        if let minutes = state.battery?.minutesToFull {
            if horizontal { Spacer(minLength: 12) }
            let at = Format.fullAt(minutes: minutes, now: state.updatedDate ?? .now)
            Text("\(Format.duration(minutes: minutes)) · \(at)")
                .foregroundStyle(Theme.muted)
                .accessibilityLabel("\(Format.spokenDuration(minutes: minutes)) to full, at \(at)")
        }
    }

    private var pace: String {
        let mode = state.battery?.chargeState == .chargingDC ? " DC" : (state.battery?.chargeState == .chargingAC ? " AC" : "")
        let current = state.battery?.currentA.map { " · " + Format.amps($0) } ?? ""
        return "Charging\(mode)" + current
    }

    private func gauge(_ title: String, symbol: String, percent: Double?, km: Double?, tint: Color, flow: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(title).foregroundStyle(Theme.muted)
            }
            .font(.caption.weight(.semibold))
            let readings = size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 4))
            readings {
                Text(percent.map(Format.percent) ?? "–")
                    .font(.system(.title2, design: .rounded, weight: .semibold))
                if !size.isAccessibilitySize { Spacer(minLength: 0) }
                if let km {
                    Text(Format.km(km)).foregroundStyle(Theme.muted)
                }
            }
            .lineLimit(size.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(size.isAccessibilitySize ? 1 : 0.75)
            LevelBar(fraction: percent.map { $0 / 100 }, color: tint, height: flow ? 9 : 6, flowing: flow)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The summary tiles navigate to controls or history. No tap on a gauge sends a command.
struct HorizonSummary: View {
    @Bindable var model: CarModel
    let state: ServiceState
    let now: Date
    let openEnergy: () -> Void
    let openCharging: () -> Void
    let openClimate: () -> Void
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    private var accent: Color { scheme == .dark ? Color(red: 0.23, green: 0.88, blue: 0.68) : Color(red: 0, green: 0.47, blue: 0.35) }
    private var battery: ServiceState.Battery? { state.battery }
    private var fuel: ServiceState.Fuel? { model.batteryOnly ? nil : state.fuel }
    private var saved: Bool { model.loadError != nil || state.horizonSaved(at: now) }
    private var wideText: Bool { size >= .xxLarge }
    private var low: Bool { !state.isPlugged && (battery?.percent ?? 100) <= Double(model.settings?.lowBatteryPercent ?? 20) }
    private var lowFuel: Bool { (fuel?.percent ?? 100) <= Double(model.settings?.lowFuelPercent ?? 15) }

    var body: some View {
        let layout = wideText ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if state.hasClimatePanel {
                Button(action: openClimate) { temperature }.accessibilityHint("Opens climate controls")
            } else { temperature }
            Button(action: openEnergy) { energy }.accessibilityHint("Opens energy history and costs")
        }
        .buttonStyle(PressableStyle())
        if battery != nil {
            Button(action: openCharging) { charge }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Opens charging settings")
        }
        Button(action: openEnergy) {
            layout {
                metric("Odometer", "road.lanes", state.odometerKm.map {
                    $0.formatted(.number.precision(.fractionLength(0...1))) + " km"
                })
                if let humidity = state.climate?.humidityPercent, (0...100).contains(humidity) {
                    metric("Humidity", "drop", Format.percent(humidity))
                } else {
                    metric("Outside", "thermometer.medium", state.climate?.outsideC.map { Format.degrees($0) + "C" })
                }
                if let limit = battery?.limitPercent {
                    metric("Charge limit", "bolt.circle", "\(limit)%")
                } else {
                    let t = state.tires
                    let minimum = [t?.frontLeft, t?.frontRight, t?.rearLeft, t?.rearRight].compactMap { $0?.bar }.min()
                    metric("Lowest tire", "tirepressure", minimum.map(Format.psi))
                }
            }
            .padding(.vertical, 11).padding(.horizontal, 10).horizonTile()
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint("Opens distance and energy history")
    }

    private var temperature: some View {
        let cabin = state.climate?.insideC.map { Format.degrees($0) + "C" } ?? "—"
        return VStack(alignment: .leading, spacing: 3) {
            Text("Temperature").font(.subheadline.bold())
            Text("Inside").font(.caption).foregroundStyle(.secondary).padding(.top, 6)
            Text(cabin).font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
            Spacer(minLength: 30)
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .padding(14)
        .background(alignment: .bottomTrailing) {
            if state.hasClimatePanel {
                Circle().fill(.primary.opacity(0.08))
                    .overlay { Circle().strokeBorder(.primary.opacity(0.08)) }
                    .overlay { Image(systemName: "power").font(.title2.weight(.medium)).offset(x: -5, y: -6) }
                    .frame(width: 106, height: 106).offset(x: 22, y: 22)
                    .accessibilityHidden(true)
            }
        }
        .horizonTile()
    }

    private var energy: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Energy").font(.subheadline.bold())
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.caption.bold()).foregroundStyle(accent)
            }
            if wideText {
                Label("Battery " + (battery?.percent.map(Format.percent) ?? "—") + " · " + (battery?.rangeKm.map(Format.km) ?? "—"), systemImage: "bolt.fill")
                if let fuel {
                    Label("Fuel " + (fuel.percent.map(Format.percent) ?? "—") + " · " + (fuel.rangeKm.map(Format.km) ?? "—"), systemImage: "fuelpump.fill")
                }
            } else {
                distance("bolt.fill", battery?.rangeKm, low ? Theme.warn : accent)
                if let fuel { distance("fuelpump.fill", fuel.rangeKm, lowFuel ? Theme.warn : accent) }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .padding(14)
        .background(alignment: .bottomTrailing) {
            if !wideText {
                ZStack {
                    ring(battery?.percent, color: low ? Theme.warn : accent, size: 106)
                    if let fuel { ring(fuel.percent, color: lowFuel ? Theme.warn : accent.opacity(0.75), size: 86) }
                    VStack(spacing: 1) {
                        Text(battery?.percent.map(Format.percent) ?? "—").font(.system(size: 18, weight: .bold, design: .rounded))
                        if let fuel {
                            HStack(spacing: 3) {
                                Image(systemName: "fuelpump.fill")
                                Text(fuel.percent.map(Format.percent) ?? "—")
                            }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        }
                    }.offset(x: -2, y: -1)
                }
                .offset(x: 12, y: 15)
            }
        }
        .horizonTile()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Energy")
        .accessibilityValue(["Battery", battery?.percent.map(Format.percent), battery?.rangeKm.map(Format.km),
                             fuel == nil ? nil : "Fuel", fuel?.percent.map(Format.percent), fuel?.rangeKm.map(Format.km)]
            .compactMap { $0 }.joined(separator: ", "))
    }

    private func distance(_ symbol: String, _ value: Double?, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).frame(width: 11).foregroundStyle(color)
            Text(value.map(Format.km) ?? "—").lineLimit(1).minimumScaleFactor(0.8)
        }.font(.caption.weight(.medium))
    }

    private func ring(_ value: Double?, color: Color, size: CGFloat) -> some View {
        let fraction = min(1, max(0, (value ?? 0) / 100))
        return ZStack {
            Circle().stroke(.primary.opacity(0.08), lineWidth: 7)
            if fraction > 0 {
                Circle().trim(from: 0, to: fraction)
                    .stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(110))
                    .shadow(color: color.opacity(0.32), radius: 4)
            }
        }
        .frame(width: size, height: size)
    }

    private var charge: some View {
        let active = !saved && state.showsChargeFlow(at: now)
        let text = state.isCharging ? Format.chargeStateWords(battery) : "Charging"
        let details = saved ? "Charging settings" : state.isCharging ? [
            battery?.currentA.map(Format.amps),
            battery?.minutesToFull.map { Format.duration(minutes: $0) + " to full" },
            battery?.minutesToFull.flatMap { minutes in state.updatedDate.map { Format.fullAt(minutes: minutes, now: $0) } }
        ].compactMap { $0 }.joined(separator: " · ") : Format.chargeStateWords(battery)
        return HStack(spacing: 12) {
            if !wideText {
                Image(systemName: "bolt.car").font(.title2.weight(.medium)).foregroundStyle(accent)
                    .frame(width: 46, height: 46).background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text((saved ? "Last report · " : "") + text).font(.subheadline.bold())
                Text(details.isEmpty ? "Charging settings" : details).font(.caption).foregroundStyle(.secondary)
                if active {
                    LevelBar(fraction: battery?.percent.map { $0 / 100 }, color: accent, height: 4,
                             flowing: !reduceMotion && phase == .active)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .horizonTile()
    }

    private func metric(_ label: String, _ icon: String, _ value: String?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.subheadline).foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(value ?? "—").font(.footnote.bold())
                Text(label).font(.caption2).foregroundStyle(.secondary)
            }
            .lineLimit(wideText ? nil : 1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: wideText ? .leading : .center)
        .accessibilityElement(children: .combine)
    }
}

extension ServiceState {
    func horizonSaved(at now: Date) -> Bool {
        guard session == .ok, let updatedDate, updatedDate <= now else { return true }
        return Format.isStale(updatedAt, now: now)
    }
}

private extension View {
    func horizonTile() -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return self.background(.primary.opacity(0.078), in: shape)
            .clipShape(shape).overlay { shape.strokeBorder(.primary.opacity(0.1)) }
            .contentShape(shape)
    }
}
