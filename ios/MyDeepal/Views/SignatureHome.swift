import SwiftUI
import DeepalKit

/// Malik Zaka's Signature layout, using the same age-filtered report as Compact.
struct SignatureHome: View {
    let model: CarModel
    let state: ServiceState
    let now: Date
    let openEnergy: () -> Void
    let openCharging: () -> Void
    let confirm: (Confirmation) -> Void
    @AppStorage("showTires") private var showTires = false
    @Environment(\.dynamicTypeSize) private var size
    private let accent = DashboardTheme.signature.accent
    private var low: Bool {
        guard let tires = state.tires else { return false }
        return [tires.frontLeft, tires.frontRight, tires.rearLeft, tires.rearRight]
            .contains { TireCorner.low($0, minBar: model.settings?.tireMinBar) }
    }

    var body: some View {
        VStack(spacing: 14) {
            let km = model.batteryOnly ? state.battery?.rangeKm : state.totalRangeKm ?? state.battery?.rangeKm
            let saved = state.horizonSaved(at: now) || model.loadError != nil
            let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                VStack(alignment: .leading, spacing: 0) {
                    Text(km.map(Format.km) ?? "— km")
                        .font(.largeTitle.bold()).monospacedDigit().minimumScaleFactor(0.7)
                        .accessibilityLabel(km.map(Format.km) ?? "Unavailable")
                    Text(model.batteryOnly || state.totalRangeKm == nil ? "Electric range" : "Total range")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }.accessibilityElement(children: .combine)
                if size < .xxLarge { Spacer(minLength: 4) }
                Text(Format.updatedAgo(state.updatedAt, now: now) + (saved ? " · Last report" : ""))
                    .font(.footnote).foregroundStyle(saved ? Theme.warn : Theme.muted)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if showTires || low {
                CarStagePanel(model: model, state: state, minBar: model.settings?.tireMinBar, confirm: confirm)
                if low { Label("Low tire pressure", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warn) }
                else { Button("Show car") { showTires = false }.frame(minHeight: 44) }
            } else {
                Button { showTires = true } label: {
                    Color.clear.aspectRatio(2.02, contentMode: .fit)
                        .overlay { VehicleArtwork(openings: state.openings).scaleEffect(1.58) }
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "tirepressure").frame(width: 44, height: 44)
                                .background(.regularMaterial, in: Circle())
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Show tire pressures")
            }
            HStack {
                Label(state.locked.map { $0 ? "Locked" : "Unlocked" } ?? "Lock unknown",
                      systemImage: state.locked.map { $0 ? "lock.fill" : "lock.open.fill" } ?? "questionmark.circle")
                    .foregroundStyle(state.locked == false ? Theme.warn : Theme.muted)
                Spacer()
                if let km = state.odometerKm { Text(Format.km(km) + " ODO").foregroundStyle(Theme.muted) }
            }.font(.footnote.weight(.semibold))
            AccessNotices(state: state)
            WarningsCard(state: state)
            if let b = state.battery {
                Button(action: openCharging) {
                    level(state.isCharging ? (saved ? "Last charging" : "Charging") : "Electric",
                          icon: state.isPlugged ? "powerplug.fill" : "bolt.fill", value: b.percent, km: b.rangeKm,
                          note: !saved && state.showsChargeFlow(at: now) ? b.minutesToFull.map { Format.duration(minutes: $0) + " to full" } : nil)
                }.buttonStyle(.plain).accessibilityHint("Open charging settings")
            }
            if !model.batteryOnly, let f = state.fuel, f.percent != nil || f.rangeKm != nil {
                Button(action: openEnergy) { level("Fuel", icon: "fuelpump.fill", value: f.percent, km: f.rangeKm) }.buttonStyle(.plain)
            }
            if let drive = model.energy.visits.first(where: { $0.kind == .drive && ($0.distance ?? 0) > 0 }) {
                Button(action: openEnergy) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(drive.gap != nil ? "Recovered distance" : "Last drive").font(.title3.bold())
                            Spacer()
                            Text("See all  ↗").font(.subheadline).foregroundStyle(accent)
                        }
                        Text(drive.start.formatted(date: .abbreviated, time: .shortened) + (drive.partial ? " · Partial" : ""))
                            .font(.footnote).foregroundStyle(Theme.muted)
                        let metrics = size >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .top))
                        metrics {
                            metric("Distance", drive.distance.map(Format.km))
                            metric("Battery used", drive.hasMeasurement ? model.energy.log.amount(drive.points) : nil)
                            if !model.batteryOnly { metric("Est. fuel", drive.fuelPoints.map(model.energy.log.fuelAmount)) }
                        }
                    }.padding(16).background(accent.opacity(0.105), in: .rect(cornerRadius: 18))
                }.buttonStyle(.plain)
            }
        }
    }

    private func metric(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(Theme.muted)
            Text(value ?? "—").font(.headline).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func level(_ label: String, icon: String, value: Double?, km: Double?, note: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text(label); if let note { Text(note).font(.caption).foregroundStyle(Theme.muted) } }
                if let value { ProgressView(value: min(100, max(0, value)), total: 100).tint(accent) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                if let value { Text(Format.percent(value)).font(.title3.bold()) }
                if let km { Text(Format.km(km)).font(.caption).foregroundStyle(Theme.muted) }
            }.monospacedDigit()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
        }.frame(minHeight: 52).contentShape(Rectangle())
    }
}
