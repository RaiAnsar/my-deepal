import DeepalKit
import SwiftUI

/// What the OBD dongle reads: the 12 V battery, fault codes, the range-extender engine and the drive's petrol use.
struct DiagnosticsView: View {
    @Bindable var model: DiagnosticsModel
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) { content }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 28)
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Diagnostics")
            .toolbarTitleDisplayMode(.inlineLarge)
        }
        .confirmationDialog("Reset the logged drives?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { model.resetLog() }
        } message: {
            Text("The distance and petrol counted so far start again from zero.")
        }
    }

    @ViewBuilder private var content: some View {
        if model.phase == .setup {
            ContentUnavailableView {
                Label("Read the car directly", systemImage: "engine.combustion.fill")
            } description: {
                Text("With a Bluetooth OBD dongle in the port under the dashboard, this shows the 12 V battery, fault codes and the range-extender engine while you are near the car. It only reads. It cannot change anything on the car.")
            } actions: {
                Button("Connect dongle") { model.connectFirstTime() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, 40)
        } else {
            LinkLine(model: model)
            problem
            TwelveVoltCard(model: model)
            FaultCodesCard(model: model)
            EngineCard(model: model)
            DriveCard(model: model) { confirmReset = true }
        }
    }

    @ViewBuilder private var problem: some View {
        switch model.phase {
        case .bluetoothOff:
            LinkNotice(title: "Bluetooth is off", detail: "Turn Bluetooth on to reach the dongle.", symbol: "antenna.radiowaves.left.and.right.slash") {
                Button("Try again") { model.start() }
            }
        case .notAllowed:
            LinkNotice(title: "Bluetooth is not allowed", detail: "Allow Bluetooth for My Deepal in iOS Settings to read the dongle.", symbol: "hand.raised.fill") {
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        case .notFound:
            LinkNotice(title: "Dongle not found", detail: "Check that it is in the port under the dashboard and that you are near the car. If you changed dongles, forget the old one in Settings.", symbol: "questionmark.circle.fill") {
                Button("Try again") { model.start() }
            }
        case .failed(let text):
            LinkNotice(title: "Connection lost", detail: text, symbol: "wifi.exclamationmark") {
                Button("Try again") { model.start() }
            }
        case .parked:
            LinkNotice(title: "Paused", detail: "The car stood still for 3 minutes, so reading stopped to let it sleep.", symbol: "pause.circle.fill", tint: nil) {
                Button("Resume") { model.start() }
            }
        default:
            EmptyView()
        }
    }
}

// MARK: Pieces

/// One line under the title: is the dongle there, and is the car answering.
private struct LinkLine: View {
    let model: DiagnosticsModel

    var body: some View {
        HStack(spacing: 7) {
            if model.phase == .connecting {
                ProgressView().controlSize(.mini)
            } else {
                Circle().fill(dot).frame(width: 7, height: 7)
            }
            Text(text).lineLimit(2)
            Spacer(minLength: 0)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
    }

    private var dot: Color {
        switch model.phase {
        case .live: model.reading.engineRunning == true ? Theme.charging : Color.accentColor
        default: Theme.muted.opacity(0.55)
        }
    }

    private var text: String {
        switch model.phase {
        case .connecting: "Looking for the dongle…"
        case .live: model.reading.engineRunning == true ? "Connected · Engine running" : "Connected · Car responding"
        case .asleep: (model.voltage ?? 0) >= TwelveVolt.chargingFrom ? "Connected · The car is not answering" : "Connected · Car is asleep"
        case .parked: "Paused"
        default: "Not connected"
        }
    }
}

private struct LinkNotice<Actions: View>: View {
    let title: String
    let detail: String
    let symbol: String
    var tint: Color? = Theme.warn
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(tint ?? Color.primary)
            Text(detail).font(.subheadline)
            actions.buttonStyle(.borderedProminent)
        }
        .card(padding: 15, borderTint: tint)
        .accessibilityElement(children: .contain)
    }
}

private struct CardTitle: View {
    let title: String
    let symbol: String
    var tint: Color = Theme.muted

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.caption.weight(.semibold))
            Text(title).font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(tint)
    }
}

/// A caption over a value, for the grids of live readings.
private struct Reading: View {
    let label: String
    let value: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.muted)
            Text(value ?? "–")
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value ?? "no reading")")
    }
}

// MARK: 12 V battery

private struct TwelveVoltCard: View {
    let model: DiagnosticsModel

    var body: some View {
        let now = model.isConnected ? model.voltage : nil
        let state = now.map(TwelveVolt.init(volts:))
        let restingState = model.resting.map { TwelveVolt(volts: $0.volts) }
        let attention = (state ?? restingState)?.needsAttention == true

        VStack(alignment: .leading, spacing: 8) {
            CardTitle(title: "12 V battery", symbol: "minus.plus.batteryblock.fill", tint: attention ? Theme.warn : Theme.muted)

            if let now, let state {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(Format.volts(now).dropLast(2))
                        .font(.system(.largeTitle, weight: .bold))
                        .monospacedDigit()
                        .tracking(-0.8)
                    Text("V")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                }
                Text(state == .charging ? state.words : "Resting · \(state.words)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(color(state))
            } else if model.resting == nil {
                Text("No reading yet")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }

            // While the car charges the battery, the last resting reading is the one that says how full it is.
            if let resting = model.resting, let restingState, state == nil || state == .charging {
                if now != nil { HairlineDivider().padding(.vertical, 2) }
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Last resting reading")
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                        Text(Format.ago(from: resting.at).capitalizedFirst)
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Format.volts(resting.volts))
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                        Text(restingState.words)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(color(restingState))
                    }
                }
            } else if state == .charging {
                Text("How full the battery is shows once the car sleeps.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
        }
        .card(padding: 15, borderTint: attention ? Theme.warn : nil)
        .accessibilityElement(children: .combine)
    }

    private func color(_ state: TwelveVolt) -> Color {
        switch state {
        case .charging: Theme.charging
        case .healthy: Theme.muted
        case .fair: Theme.muted
        case .low: Theme.warn
        case .veryLow: Theme.alarm
        }
    }
}

// MARK: Fault codes

private struct FaultCodesCard: View {
    let model: DiagnosticsModel

    var body: some View {
        let lightOn = model.reading.engineLightOn == true
        let tint: Color? = model.codes.isEmpty ? nil : (lightOn ? Theme.alarm : Theme.warn)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                CardTitle(title: "Fault codes", symbol: "engine.combustion.fill", tint: tint ?? Theme.muted)
                Spacer(minLength: 8)
                if model.checkingCodes {
                    ProgressView().controlSize(.small)
                } else if model.phase == .live {
                    Button("Check again") { model.checkCodes() }
                        .font(.footnote.weight(.semibold))
                }
            }

            if model.codesCheckedAt == nil {
                Text(model.phase == .live ? "Reading…" : "Not read yet. Codes are read when the car is on.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            } else if model.codes.isEmpty {
                Label {
                    Text("No fault codes").font(.subheadline.weight(.semibold))
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.charging)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(model.codes.enumerated()), id: \.element.id) { index, code in
                        if index > 0 { HairlineDivider() }
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(code.code)
                                .font(.subheadline.weight(.bold))
                                .monospacedDigit()
                                .frame(minWidth: 54, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.meaning(of: code))
                                    .font(.subheadline)
                                Text("\(code.system) · \(code.kind.title)")
                                    .font(.caption)
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .monospacedDigit()
            }
        }
        .card(padding: 15, borderTint: tint)
    }

    private var footer: String? {
        guard let checked = model.codesCheckedAt else { return nil }
        var parts: [String] = []
        if let on = model.reading.engineLightOn { parts.append(on ? "Engine light on" : "Engine light off") }
        parts.append("checked \(Format.ago(from: checked))")
        var text = parts.joined(separator: " · ").capitalizedFirst
        if let km = model.reading.kmWithLight, km > 0 { text += "\n\(km.formatted()) km driven with the light on" }
        if let km = model.reading.kmSinceCleared { text += "\n\(km.formatted()) km since codes were last cleared" }
        return text
    }
}

// MARK: Engine

private struct EngineCard: View {
    let model: DiagnosticsModel

    var body: some View {
        let r = model.reading
        let running = r.engineRunning == true

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                CardTitle(title: "Range extender", symbol: "bolt.car.fill")
                Spacer(minLength: 8)
                if model.phase == .live, r.engineSpeed != nil {
                    Text(running ? "Running" : "Off")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(running ? Theme.charging : Theme.muted)
                }
            }

            if model.phase == .asleep {
                Text(model.carStayedSilent
                     ? "The car did not answer. It reports the engine only while it is on."
                     : "The car is asleep, so the engine is not being read.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                Button("Read anyway") { model.stop(); model.start(evenIfAsleep: true) }
                    .buttonStyle(.bordered)
                Text("Asking can wake the car.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } else if r.engineSpeed == nil {
                Text(model.phase == .live || model.phase == .connecting ? "Reading…" : "Shows while connected and the car is on.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            } else {
                Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Reading(label: "Engine speed", value: r.engineSpeed.map(Format.rpm))
                        Reading(label: "Power", value: r.enginePowerKW.map(Format.kilowatts))
                    }
                    HairlineDivider().gridCellColumns(2)
                    GridRow {
                        Reading(label: "Load", value: r.engineLoad.map(Format.percent))
                        Reading(label: "Petrol use", value: r.fuelLitresPerHour().map { "≈ " + Format.litresPerHour($0) })
                    }
                    HairlineDivider().gridCellColumns(2)
                    GridRow {
                        Reading(label: "Coolant", value: r.coolantC.map(Format.degrees))
                        Reading(label: "Road speed", value: r.roadSpeed.map(Format.speed))
                    }
                }
            }
        }
        .card(padding: 15)
    }
}

// MARK: Drive

private struct DriveCard: View {
    let model: DiagnosticsModel
    let reset: () -> Void

    var body: some View {
        let trip = model.trip
        let log = model.log

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                CardTitle(title: "This drive", symbol: "road.lanes")
                Spacer(minLength: 8)
                if trip.seconds >= 60 {
                    Text(Format.duration(minutes: Int(trip.seconds / 60)))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                        .monospacedDigit()
                }
            }

            HStack(alignment: .top, spacing: 12) {
                Reading(label: "Distance", value: Format.distance(trip.km))
                Reading(label: "Petrol", value: trip.hasGaps ? nil : Format.litres(trip.litres))
                Reading(label: "Average", value: trip.kmPerLitre.map(Format.kmPerLitre))
            }
            if trip.hasGaps {
                Text("Some readings are missing. The log counts only intervals with both speed and fuel data.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } else if trip.km >= 0.5, trip.engineSeconds == 0 {
                Text("No engine activity recorded so far.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }

            HairlineDivider()

            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("All logged drives")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                    Text("\(Format.distance(log.km)) · \(Format.litres(log.litres))")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .monospacedDigit()
                }
                Spacer(minLength: 8)
                Text(log.kmPerLitre.map(Format.kmPerLitre) ?? "–")
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
            }

            HStack(alignment: .firstTextBaseline) {
                Text("Petrol is estimated from the air the engine takes in. Only drives with this tab connected count.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                if log.km > 0 {
                    Button("Reset", action: reset)
                        .font(.footnote.weight(.semibold))
                }
            }
        }
        .card(padding: 15)
    }
}
