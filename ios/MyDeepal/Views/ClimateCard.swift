import DeepalKit
import SwiftUI

struct ClimateCard: View {
    @Bindable var model: CarModel
    let state: ServiceState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var size

    private var pending: Bool { model.climateRequest != nil }
    private var stopping: Bool { model.stopQueued || model.climateRequest?.on == false }
    private var current: Bool {
        model.climateIssue == nil && model.loadError == nil && state.climate?.reportedAt != nil &&
            !Format.isStale(state.climate?.reportedAt)
    }
    private var reportedOn: Bool { current && state.climate?.on == true }
    private var status: String {
        if model.stopQueued { return "Stop queued" }
        if let request = model.climateRequest {
            return request.on ? "Starting…" : "Stopping…"
        }
        guard let on = state.climate?.on else { return "Unknown" }
        if !current {
            return on ? "Last on" : "Last off"
        }
        return on ? "On" : "Off"
    }

    var body: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        let foreground: Color = colorScheme == .dark ? Theme.ground : .white
        VStack(alignment: .leading, spacing: 10) {
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if pending {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "fan.fill")
                                .foregroundStyle(reportedOn ? Color.accentColor : Theme.muted)
                                .symbolEffect(.rotate, isActive: reportedOn && !reduceMotion)
                                .accessibilityHidden(true)
                        }
                        Text("Climate").font(.headline)
                        Text(status)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(pending || reportedOn ? Color.accentColor : Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let cabin = state.climate?.insideC {
                        Text("Cabin \(Format.degrees(cabin))").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
                .accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity, alignment: .leading)
                TargetStepper(value: Binding(get: { model.targetC }, set: model.chooseTemperature),
                              range: Command.temperatureRange, active: !pending)
                    .disabled(pending)
            }

            layout {
                preset("Heat", temperature: model.presets.heat, symbol: "flame.fill", color: Theme.heat)
                preset("Cool", temperature: model.presets.cool, symbol: "snowflake", color: Theme.cool)
            }
            .disabled(pending)

            layout {
                Button { Task { await model.setClimate(on: true) } } label: {
                    Label((reportedOn ? "Apply " : "Start ") + "\(model.targetC)°", systemImage: reportedOn ? "checkmark" : "play.fill")
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(foreground)
                        .background(Color.accentColor, in: .rect(cornerRadius: Theme.controlRadius))
                }
                .disabled(pending)
                .opacity(pending ? 0.5 : 1)
                .accessibilityHint("Sends this temperature to the car and turns climate on.")
                Button { Task { await model.setClimate(on: false) } } label: {
                    Label("Stop", systemImage: "power")
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(Theme.alarm)
                        .background(Theme.alarm.opacity(0.11), in: .rect(cornerRadius: Theme.controlRadius))
                }
                .accessibilityLabel("Stop climate")
                .accessibilityHint("Sends only a climate off request, even if the last reading is old.")
                .disabled(stopping)
                .opacity(stopping ? 0.6 : 1)
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(PressableStyle())

            if let issue = model.climateIssue {
                Label(issue, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.warn)
            } else if pending {
                Text(model.stopQueued ? "Stop will follow the start request." : "Waiting for a new climate report from the car.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            } else if let timestamp = state.climate?.reportedAt, timestamp != state.updatedAt {
                Text("Climate " + Format.updatedAgo(timestamp)).font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .card(padding: 15, borderTint: reportedOn ? Color.accentColor : nil)
    }

    private func preset(_ title: String, temperature: Int, symbol: String, color: Color) -> some View {
        let selected = model.targetC == temperature
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        return Button { model.chooseTemperature(temperature) } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
                Text("\(title) \(temperature)°").monospacedDigit()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? color : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(selected ? color.opacity(0.12) : Theme.well, in: shape)
            .overlay { if selected { shape.strokeBorder(color.opacity(0.38), lineWidth: 0.8) } }
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Selects a temperature. Tap Start or Apply to send it.")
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
