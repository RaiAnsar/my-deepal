import DeepalKit
import SwiftUI

struct ChargingView: View {
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    let model: CarModel
    @State private var selectedLimit: Double?
    @State private var start = Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: .now) ?? Date()
    @State private var end = Calendar.current.date(bySettingHour: 6, minute: 0, second: 0, of: .now) ?? Date()
    @State private var stopAtTime = true
    @State private var confirmation: Confirmation?
    @State private var feedback: (text: String, ok: Bool)?
    @Environment(\.dynamicTypeSize) private var size

    private var battery: ServiceState.Battery? { model.state?.battery }
    private var limit: Double {
        selectedLimit ?? (Double(max(60, min(100, battery?.limitPercent ?? 80))) / 5).rounded() * 5
    }
    private var listed: Bool { model.state?.supports(.chargeLimit) == true }
    private var busy: Bool { model.isBusy("battery") }
    private var timeZone: String {
        let offset = TimeZone.current.secondsFromGMT() / 60
        return String(format: "GMT%@%02d:%02d", offset < 0 ? "-" : "+", abs(offset) / 60, abs(offset) % 60)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                TimelineView(.periodic(from: .now, by: 30)) { context in overview(at: context.date) }
                if let feedback {
                    Label(feedback.text, systemImage: feedback.ok ? "info.circle" : "exclamationmark.triangle")
                        .foregroundStyle(feedback.ok ? Theme.muted : Theme.warn).font(.subheadline)
                }
                if busy { ProgressView("Waiting for the car…") }
                limitControls
                immediate
                schedule.disabled(busy || model.state?.session != .ok)
            }
            .padding(16)
        }
        .toolbar(.hidden, for: .tabBar)
        .navigationTitle("Charging")
        .navigationBarTitleDisplayMode(.inline)
        .background(DashboardBackground().ignoresSafeArea())
        .refreshable { await model.load(foreground: true) }
        .onChange(of: battery?.limitPercent) { _, reported in
            if let reported, selectedLimit == Double(reported) { selectedLimit = nil }
        }
        .confirmationDialog(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), titleVisibility: .visible, presenting: confirmation) { item in
            Button(item.actionTitle) {
                feedback = nil
                Task { feedback = await model.run(item.command, key: "battery") }
            }
        } message: { item in Text(item.message) }
    }

    private func overview(at date: Date) -> some View {
        let active = model.loadError == nil && model.state?.showsChargeFlow(at: date) == true
        let old = model.loadError != nil || model.state?.session != .ok ||
            (model.state?.updatedDate ?? .distantFuture) > date || Format.isStale(model.state?.updatedAt, now: date)
        let summary = VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(battery?.percent.map(Format.percent) ?? "—")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                    if let km = battery?.rangeKm { Text("\(Format.km(km)) electric").font(.subheadline) }
                    Text(old ? "Last report · " + Format.chargeStateWords(battery) : Format.chargeStateWords(battery)).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                if size < .accessibility1 {
                    VehicleArtwork(openings: model.state?.openings)
                        .frame(maxWidth: 172)
                        .layoutPriority(-1)
                }
            }
            if let percent = battery?.percent {
                ProgressView(value: min(max(percent, 0), 100), total: 100).tint(Theme.charging)
                    .accessibilityLabel("Battery")
            }
            if active {
                let metrics = [
                    battery?.currentA.flatMap { $0 > 0 ? $0.formatted(.number.precision(.fractionLength(1))) + " A" : nil },
                    battery?.minutesToFull.flatMap { $0 > 0 ? Format.duration(minutes: $0) + " to full" : nil }
                ].compactMap { $0 }
                if !metrics.isEmpty { Text(metrics.joined(separator: " · ")).font(.subheadline.bold()) }
            }
            Text(Format.updatedAgo(model.state?.updatedAt, now: date)).font(.caption)
                .foregroundStyle(old ? Theme.warn : Theme.muted)
        }
        return Group {
            if theme == .signature {
                summary.padding(18).foregroundStyle(.white).environment(\.colorScheme, .dark)
                    .background(LinearGradient(colors: [Color(red: 0, green: 0.45, blue: 0.43), Color(red: 0, green: 0.17, blue: 0.2)], startPoint: .topTrailing, endPoint: .bottomLeading), in: .rect(cornerRadius: 20))
            } else { summary.card() }
        }
    }

    private var immediate: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Start or stop now", systemImage: "power").font(.headline)
            Text("Use the car or the official app where supported. Signing in there can sign you out here.")
                .font(.subheadline).foregroundStyle(Theme.muted)
            Link("DEEPAL in the App Store ↗", destination: URL(string: "https://apps.apple.com/app/id6470448434")!)
                .frame(minHeight: 44)
        }.frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private var limitControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(listed ? "Charge limit" : "Plan a charge", systemImage: "battery.75percent").font(.headline)
                Spacer()
                Text("\(Int(limit))%").font(.title2.bold()).monospacedDigit()
            }
            if listed || battery?.limitPercent != nil {
                LabeledContent("Reported limit", value: battery?.limitPercent.map { "\($0)%" } ?? "Unavailable")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                if let timestamp = battery?.limitReportedAt, timestamp != model.state?.updatedAt {
                    Text("Limit " + Format.updatedAgo(timestamp)).font(.caption).foregroundStyle(Theme.muted)
                }
            }
            HStack {
                Text("60%")
                Slider(value: Binding(get: { limit }, set: { value in
                    selectedLimit = Int(value) == battery?.limitPercent ? nil : value
                }), in: 60...100, step: 5)
                    .accessibilityLabel(listed ? "Requested charge limit" : "Estimate to target")
                    .accessibilityValue("\(Int(limit))%")
                Text("100%")
            }.font(.caption).monospacedDigit()
            estimate
            if listed {
                sendLimit
            } else {
                Text("Estimate only. This car hasn’t reported support for a remote limit. Moving the slider won’t stop charging.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                if !ConfigStore.isCommunity {
                    DisclosureGroup("Experimental charge limit") { sendLimit.padding(.top, 10) }
                }
            }
        }.card()
    }

    @ViewBuilder private var estimate: some View {
        if let percent = battery?.percent, (0...100).contains(percent) {
            if percent >= limit {
                Text("Last reported level is already at or above this target.").font(.subheadline)
            } else if let rate = model.energy.log.rate,
                      let amount = rate.chargeEstimate(from: percent, to: Int(limit), dc: battery?.chargeState == .chargingDC) {
                let kWh = amount.kWh.formatted(.number.precision(.fractionLength(0...2))) + " kWh"
                Text([kWh, amount.cost?.formatted(.currency(code: rate.currency))].compactMap { $0 }.joined(separator: " · "))
                    .font(.headline).monospacedDigit()
                Text("Estimate from \(Format.percent(percent)) before charging losses." +
                     (battery?.chargeState == .chargingDC ? " DC rate." : " Standard rate.") +
                     (amount.cost == nil ? " Set a price in Energy for cost." : ""))
                    .font(.footnote).foregroundStyle(Theme.muted)
            } else {
                Text("Set battery size and electricity rate in Energy for estimates.").font(.footnote).foregroundStyle(Theme.muted)
            }
        } else {
            Text("Waiting for a battery reading to estimate energy.").font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    private var sendLimit: some View {
        Button {
            confirmation = Confirmation(title: "Set charge limit to \(Int(limit))%?",
                message: listed ? "The car may stop charging at this level. Verify the reported limit after sending." :
                    "Your car doesn’t list this feature and may ignore it. Verify the limit in the car.",
                actionTitle: "Send to car", command: .chargeLimit(percent: Int(limit), experimental: !listed), key: "battery")
        } label: { Text("Set limit to \(Int(limit))%").frame(maxWidth: .infinity) }
        .buttonStyle(.borderedProminent)
        // A cached limit can match the desired value after the car has changed.
        .disabled(busy || model.state?.session != .ok)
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
