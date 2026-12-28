import DeepalKit
import SwiftUI

/// One continuous vehicle surface. Tire alarms take priority over the preferred camera angle.
struct VehicleHero: View {
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @Bindable var model: CarModel
    let state: ServiceState
    let settings: ServiceSettings?
    let openEnergy: () -> Void
    let openCharging: () -> Void
    let confirm: (Confirmation) -> Void
    @AppStorage("showTires") private var showTires = false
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
    @State private var narrowStage = false
    private var stacked: Bool { theme == .milky || size >= .xxLarge || narrowStage }

    var body: some View {
        // Allow for both pressure columns alongside the top-down car.
        let minimumStageWidth: CGFloat = tiresVisible ? 336 : 270
        VStack(spacing: 10) {
            VStack(spacing: 0) {
                stage
                    .onGeometryChange(for: Bool.self) { geometry in
                        geometry.size.width < minimumStageWidth
                    } action: { narrowStage = $0 }
                    .background {
                        LinearGradient(colors: theme == .studio ? [.clear, .clear] : [Theme.surface, theme.accent.opacity(theme == .milky ? 0.19 : 0.08)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                Button(action: openEnergy) {
                    EnergyPanel(state: state, settings: settings, batteryOnly: model.batteryOnly, saved: model.loadError != nil)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens energy history and electricity costs")
                if state.battery != nil {
                    Divider().padding(.horizontal)
                    Button(action: openCharging) {
                        HStack(spacing: 8) {
                            Label("Charging", systemImage: "bolt.car.fill")
                                .font(.subheadline.weight(.semibold))
                            Spacer(minLength: 4)
                            Text(state.supports(.chargeLimit) ? "Limit & schedule" : "Plan a charge").font(.footnote).foregroundStyle(Theme.muted)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal).frame(minHeight: 46).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(theme.accent)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .card(padding: 0, borderTint: tireAlarm ? Theme.alarm : nil)

            AccessNotices(state: state)
        }
    }

    private var stage: some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            VStack(alignment: theme == .milky ? .center : .leading, spacing: 6) {
                if let range = model.batteryOnly ? state.battery?.rangeKm : (state.totalRangeKm ?? state.battery?.rangeKm) {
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
                    Text(model.batteryOnly || state.totalRangeKm == nil || (state.fuel?.rangeKm == nil && range == state.battery?.rangeKm)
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
        return AccessMenu(choices: state.accessChoices(for: .lock), key: "lock", confirm: confirm) {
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
        .disabled(busy)
        .accessibilityLabel(locked == true ? "Locked" : (unlocked ? "Unlocked" : "Lock state unknown"))
        .accessibilityHint("Choose lock or unlock, then confirm.")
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

struct AccessNotices: View {
    let state: ServiceState
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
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

/// Compact's panorama is decorative. Only the last verified access report drives the lock and body panels.
struct HorizonScene: View {
    @Bindable var model: CarModel
    let state: ServiceState
    let now: Date
    @Binding var showSettings: Bool
    let confirm: (Confirmation) -> Void
    @AppStorage("showTires") private var showTires = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size
    private let mint = Color(red: 0.28, green: 0.94, blue: 0.73)
    private let amber = Color(red: 1, green: 0.72, blue: 0.37)
    private var alarm: Bool {
        guard let t = state.tires else { return false }
        return [t.frontLeft, t.frontRight, t.rearLeft, t.rearRight].contains {
            TireCorner.low($0, minBar: model.settings?.tireMinBar)
        }
    }

    var body: some View {
        let tires = showTires || alarm
        VStack(spacing: 0) {
            header
            if tires {
                HStack {
                    range
                    Spacer()
                    if alarm { Label("Low pressure", systemImage: "exclamationmark.triangle.fill").foregroundStyle(amber) }
                }
                CarStagePanel(model: model, state: state, minBar: model.settings?.tireMinBar, confirm: confirm)
                    .padding(.vertical, 6)
            } else {
                if size >= .xxLarge { range.frame(maxWidth: .infinity, alignment: .leading) }
                Color.clear.aspectRatio(size >= .xxLarge ? 2.08 : 1.67, contentMode: .fit)
                    .overlay { car }
                    .overlay(alignment: .topLeading) { if size < .xxLarge { range } }
            }
            status.padding(.top, 5)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
        .foregroundStyle(.white)
        .background {
            if tires {
                LinearGradient(colors: [Color(white: 0.07), Color(white: 0.17), Color(white: 0.08)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                Image("Horizon").resizable()
                    .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.48), location: 0),
                                                    .init(color: .clear, location: 0.46),
                                                    .init(color: .clear, location: 0.76),
                                                    .init(color: .black.opacity(0.64), location: 1)],
                                            startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
            }
        }
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, -16)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(model.vehicleName).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                Menu { ThemePicker().pickerStyle(.inline) } label: {
                    Image(systemName: "paintpalette").frame(width: 44, height: 44)
                }.accessibilityLabel("Theme")
                Button { Task { await model.run(.refresh) } } label: {
                    Group {
                        if model.isBusy("refresh") { ProgressView() }
                        else { Image(systemName: "arrow.clockwise") }
                    }.frame(width: 44, height: 44)
                }
                .disabled(model.isBusy("refresh"))
                .accessibilityLabel("Wake the car and refresh")
                .accessibilityHint("Reads the car now. Allowed once every 5 minutes.")
                if !model.isSample {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape").frame(width: 44, height: 44)
                    }.accessibilityLabel("Settings")
                }
            }
            .font(.system(size: 17, weight: .medium))
            .buttonStyle(.plain)
            .background(.black.opacity(0.32), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.19)) }
        }.padding(.vertical, 6)
    }

    private var range: some View {
        let km = model.batteryOnly ? state.battery?.rangeKm : state.totalRangeKm ?? state.battery?.rangeKm
        let electric = model.batteryOnly || state.totalRangeKm == nil ||
            (state.fuel?.rangeKm == nil && km == state.battery?.rangeKm)
        return VStack(alignment: .leading, spacing: -2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(km?.formatted(.number.precision(.fractionLength(0))) ?? "—")
                    .font(.system(size: 49, weight: .bold, design: .rounded)).tracking(-1.7)
                    .contentTransition(.numericText())
                Text("km").font(.subheadline.weight(.medium)).opacity(0.88)
            }
            Text(electric ? "Electric range" : "Total range").font(.footnote.weight(.medium))
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .shadow(color: .black.opacity(0.68), radius: 5, y: 1)
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Capsule().fill(mint).frame(width: 3).padding(.vertical, 4) }
        .accessibilityElement(children: .combine)
    }

    private var car: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let ring = Ellipse().stroke(mint, lineWidth: 1.6)
            ZStack {
                ZStack {
                    ring.opacity(0.7)
                    ring.blur(radius: 3)
                    Ellipse().stroke(mint.opacity(0.46), lineWidth: 8).blur(radius: 9)
                }
                .frame(width: w * 0.98, height: w * 0.185)
                .position(x: w / 2, y: h - w * 0.088)
                VehicleArtwork(openings: state.openings)
                    .frame(width: w * 1.13, height: w * 1.13 / 1.5)
                    .position(x: w * 0.495, y: h - w * 0.234)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var status: some View {
        let stale = state.horizonSaved(at: now) || model.loadError != nil
        let locked = state.locked
        let freshness = Format.updatedAgo(state.updatedAt, now: now).capitalizedFirst
        let mode = state.powerOn.map { $0 ? "Power on" : "Power off" } ?? state.awake.map { $0 ? "Connected" : "Sleeping" }
        return HStack(spacing: 10) {
            Image(systemName: locked == nil ? "questionmark.circle" : locked == true ? "lock" : "lock.open")
                .font(.title2.weight(.medium))
                .foregroundStyle(locked == nil ? .white : locked == true ? mint : amber)
            VStack(alignment: .leading, spacing: 2) {
                Text(locked == nil ? "Lock unknown" : locked == true ? "Locked" : "Unlocked")
                    .font(.subheadline.bold())
                Text(stale ? freshness + " · May be out of date" : [freshness, mode].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption.weight(.medium)).foregroundStyle(stale ? amber : mint)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !alarm {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { showTires.toggle() }
                } label: {
                    Image(systemName: showTires ? "car.side" : "tirepressure")
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.11), in: Circle())
                        .overlay { Circle().strokeBorder(.white.opacity(0.14)) }
                }
                .buttonStyle(.plain).accessibilityLabel(showTires ? "Car view" : "Tire pressure")
            }
        }
    }
}
