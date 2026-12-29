import DeepalKit
import SwiftUI

/// Seat heating and ventilation, plus steering wheel heat only when the vehicle supports it.
struct SeatsCard: View {
    @Bindable var model: CarModel
    let state: ServiceState
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var fitsTwoSeats = false

    private var driver: Bool { state.supports(.seatHeatDriver) || state.supports(.seatVentDriver) }
    private var passenger: Bool { state.supports(.seatHeatPassenger) || state.supports(.seatVentPassenger) }
    private var steering: Bool { state.supports(.steeringHeat) }

    var body: some View {
        if driver || passenger || steering {
            VStack(alignment: .leading, spacing: 10) {
                if theme == .signature {
                    Image("CabinSeats").resizable().scaledToFit().frame(maxHeight: 326)
                        .clipShape(.rect(cornerRadius: 20)).accessibilityHidden(true)
                }
                let columns = theme.separateControls && dynamicTypeSize < .xxLarge && fitsTwoSeats
                let layout = columns ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                                     : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                if !theme.separateControls {
                    Text(steering ? "Comfort" : "Seats")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                }
                layout {
                    if driver {
                        row("Driver") {
                            if state.supports(.seatHeatDriver) {
                                LevelMenu(
                                    title: "Driver seat heat",
                                    inlineLabel: "Heating", menuLabel: "Heat",
                                    symbol: "carseat.left.and.heat.waves.fill",
                                    onColor: Theme.heat,
                                    level: model.optimistic["seat.driver"] ?? state.comfort?.seatHeat?.driver,
                                    busy: model.isBusy("seat.driver")
                                ) { level in
                                    Task { await model.setSeat(driver: level) }
                                }
                            }
                            if state.supports(.seatVentDriver) {
                                LevelMenu(
                                    title: "Driver seat ventilation",
                                    inlineLabel: "Ventilation", menuLabel: "Fan",
                                    symbol: "carseat.left.fan.fill",
                                    onColor: Theme.cool,
                                    level: model.optimistic["vent.driver"] ?? state.comfort?.seatVent?.driver,
                                    busy: model.isBusy("vent.driver")
                                ) { level in
                                    Task { await model.setSeatVent(driver: level) }
                                }
                            }
                        }
                    }

                    if driver && passenger && !columns {
                        HairlineDivider()
                    }

                    if passenger {
                        row("Passenger") {
                            if state.supports(.seatHeatPassenger) {
                                LevelMenu(
                                    title: "Passenger seat heat",
                                    inlineLabel: "Heating", menuLabel: "Heat",
                                    symbol: "carseat.right.and.heat.waves.fill",
                                    onColor: Theme.heat,
                                    level: model.optimistic["seat.passenger"] ?? state.comfort?.seatHeat?.passenger,
                                    busy: model.isBusy("seat.passenger")
                                ) { level in
                                    Task { await model.setSeat(passenger: level) }
                                }
                            }
                            if state.supports(.seatVentPassenger) {
                                LevelMenu(
                                    title: "Passenger seat ventilation",
                                    inlineLabel: "Ventilation", menuLabel: "Fan",
                                    symbol: "carseat.right.fan.fill",
                                    onColor: Theme.cool,
                                    level: model.optimistic["vent.passenger"] ?? state.comfort?.seatVent?.passenger,
                                    busy: model.isBusy("vent.passenger")
                                ) { level in
                                    Task { await model.setSeatVent(passenger: level) }
                                }
                            }
                        }
                    }
                }

                if steering {
                    if driver || passenger {
                        HairlineDivider()
                    }
                    let requested = model.optimistic["steering"].map { $0 == 1 ? "On requested" : "Off requested" }
                    let reported = state.comfort?.steeringWheelHeat.map { $0 ? "Last on" : "Last off" }
                    Menu {
                        Button("Turn on") { Task { await model.setSteeringHeat(on: true) } }
                        Button("Turn off") { Task { await model.setSteeringHeat(on: false) } }
                    } label: {
                        HStack {
                            Label("Steering wheel heat", systemImage: "steeringwheel.and.heat.waves")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(requested ?? reported ?? "Unknown")
                            Image(systemName: "chevron.up.chevron.down").font(.caption)
                        }
                    }
                    .frame(minHeight: 44)
                    .disabled(model.isBusy("steering"))
                }
            }
            .onGeometryChange(for: Bool.self) { geometry in
                // Four 44-point levels per seat, plus the gap between seats.
                geometry.size.width >= 2 * 4 * 44 + 16
            } action: { fitsTwoSeats = $0 }
            .card(padding: 15)
        }
    }

    @ViewBuilder
    private func row(_ title: String, @ViewBuilder controls: () -> some View) -> some View {
        if theme.separateControls && !dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(.title3.bold())
                controls()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if dynamicTypeSize >= .xxLarge {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout { controls() }
            }
        } else {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                controls()
            }
        }
    }
}

/// Signature exposes each level inline. The menu gives large text room to grow.
struct LevelMenu: View {
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    let title: String
    let inlineLabel: String
    let menuLabel: String
    let symbol: String
    let onColor: Color
    let level: Int?
    let busy: Bool
    let set: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if theme.separateControls && !dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: symbol).foregroundStyle(onColor).accessibilityHidden(true)
                    Text(inlineLabel).font(.subheadline.weight(.semibold))
                    if busy { ProgressView().controlSize(.small) }
                }
                HStack(spacing: 0) {
                    ForEach(0...3, id: \.self) { number in
                        let selected = level == number
                        Button { set(number) } label: {
                            Text(number == 0 ? "Off" : "\(number)")
                                .font(.footnote.weight(.semibold))
                                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                                .background(selected ? Theme.surface : Color.clear, in: .capsule)
                                .overlay {
                                    if selected {
                                        Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(title + (number == 0 ? ", Off" : ", Level \(number)"))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .buttonStyle(.plain)
                .background(Theme.well, in: .capsule)
                .disabled(busy)
            }
        } else {
            compactMenu
        }
    }

    private var compactMenu: some View {
        let value = level ?? -1
        let active = value > 0
        return Menu {
            // A stale selected level may need to be sent again.
            ForEach(0...3, id: \.self) { number in
                Button(number == 0 ? "Off" : "Level \(number)") { set(number) }
            }
        } label: {
            HStack(spacing: 6) {
                if dynamicTypeSize.isAccessibilitySize {
                    Text(menuLabel)
                    Spacer(minLength: 4)
                }
                if busy {
                    ProgressView().controlSize(.small)
                } else if !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: symbol)
                        .foregroundStyle(active ? onColor : Theme.muted)
                }
                Text(level == nil ? "—" : active ? "\(value)" : "Off")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .monospacedDigit()
                    .foregroundStyle(active ? onColor : Color.primary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(active ? onColor.opacity(0.8) : Theme.muted)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 18 : 12)
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 6 : 0)
            .frame(minWidth: 82, minHeight: 44)
            .contentShape(Rectangle())
            .background(
                active ? onColor.opacity(colorScheme == .dark ? 0.22 : 0.13) : Theme.well,
                in: .capsule
            )
            .overlay {
                if active {
                    Capsule().strokeBorder(onColor.opacity(0.36), lineWidth: 0.8)
                }
            }
        }
        .tint(.primary)
        .disabled(busy)
        .accessibilityLabel(title)
        .accessibilityValue(level == nil ? "Unknown" : active ? "Level \(value)" : "Off")
    }
}
