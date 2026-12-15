import DeepalKit
import SwiftUI

/// Single-surface climate module: power toggle, live cabin temps, unified target pill stepper, and Heat/Cool presets.
struct ClimateCard: View {
    @Bindable var model: CarModel
    let state: ServiceState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @Environment(\.dynamicTypeSize) private var size

    private var isOn: Bool {
        if let v = model.optimistic["climate"] { return v == 1 }
        return state.climate?.on ?? false
    }

    var body: some View {
        VStack(spacing: 12) {
            let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                HStack(spacing: 12) {
                    Button {
                        Task { await model.setClimate(on: !isOn) }
                    } label: {
                        let activeForeground: Color = colorScheme == .dark ? Theme.ground : .white
                        ZStack {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(isOn ? Color.accentColor : Theme.well)
                            if model.isBusy("climate") {
                                ProgressView().tint(isOn ? activeForeground : nil)
                            } else {
                                Image(systemName: "fan.fill")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(isOn ? activeForeground : Color.primary)
                                    .symbolEffect(.rotate, isActive: isOn && !reduceMotion)
                            }
                        }
                        .frame(width: 50, height: 50)
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(model.isBusy("climate"))
                    .accessibilityLabel("Climate")
                    .accessibilityValue(isOn ? "On" : "Off")
                    .accessibilityHint(isOn ? "Turns the climate off" : "Turns the climate on at \(model.targetC) degrees")

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Climate")
                                .font(.headline)
                            Text(isOn ? "On" : "Off")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(isOn ? Color.accentColor : Theme.muted)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    isOn ? Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12) : Theme.well,
                                    in: .capsule
                                )
                        }
                        if let temps {
                            Text(temps)
                                .font(.subheadline)
                                .foregroundStyle(Theme.muted)
                                .lineLimit(2)
                                .monospacedDigit()
                        }
                    }
                    .accessibilityElement(children: .combine)

                    Spacer(minLength: 4)
                }

                TargetStepper(value: $model.targetC, range: Command.temperatureRange, active: isOn)
                    .onChange(of: model.targetC) { model.targetChanged() }
            }

            layout {
                preset(
                    "Heat \(model.presets.heat)°",
                    symbol: "flame.fill",
                    color: Theme.heat,
                    selected: isOn && model.targetC == model.presets.heat
                ) {
                    await model.preset(model.presets.heat)
                }
                preset(
                    "Cool \(model.presets.cool)°",
                    symbol: "snowflake",
                    color: Theme.cool,
                    selected: isOn && model.targetC == model.presets.cool
                ) {
                    await model.preset(model.presets.cool)
                }
            }
            .disabled(model.isBusy("preset"))
        }
        .card(padding: 15, borderTint: isOn ? Color.accentColor : nil)
    }

    private var temps: String? {
        var parts: [String] = []
        if let inside = state.climate?.insideC { parts.append("In \(Format.degrees(inside))") }
        if let outside = state.climate?.outsideC { parts.append("Out \(Format.degrees(outside))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func preset(
        _ title: String,
        symbol: String,
        color: Color,
        selected: Bool,
        action: @escaping () async -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        return Button {
            Task { await action() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                Text(title)
                    .monospacedDigit()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? color : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                selected ? color.opacity(colorScheme == .dark ? 0.20 : 0.12) : Theme.well,
                in: shape
            )
            .overlay {
                if selected {
                    shape.strokeBorder(color.opacity(0.38), lineWidth: 0.8)
                }
            }
        }
        .buttonStyle(PressableStyle())
    }
}

/// Unified capsule temperature stepper (− 28° +) with 44pt targets and VoiceOver adjustable support.
struct TargetStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var active = false

    var body: some View {
        HStack(spacing: 0) {
            stepButton("minus") { step(-1) }
                .disabled(value <= range.lowerBound)
            Text("\(value)°")
                .font(.headline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(minWidth: 40)
            stepButton("plus") { step(1) }
                .disabled(value >= range.upperBound)
        }
        .background(Theme.well, in: .capsule)
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Target temperature")
        .accessibilityValue("\(value) degrees")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private func step(_ by: Int) {
        value = min(max(value + by, range.lowerBound), range.upperBound)
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}
