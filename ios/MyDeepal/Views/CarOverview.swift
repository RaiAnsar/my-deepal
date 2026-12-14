import DeepalKit
import SwiftUI

/// 50/50 hero row: dual-powertrain energy on the left, vertical Deepal S05 with PSI and roof lock on the right.
struct VehicleHero: View {
    @Bindable var model: CarModel
    let state: ServiceState
    let settings: ServiceSettings?
    let confirm: (Confirmation) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 10) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 12) {
                    EnergyPanel(state: state, settings: settings)
                    CarStagePanel(model: model, state: state, minBar: settings?.tireMinBar, confirm: confirm)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    EnergyPanel(state: state, settings: settings)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    CarStagePanel(model: model, state: state, minBar: settings?.tireMinBar, confirm: confirm)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            if !state.openItems.isEmpty {
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.semibold))
                    Text("Open: " + state.openItems.joined(separator: ", "))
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
        }
    }
}

/// Right half of the 50/50 hero: nose-up overhead S05 with natural 4-corner PSI and tactile roof lock control.
/// CarTop.png has nose pointing left; rotating +90° clockwise points the nose up (left tires on left, right on right).
struct CarStagePanel: View {
    @Bindable var model: CarModel
    let state: ServiceState
    let minBar: Double?
    let confirm: (Confirmation) -> Void
    @Environment(\.colorScheme) private var colorScheme

    private let carLength: CGFloat = 160
    private let carBeam: CGFloat = 76

    private var locked: Bool? { state.locked }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: locked == false ? "lock.open.fill" : "lock.fill")
                    .font(.caption.weight(.semibold))
                Text(locked == true ? "Locked" : (locked == false ? "Unlocked" : "Access"))
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(locked == false ? Theme.warn : Theme.muted)
            .padding(.horizontal, 2)

            Spacer(minLength: 0)

            ZStack {
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [
                                (locked == false ? Theme.warn : Color.accentColor)
                                    .opacity(colorScheme == .dark ? 0.16 : 0.08),
                                .clear,
                            ],
                            center: .center,
                            startRadius: 6,
                            endRadius: 80
                        )
                    )
                    .frame(width: 118, height: 174)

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

                lockBadge
                    .offset(y: 10)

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

            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
        .card(padding: 0, borderTint: locked == false ? Theme.warn : nil)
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

struct TireCorner: View {
    let name: String
    let tire: ServiceState.Tires.Tire?
    let minBar: Double?
    let alignment: HorizontalAlignment

    private var alarm: Bool {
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
                        .font(.system(size: 8, weight: .bold))
                }
                Text("psi")
                    .font(.caption2.weight(alarm ? .semibold : .medium))
                    .foregroundStyle(alarm ? Theme.alarm : Theme.muted)
                if alarm && alignment == .trailing {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 8, weight: .bold))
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
