import DeepalKit
import SwiftUI

/// One continuous vehicle surface. Tire alarms take priority over the preferred camera angle.
struct VehicleHero: View {
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @Bindable var model: CarModel
    let state: ServiceState
    let settings: ServiceSettings?
    let openEnergy: () -> Void
    let confirm: (Confirmation) -> Void
    @AppStorage("showTires") private var showTires = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var rangeSize: CGFloat = 46

    private var tireAlarm: Bool {
        guard let t = state.tires else { return false }
        return [t.frontLeft, t.frontRight, t.rearLeft, t.rearRight].contains {
            TireCorner.low($0, minBar: settings?.tireMinBar)
        }
    }

    private var tiresVisible: Bool { showTires || tireAlarm }
    private var stacked: Bool { theme == .milky || size >= .xxLarge }

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 0) {
                stage
                    .background {
                        LinearGradient(colors: theme == .studio ? [.clear, .clear] : [Theme.surface, theme.accent.opacity(theme == .milky ? 0.19 : 0.08)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                Button(action: openEnergy) {
                    EnergyPanel(state: state, settings: settings)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens energy history and electricity costs")
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .card(padding: 0, borderTint: tireAlarm ? Theme.alarm : nil)

            let conflict = state.openings?.windowsConflict == true && state.supports(.windows)
            if !state.openItems.isEmpty || conflict {
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.semibold))
                    let known = state.openItems.isEmpty ? nil : "Open: " + state.openItems.joined(separator: ", ")
                    let unknown = conflict ? "Window readings disagree. Check the car." : nil
                    Text([known, unknown].compactMap { $0 }.joined(separator: "\n"))
                        .font(.footnote.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.warn)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.surface, in: shape)
                .overlay {
                    shape.fill(Theme.warn.opacity(colorScheme == .dark ? 0.16 : 0.08))
                }
                .overlay {
                    shape.strokeBorder(Theme.warn.opacity(colorScheme == .dark ? 0.42 : 0.30), lineWidth: 0.8)
                }
                .accessibilityElement(children: .combine)
            }
            if !conflict && state.windowPositionUncertain && state.supports(.windows) {
                Label("Window position unavailable", systemImage: "questionmark.circle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
            }
        }
    }

    private var stage: some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            VStack(alignment: theme == .milky ? .center : .leading, spacing: 6) {
                if let range = state.totalRangeKm ?? state.battery?.rangeKm {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(range.rounded().formatted(.number.precision(.fractionLength(0))))
                            .font(.system(size: rangeSize * (theme == .milky ? 1.22 : 1), weight: .semibold, design: theme == .studio ? .default : .rounded))
                            .tracking(-1.3)
                            .monospacedDigit()
                        Text("km").font(.headline).foregroundStyle(Theme.muted)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.60)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Range " + Format.km(range))
                    Text(state.totalRangeKm == nil || (state.fuel?.rangeKm == nil && range == state.battery?.rangeKm)
                         ? "Electric range" : "Total range")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                        .padding(.top, -5)
                }
                if let locked = state.locked {
                    Label(locked ? "Locked" : "Unlocked", systemImage: locked ? "lock.fill" : "lock.open.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(locked ? Color.primary : Theme.warn)
                        .padding(.top, 6)
                }
                if tireAlarm {
                    Label("Low pressure", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.alarm)
                        .padding(.vertical, 6)
                } else {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showTires.toggle() }
                    } label: {
                        Label(showTires ? "Car view" : "Tires", systemImage: showTires ? "car.side" : "tirepressure")
                            .font(.footnote.weight(.semibold))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                    .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.leading, theme == .milky ? 0 : 18)
            .padding(.vertical, theme == .compact ? 5 : 12)
            .frame(maxWidth: .infinity, alignment: theme == .milky ? .center : .leading)
            .frame(width: stacked ? nil : (tiresVisible ? 154 : 134), alignment: .leading)

            if tiresVisible {
                CarStagePanel(model: model, state: state, minBar: settings?.tireMinBar, confirm: confirm)
                    .padding(.trailing, 14).padding(.vertical, 10)
                    .padding(.leading, stacked ? 14 : 0)
            } else {
                VehicleArtwork(openings: state.openings)
                    .frame(maxWidth: .infinity)
                    .padding(.leading, stacked ? 0 : -38)
                    .padding(.trailing, stacked ? 0 : -12)
                    .padding(.bottom, stacked ? 4 : 0)
            }
        }
    }
}

/// Transparent panels from the S05 asset set are aligned on the same 750 x 500 canvas.
struct VehicleArtwork: View {
    let openings: ServiceState.Openings?

    private var layers: [String] {
        var parts: [String] = []
        var outlines: [String] = []
        func door(_ side: String, _ open: Bool?, _ window: Bool?) {
            if window != true { parts.append((open == true ? "openDoor-" : "") + "windows" + side + "0") }
            parts.append(side + (open == true ? "1" : "0"))
            if open == true { outlines.append(side + "0-outline") }
        }
        let d = openings?.doors
        let w = openings?.windows
        door("RB", d?.rearRight, w?.rearRight)
        door("RF", d?.passenger, w?.frontRight)
        if openings?.trunk != true { parts.append("trunk0") }
        parts.append("car1")
        if openings?.trunk == true { parts.append("trunk1") }
        parts.append(openings?.hood == true ? "hood1" : "hood0")
        door("LB", d?.rearLeft, w?.rearLeft)
        door("LF", d?.driver, w?.frontLeft)
        return parts + outlines
    }

    var body: some View {
        ZStack {
            ForEach(layers, id: \.self) { part in
                Image("S05-" + part).resizable().scaledToFit()
            }
        }
        .aspectRatio(1.5, contentMode: .fit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Tire view: nose-up overhead S05 with natural 4-corner PSI and tactile roof lock control.
/// CarTop.png has nose pointing left; rotating +90° clockwise points the nose up (left tires on left, right on right).
struct CarStagePanel: View {
    @Bindable var model: CarModel
    let state: ServiceState
    let minBar: Double?
    let confirm: (Confirmation) -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var locked: Bool? { state.locked }

    var body: some View {
        TireDiagram(state: state, minBar: minBar)
            .overlay { lockBadge.offset(y: 10) }
    }

    private var lockBadge: some View {
        let busy = model.isBusy("lock")
        let unlocked = locked == false
        return Button {
            if unlocked {
                Task { await model.run(.lock(locked: true), key: "lock") }
            } else {
                confirm(Confirmation(
                    title: "Unlock the car?",
                    message: "The doors will unlock.",
                    actionTitle: "Unlock",
                    command: .lock(locked: false),
                    key: "lock"
                ))
            }
        } label: {
            ZStack {
                Circle()
                    .fill(unlocked ? Color(red: 0.84, green: 0.36, blue: 0.05) : Color(red: 0.09, green: 0.11, blue: 0.15))
                Circle()
                    .strokeBorder(
                        .white.opacity(unlocked ? 0.92 : (colorScheme == .dark ? 0.34 : 0.85)),
                        lineWidth: 1.6
                    )
                if busy {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: unlocked ? "lock.open.fill" : (locked == true ? "lock.fill" : "questionmark"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 44, height: 44)
            .shadow(color: .black.opacity(0.32), radius: 7, y: 3)
        }
        .buttonStyle(PressableStyle())
        .disabled(busy || locked == nil || !state.supports(.lock))
        .accessibilityLabel(locked == true ? "Locked" : (unlocked ? "Unlocked" : "Lock state unknown"))
        .accessibilityHint(unlocked ? "Locks the car" : "Unlocks the car")
    }
}

struct TireDiagram: View {
    let state: ServiceState
    let minBar: Double?
    @Environment(\.colorScheme) private var colorScheme

    private let carLength: CGFloat = 160
    private let carBeam: CGFloat = 76

    var body: some View {
        ZStack {
            Image("CarTop")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: carLength, height: carBeam)
                .rotationEffect(.degrees(90))
                .frame(width: carBeam, height: carLength)
                .shadow(
                    color: .black.opacity(colorScheme == .dark ? 0.55 : 0.16),
                    radius: colorScheme == .dark ? 12 : 8,
                    y: 4
                )
                .accessibilityHidden(true)

            if let t = state.tires {
                VStack {
                    HStack(alignment: .top, spacing: 0) {
                        TireCorner(name: "Front left", tire: t.frontLeft, minBar: minBar, alignment: .leading)
                        Spacer(minLength: 0)
                        TireCorner(name: "Front right", tire: t.frontRight, minBar: minBar, alignment: .trailing)
                    }
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom, spacing: 0) {
                        TireCorner(name: "Rear left", tire: t.rearLeft, minBar: minBar, alignment: .leading)
                        Spacer(minLength: 0)
                        TireCorner(name: "Rear right", tire: t.rearRight, minBar: minBar, alignment: .trailing)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, minHeight: carLength + 10)
    }
}

struct TireCorner: View {
    let name: String
    let tire: ServiceState.Tires.Tire?
    let minBar: Double?
    let alignment: HorizontalAlignment

    private var alarm: Bool { Self.low(tire, minBar: minBar) }

    static func low(_ tire: ServiceState.Tires.Tire?, minBar: Double?) -> Bool {
        if tire?.alarm == true { return true }
        if let bar = tire?.bar, let minBar {
            return Format.psiValue(bar: bar) < Format.psiValue(bar: minBar)
        }
        return false
    }

    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(tire?.bar.map { "\(Format.psiValue(bar: $0))" } ?? "–")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
            HStack(spacing: 2) {
                if alarm && alignment == .leading {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2.bold())
                }
                Text("psi")
                    .font(.caption2.weight(alarm ? .semibold : .medium))
                    .foregroundStyle(alarm ? Theme.alarm : Theme.muted)
                if alarm && alignment == .trailing {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2.bold())
                }
            }
        }
        .foregroundStyle(alarm ? Theme.alarm : Color.primary)
        .padding(.horizontal, alarm ? 5 : 1)
        .padding(.vertical, alarm ? 3 : 0)
        .background {
            if alarm {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.alarm.opacity(0.13))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.alarm.opacity(0.32), lineWidth: 0.7)
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) tire")
        .accessibilityValue(tire?.bar.map { "\(Format.psi(bar: $0))\(alarm ? ", low" : "")" } ?? "unknown")
    }
}
