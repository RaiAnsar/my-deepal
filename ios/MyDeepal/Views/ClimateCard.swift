import DeepalKit
import SwiftUI

struct ClimateCard: View {
    @Bindable var model: CarModel
    let state: ServiceState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var size

    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @State private var showTimer = false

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
        let studio = theme == .studio
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        let foreground: Color = colorScheme == .dark ? Theme.ground : .white
        VStack(alignment: .leading, spacing: 10) {
            let header = studio ? AnyLayout(VStackLayout(spacing: 10)) : layout
            header {
                VStack(alignment: studio ? .center : .leading, spacing: 4) {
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
                .frame(maxWidth: .infinity, alignment: studio ? .center : .leading)
                if studio {
                    Image("StudioCabin").resizable().scaledToFit().accessibilityHidden(true)
                }
                TargetStepper(value: Binding(get: { model.targetC }, set: model.chooseTemperature),
                              range: Command.temperatureRange, active: !pending, large: studio)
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
                        .background(theme.accent, in: .rect(cornerRadius: Theme.controlRadius))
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
                .accessibilityHint("Requests climate off and cancels any pending start.")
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
            if let timer = state.climateTimer {
                Divider()
                timerRow(timer)
            }
        }
        .sheet(isPresented: $showTimer) {
            ClimateTimerEditor(model: model, target: model.targetC)
        }
        .card(padding: 15, borderTint: reportedOn ? Color.accentColor : nil)
    }

    private func timerRow(_ timer: ServiceState.ClimateTimer) -> some View {
        let scheduled = timer.status == "scheduled"
        let title = switch timer.status {
        case "scheduled": "Scheduled start"
        case "accepted": "Start requested"
        case "unconfirmed": "Start unconfirmed · Check car"
        case "skipped": "Timer skipped · Check car"
        default: "Climate timer"
        }
        return HStack(spacing: 12) {
            Image(systemName: scheduled ? "clock.badge.checkmark" : "clock")
                .foregroundStyle(Color.accentColor).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                if let start = timer.startAt, let temp = timer.tempC, let minutes = timer.minutes {
                    let when = Date(timeIntervalSince1970: Double(start))
                    Text(when.formatted(.dateTime.weekday().hour().minute()) + " · \(temp)° · \(minutes) min")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 0)
            if model.isBusy("climateTimer") {
                ProgressView()
            } else if scheduled, let id = timer.id {
                Button("Cancel") {
                    Task {
                        await model.run(.cancelClimateTimer(id: id))
                        await model.load()
                    }
                }
                .accessibilityLabel("Cancel climate timer")
                .accessibilityHint("Cancels an unsent start. Use Stop to turn off running climate.")
            } else if !scheduled {
                Button("Set timer") { showTimer = true }
                    .disabled(pending)
            }
        }
        .buttonStyle(.borderless)
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: 44)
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
    var large = false

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 0) {
                stepButton("minus") { step(-1) }
                    .disabled(value <= range.lowerBound)
                Text("\(value)°")
                    .font(large ? .system(size: 48, weight: .bold) : .headline.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(active && !large ? Color.accentColor : Color.primary)
                    .frame(minWidth: large ? 110 : 40)
                stepButton("plus") { step(1) }
                    .disabled(value >= range.upperBound)
            }
            .background(large ? Color.clear : Theme.well, in: .capsule)
            if large {
                Text("Target temperature").font(.caption).foregroundStyle(Theme.muted)
            }
        }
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
                .font(large ? .title2.bold() : .subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}

private struct ClimateTimerEditor: View {
    let model: CarModel
    @State var target: Int
    @State private var start = Date.now.addingTimeInterval(15 * 60)
    @State private var duration = 15
    @State private var review: Command?
    @Environment(\.dismiss) private var dismiss

    private var startAt: Int { Int(start.timeIntervalSince1970) / 60 * 60 }
    private var summary: String {
        let when = start.formatted(.dateTime.weekday().month().day().hour().minute().timeZone())
        return "\(model.vehicleName) · \(when) · \(target)°C for \(duration) minutes"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Start", selection: $start, in: Date.now...Date.now.addingTimeInterval(86400))
                    HStack {
                        ForEach([10, 20, 30], id: \.self) { minutes in
                            Button("In \(minutes) min") { start = Date.now.addingTimeInterval(Double(minutes * 60)) }
                                .buttonStyle(.bordered)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .font(.subheadline)
                    Picker("Run for", selection: $duration) {
                        ForEach(1...12, id: \.self) { n in Text("\(5*n) min").tag(5*n) }
                    }
                } footer: {
                    Text("One start in the next 24 hours, in your phone’s time zone. The timer works with the app closed.")
                }
                Section("Cabin temperature") {
                    HStack {
                        Button { target = model.presets.heat } label: {
                            Label("Heat \(model.presets.heat)°", systemImage: "flame.fill").frame(maxWidth: .infinity)
                        }.tint(Theme.heat)
                        Button { target = model.presets.cool } label: {
                            Label("Cool \(model.presets.cool)°", systemImage: "snowflake").frame(maxWidth: .infinity)
                        }.tint(Theme.cool)
                    }.buttonStyle(.bordered)
                    LabeledContent("Target") {
                        TargetStepper(value: $target, range: Command.temperatureRange, active: true)
                    }
                }
                Section {
                    Button { review = .scheduleClimate(startAt: startAt, tempC: target, minutes: duration) } label: {
                        Label("Review timer", systemImage: "clock.badge.checkmark").frame(maxWidth: .infinity)
                    }
                    .disabled(startAt < Int(Date.now.timeIntervalSince1970)+60)
                } footer: {
                    if startAt < Int(Date.now.timeIntervalSince1970)+60 {
                        Text("Choose a start at least one minute from now.")
                    } else {
                        Text("Stop also cancels a pending timer. Signing in again clears it. A sleeping car’s last report can be up to 24 hours old. Missing or unsuitable readings can skip a start.")
                    }
                }
            }
            .navigationTitle("Climate timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .confirmationDialog("Schedule climate?", isPresented: Binding(
                get: { review != nil }, set: { if !$0 { review = nil } }), titleVisibility: .visible, presenting: review
            ) { command in
                Button(model.isSample ? "Preview only" : "Schedule once") {
                    dismiss()
                    guard !model.isSample else { return }
                    Task {
                        await model.run(command)
                        await model.load()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(summary + "\n\nOnly schedule for an empty car parked outdoors, locked and powered off. Climate can start without another prompt.")
            }
        }
    }
}
