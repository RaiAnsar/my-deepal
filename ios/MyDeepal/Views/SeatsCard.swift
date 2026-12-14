import DeepalKit
import SwiftUI

/// Seat heating and ventilation, plus steering wheel heat only when the vehicle supports it.
struct SeatsCard: View {
    @Bindable var model: CarModel
    let state: ServiceState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var driver: Bool { state.supports(.seatHeatDriver) || state.supports(.seatVentDriver) }
    private var passenger: Bool { state.supports(.seatHeatPassenger) || state.supports(.seatVentPassenger) }
    private var steering: Bool { state.supports(.steeringHeat) }

    var body: some View {
        if driver || passenger || steering {
            VStack(alignment: .leading, spacing: 10) {
                Text(steering ? "Comfort" : "Seats")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.muted)

                if driver {
                    row("Driver") {
                        if state.supports(.seatHeatDriver) {
                            LevelMenu(
                                title: "Driver seat heat",
                                symbol: "carseat.left.and.heat.waves.fill",
                                onColor: Theme.heat,
                                level: model.optimistic["seat.driver"] ?? state.comfort?.seatHeat?.driver ?? 0,
                                busy: model.isBusy("seat.driver")
                            ) { level in
                                Task { await model.setSeat(driver: level) }
                            }
                        }
                        if state.supports(.seatVentDriver) {
                            LevelMenu(
                                title: "Driver seat ventilation",
                                symbol: "carseat.left.fan.fill",
                                onColor: Theme.cool,
                                level: model.optimistic["vent.driver"] ?? state.comfort?.seatVent?.driver ?? 0,
                                busy: model.isBusy("vent.driver")
                            ) { level in
                                Task { await model.setSeatVent(driver: level) }
                            }
                        }
                    }
                }

                if driver && passenger {
                    HairlineDivider()
                }

                if passenger {
                    row("Passenger") {
                        if state.supports(.seatHeatPassenger) {
                            LevelMenu(
                                title: "Passenger seat heat",
                                symbol: "carseat.right.and.heat.waves.fill",
                                onColor: Theme.heat,
                                level: model.optimistic["seat.passenger"] ?? state.comfort?.seatHeat?.passenger ?? 0,
                                busy: model.isBusy("seat.passenger")
                            ) { level in
                                Task { await model.setSeat(passenger: level) }
                            }
                        }
                        if state.supports(.seatVentPassenger) {
                            LevelMenu(
                                title: "Passenger seat ventilation",
                                symbol: "carseat.right.fan.fill",
                                onColor: Theme.cool,
                                level: model.optimistic["vent.passenger"] ?? state.comfort?.seatVent?.passenger ?? 0,
                                busy: model.isBusy("vent.passenger")
                            ) { level in
                                Task { await model.setSeatVent(passenger: level) }
                            }
                        }
                    }
                }

                if steering {
                    if driver || passenger {
                        HairlineDivider()
                    }
                    Toggle(isOn: Binding(
                        get: { model.optimistic["steering"].map { $0 == 1 } ?? (state.comfort?.steeringWheelHeat ?? false) },
                        set: { on in Task { await model.setSteeringHeat(on: on) } }
                    )) {
                        Label("Steering wheel heat", systemImage: "steeringwheel.and.heat.waves")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(minHeight: 44)
                    .disabled(model.isBusy("steering"))
                }
            }
            .card(padding: 15)
        }
    }

    @ViewBuilder
    private func row(_ title: String, @ViewBuilder controls: () -> some View) -> some View {
        if dynamicTypeSize >= .xxLarge {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 8) {
                    controls()
                }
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

/// Column-aligned capsule level picker (Off / 1 / 2 / 3) opening a native iOS menu.
struct LevelMenu: View {
    let title: String
    let symbol: String
    let onColor: Color
    let level: Int
    let busy: Bool
    let set: (Int) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let active = level > 0
        Menu {
            Picker(title, selection: Binding(get: { level }, set: { set($0) })) {
                Text("Off").tag(0)
                Text("Level 1").tag(1)
                Text("Level 2").tag(2)
                Text("Level 3").tag(3)
            }
        } label: {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: symbol)
                        .foregroundStyle(active ? onColor : Theme.muted)
                }
                Text(active ? "\(level)" : "Off")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .monospacedDigit()
                    .foregroundStyle(active ? onColor : Color.primary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(active ? onColor.opacity(0.8) : Theme.muted)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(minWidth: 82, minHeight: 42)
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
        .accessibilityValue(active ? "Level \(level)" : "Off")
    }
}
