import DeepalKit
import SwiftUI

struct ChargingView: View {
    let model: CarModel
    @State private var limit = 80.0
    @State private var start = Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: .now) ?? Date()
    @State private var end = Calendar.current.date(bySettingHour: 6, minute: 0, second: 0, of: .now) ?? Date()
    @State private var stopAtTime = true
    @State private var confirmation: Confirmation?
    @State private var feedback: (text: String, ok: Bool)?
    @Environment(\.dynamicTypeSize) private var size

    private var battery: ServiceState.Battery? { model.state?.battery }
    private var listed: Bool { model.state?.supports(.chargeLimit) == true }
    private var busy: Bool { model.isBusy("battery") }
    private var timeZone: String {
        let offset = TimeZone.current.secondsFromGMT() / 60
        return String(format: "GMT%@%02d:%02d", offset < 0 ? "-" : "+", abs(offset) / 60, abs(offset) % 60)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                overview
                if let feedback {
                    Label(feedback.text, systemImage: feedback.ok ? "info.circle" : "exclamationmark.triangle")
                        .foregroundStyle(feedback.ok ? Theme.muted : Theme.warn).font(.subheadline)
                }
                if busy { ProgressView("Waiting for the car…") }
                if listed { limitControls }
                schedule
                if !listed && !ConfigStore.isCommunity {
                    DisclosureGroup("Experimental charge limit") { limitContent.padding(.top, 10) }
                        .font(.headline).card()
                }
            }
            .padding(16)
            .disabled(busy || model.state?.session != .ok)
        }
        .toolbar(.hidden, for: .tabBar)
        .navigationTitle("Charging")
        .navigationBarTitleDisplayMode(.inline)
        .background(Theme.ground.ignoresSafeArea())
        .refreshable { await model.load() }
        .onAppear { limit = Double(max(60, min(100, battery?.limitPercent ?? 80))) }
        .confirmationDialog(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), titleVisibility: .visible, presenting: confirmation) { item in
            Button(item.actionTitle) {
                feedback = nil
                Task { feedback = await model.run(item.command, key: "battery") }
            }
        } message: { item in Text(item.message) }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(battery?.percent.map(Format.percent) ?? "—")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                    if let km = battery?.rangeKm { Text("\(Format.km(km)) electric").font(.subheadline) }
                    Text(Format.chargeStateWords(battery)).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer()
                if size < .accessibility1 { VehicleArtwork(openings: model.state?.openings).frame(maxWidth: 172) }
            }
            if let percent = battery?.percent {
                ProgressView(value: min(max(percent, 0), 100), total: 100).tint(Theme.charging)
                    .accessibilityLabel("Battery")
            }
            HStack {
                Text(Format.updatedAgo(model.state?.updatedAt))
                Spacer()
                if let minutes = battery?.minutesToFull { Text("\(Format.duration(minutes: minutes)) left") }
            }.font(.caption).foregroundStyle(Theme.muted)
        }.card()
    }

    private var limitControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Charge limit", systemImage: "battery.75percent").font(.headline)
            limitContent
        }.card()
    }

    private var limitContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Reported limit", value: battery?.limitPercent.map { "\($0)%" } ?? "Unavailable")
                .font(.subheadline).foregroundStyle(Theme.muted)
            if let timestamp = battery?.limitReportedAt, timestamp != model.state?.updatedAt {
                Text("Limit " + Format.updatedAgo(timestamp)).font(.caption).foregroundStyle(Theme.muted)
            }
            if !listed {
                Text("Your car doesn’t list this feature. It may refuse or ignore a request. Verify any change in the car.")
                    .font(.footnote).foregroundStyle(Theme.warn)
            }
            HStack {
                Text("60%")
                Slider(value: $limit, in: 60...100, step: 5).accessibilityLabel("Requested charge limit")
                    .accessibilityValue("\(Int(limit))%")
                Text("100%")
            }.font(.caption).monospacedDigit()
            Button {
                confirmation = Confirmation(title: "Set a \(Int(limit))% charge limit?",
                    message: listed ? "Charging may stop when the battery reaches this level." : "This is unverified for your car. Check its charging screen after sending.",
                    actionTitle: "Send to car", command: .chargeLimit(percent: Int(limit), experimental: !listed), key: "battery")
            } label: { Text("Set limit to \(Int(limit))%").frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent).disabled(Int(limit) == battery?.limitPercent)
        }
    }

    private func clock(_ date: Date) -> String {
        let calendar = Calendar.current
        return String(format: "%02d%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }

    private func display(_ time: String) -> String { "\(time.prefix(2)):\(time.suffix(2))" }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Scheduled charging", systemImage: "clock.badge.checkmark").font(.headline)
            if let plan = battery?.schedule, let enabled = plan.enabled, let revision = plan.revision {
                if let timestamp = plan.reportedAt {
                    Text("Schedule " + Format.updatedAgo(timestamp)).font(.caption).foregroundStyle(Theme.muted)
                }
                if enabled, let from = plan.start {
                    Text("\(display(from)) – \(plan.end.map(display) ?? "Full")")
                        .font(.title2.bold()).monospacedDigit()
                    if let zone = plan.timeZone { Text(zone).font(.footnote).foregroundStyle(Theme.muted) }
                } else {
                    Text("No active schedule").font(.subheadline).foregroundStyle(Theme.muted)
                }
                if plan.editable == true && model.state?.capabilities?.chargeSchedule == true {
                    if !enabled {
                        DatePicker("Start", selection: $start, displayedComponents: .hourAndMinute)
                        Toggle("Set an end time", isOn: $stopAtTime)
                        if stopAtTime { DatePicker("End", selection: $end, displayedComponents: .hourAndMinute) }
                        Text("Uses \(timeZone) from this phone. Check that it matches the car. An earlier end time means the next day.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Button {
                        let until = stopAtTime ? clock(end) : nil
                        confirmation = Confirmation(title: enabled ? "Remove this schedule?" : "Schedule charging?",
                            message: enabled ? "This deletes the current plan. A plugged-in car may start charging immediately." :
                                "\(display(clock(start))) – \(until.map(display) ?? "Full") · \(timeZone). Connect the charging cable before the start time.",
                            actionTitle: enabled ? "Remove schedule" : "Send to car",
                            command: .chargeSchedule(enabled: !enabled, start: clock(start), end: until, timeZone: timeZone, revision: revision),
                            key: "battery")
                    } label: { Text(enabled ? "Remove schedule" : "Set schedule").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    .disabled(!enabled && stopAtTime && clock(start) == clock(end))
                } else { unavailable }
            } else { unavailable }
        }
        .frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private var unavailable: some View {
        Text("This car hasn’t reported a schedule that can be changed here. Check Charging in the car.")
            .font(.subheadline).foregroundStyle(Theme.muted)
    }
}
