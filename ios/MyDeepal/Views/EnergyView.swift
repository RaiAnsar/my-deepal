import Charts
import DeepalKit
import SwiftUI

private enum EnergyFilter: String, CaseIterable {
    case drives = "Drives", electric = "EV only", charges = "Charging"

    func includes(_ visit: EnergyVisit) -> Bool {
        switch self {
        case .drives: visit.kind == .drive
        case .electric: visit.includedInEV
        case .charges: visit.kind == .charge
        }
    }
}

private extension EnergyLog {
    func amount(_ points: Double) -> String {
        if let rate { return rate.kWh(points: points).formatted(.number.precision(.fractionLength(0...2))) + " kWh" }
        return points.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }

    func money(_ points: Double) -> String? {
        guard let rate, let cost = rate.cost(points: points) else { return nil }
        return cost.formatted(.currency(code: rate.currency))
    }
}

private func kmText(_ km: Double) -> String { km.formatted(.number.precision(.fractionLength(0...1))) + " km" }

struct EnergyView: View {
    let model: CarModel
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.scenePhase) private var phase
    @State private var date = Date.now
    @State private var weekly = true
    @State private var filter: EnergyFilter = .drives
    @State private var showRate = false
    @State private var showCalendar = false
    @State private var followingToday = true

    private var energy: EnergyModel { model.energy }
    private var log: EnergyLog { energy.log }
    private var component: Calendar.Component { weekly ? .weekOfYear : .day }
    private var period: DateInterval {
        calendar.dateInterval(of: component, for: date) ?? DateInterval(start: date, duration: 86400)
    }
    private var oldest: Date { calendar.date(byAdding: .day, value: -180, to: .now) ?? .now }
    private var title: String {
        if weekly {
            let end = period.end.addingTimeInterval(-1)
            return period.start.formatted(.dateTime.month(.abbreviated).day()) + " – " + end.formatted(.dateTime.month(.abbreviated).day())
        }
        return calendar.isDateInToday(date) ? "Today" : date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
    private var tint: Color { filter == .charges ? Theme.charging : Color.accentColor }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if !model.isConfigured {
                        ContentUnavailableView("Set up your car", systemImage: "car.side", description: Text("Add your service in Car settings to load energy history."))
                    } else {
                        if let battery = model.state?.battery {
                            NavigationLink { ChargingView(model: model) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "bolt.car.fill").font(.title2).foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Charging").font(.headline)
                                        Text(Format.chargeStateWords(battery)).font(.subheadline).foregroundStyle(Theme.muted)
                                        Text((model.loadError == nil ? "" : "Saved · ") + Format.updatedAgo(model.state?.updatedAt))
                                            .font(.caption)
                                            .foregroundStyle(model.loadError != nil || Format.isStale(model.state?.updatedAt) ? Theme.warn : Theme.muted)
                                    }
                                    Spacer()
                                    if let limit = battery.limitPercent {
                                        VStack(alignment: .trailing, spacing: 2) {
                                            Text("Limit \(limit)%").font(.subheadline)
                                            if battery.limitReportedAt != model.state?.updatedAt || battery.limitReportedAt == nil {
                                                Text(battery.limitReportedAt.map { Format.updatedAgo($0) } ?? "Time unknown")
                                                    .font(.caption).foregroundStyle(Theme.muted)
                                            }
                                        }
                                    }
                                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Theme.muted)
                                }.card(padding: 14)
                            }.buttonStyle(.plain)
                        }
                        controls
                        if let error = energy.error {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("History couldn’t refresh", systemImage: "wifi.exclamationmark").bold()
                                Text(error)
                                if !energy.visits.isEmpty { Text("Showing saved visits.") }
                                Button("Retry") { Task { await energy.refresh(force: true) } }
                            }
                            .font(.subheadline)
                            .card(borderTint: Theme.warn)
                        }
                        if let error = energy.storageError { Text(error).foregroundStyle(Theme.warn) }
                        if energy.loading && log.readings.isEmpty {
                            ProgressView("Loading history…").padding(.top, 40)
                        } else {
                            let visible = energy.visits.filter { filter.includes($0) && $0.overlaps(period) }
                            if visible.contains(where: \.hasMeasurement) { summary(visible) }
                            if filter == .drives, let mileage = log.mileage(in: period) {
                                mileageRow(mileage)
                            }
                            if filter == .drives {
                                refuels
                            }
                            if log.rate?.price == nil { rateLink }
                            if visible.isEmpty {
                                empty
                            } else {
                                visitList(visible)
                                explanation
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Energy")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showRate = true } label: {
                        Label("Electricity cost", systemImage: "slider.horizontal.3")
                    }.disabled(!model.isConfigured)
                }
            }
            .refreshable { await energy.refresh(force: true) }
            .onChange(of: phase) { _, value in
                if value == .active && followingToday { date = .now }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                if followingToday { date = .now }
            }
            .sheet(isPresented: $showRate) { ElectricitySettings(energy: energy) }
            .sheet(isPresented: $showCalendar) {
                NavigationStack {
                    DatePicker("Date", selection: $date, in: calendar.startOfDay(for: oldest)...Date.now, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .padding()
                        .navigationTitle(weekly ? "Choose a week" : "Choose a day")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showCalendar = false }
                            }
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Today") { date = .now; showCalendar = false }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
                .appAppearance()
            }
            .onChange(of: date) { _, value in followingToday = calendar.isDateInToday(value) }
            #if DEBUG
            .task {
                guard AppEnvironment.isFixtureMode else { return }
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-fixtureCharges") { filter = .charges }
                if args.contains("-fixtureEV") { filter = .electric }
                if args.contains("-fixtureDay") { weekly = false }
                if args.contains("-fixtureRate") { showRate = true }
            }
            #endif
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Picker("Activity", selection: $filter) {
                ForEach(EnergyFilter.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
            }
            .pickerStyle(.segmented)
            let layout = size >= .xLarge ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Picker("Period", selection: $weekly) {
                    Text("Day").tag(false)
                    Text("Week").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: size >= .xLarge ? .infinity : 134)
                HStack(spacing: 0) {
                    periodStep(-1)
                    Button { showCalendar = true } label: {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    periodStep(1)
                }
            }
        }
    }

    private func periodStep(_ offset: Int) -> some View {
        Button {
            if let next = calendar.date(byAdding: component, value: offset, to: date) {
                date = min(.now, max(oldest, next))
            }
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(offset < 0 ? period.start <= oldest : period.end > .now)
        .accessibilityLabel(offset < 0 ? (weekly ? "Previous week" : "Previous day") : (weekly ? "Next week" : "Next day"))
    }

    private func summary(_ visits: [EnergyVisit]) -> some View {
        let points = visits.reduce(0) { $0 + $1.points(in: period) }
        let recovered = visits.filter { $0.gap != nil }
        let incomplete = recovered.contains { !$0.hasMeasurement }
        let unavailable = incomplete && points == 0
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 18) {
            layout {
                let label = recovered.isEmpty ? "Battery used" : "Est. battery use"
                figure(filter == .charges ? "Battery added" : label, unavailable ? "Unknown" : log.amount(points))
                if let cost = log.money(points) { figure("Est. cost", unavailable ? "—" : cost) }
            }
            if filter == .electric {
                let count = visits.filter(\.likelyEV).count
                if count > 0 {
                    Label(count == 1 ? "Includes 1 likely EV drive" : "Includes \(count) likely EV drives", systemImage: "bolt.car")
                        .font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                }
            }
            if !recovered.isEmpty {
                let distance = recovered.compactMap(\.distance).reduce(0, +)
                Label(kmText(distance) + " recovered from odometer readings", systemImage: "road.lanes")
                    .font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                if incomplete {
                    Text("Some recovered distance has no battery drop. Totals exclude those intervals.")
                        .font(.footnote).foregroundStyle(Theme.warn)
                }
            }
            if weekly && !unavailable {
                WeekChart(start: period.start, visits: visits, log: log, tint: tint) { day in
                    date = day
                    weekly = false
                }
            }
            if let rate = log.rate, let amount = rate.price {
                HairlineDivider()
                Button { showRate = true } label: {
                    HStack {
                        Text(rate.currency + " " + amount.formatted(.number.precision(.fractionLength(0...8))) + " / kWh")
                        Spacer()
                        Text("Edit rate")
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .font(.footnote.weight(.medium))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .padding(.vertical, -10)
            }
        }
        .monospacedDigit()
        .card(padding: 18)
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.subheadline).foregroundStyle(Theme.muted)
            Text(value)
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.62)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func mileageRow(_ m: EnergyLog.Mileage) -> some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Label("Odometer", systemImage: "road.lanes").font(.subheadline.weight(.semibold))
                Text(kmText(m.first) + " → " + kmText(m.latest))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let distance = m.distance {
                VStack(alignment: size >= .xxLarge ? .leading : .trailing, spacing: 4) {
                    Text(kmText(distance)).font(.headline)
                        Text("Since " + m.firstAt.formatted(weekly ? .dateTime.weekday().hour().minute() : .dateTime.hour().minute()))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            } else {
                Text(m.first == m.latest ? "First reading" : "Check readings").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .monospacedDigit()
        .card()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var refuels: some View {
        let stops = log.possibleRefuels(in: period)
        if !stops.isEmpty {
            VStack(spacing: 10) {
                ForEach(stops) { stop in
                    if stop.id != stops.first?.id { HairlineDivider() }
                    let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
                    layout {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("Possible refuel", systemImage: "fuelpump").font(.subheadline.weight(.semibold))
                            Text("Detected " + stop.id.formatted(.dateTime.weekday().hour().minute()))
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(stop.before)% → \(stop.after)%").font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }.card(padding: 14)
        }
    }

    private var rateLink: some View {
        Button { showRate = true } label: {
            HStack {
                Label(log.rate == nil ? "Set battery size and price" : "Set electricity price", systemImage: "bolt.fill")
                Spacer()
                Image(systemName: "chevron.right")
            }
            .font(.subheadline.weight(.semibold))
            .card()
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(filter == .charges ? "No charges recorded" : (filter == .electric ? "No EV drives identified" : "No drives recorded"),
                  systemImage: filter == .charges ? "powerplug" : "car.side")
        } description: {
            Text(filter == .electric ? "Drives with steady fuel and a battery drop can appear here automatically. You can also confirm EV only in a drive’s details." :
                    "Choose another date or check back after the service records your next \(filter == .charges ? "charge" : "drive").")
        } actions: {
            if filter == .electric { Button("View drives") { filter = .drives } }
        }
    }

    private func visitList(_ visits: [EnergyVisit]) -> some View {
        let hasRecovery = visits.contains { $0.gap != nil }
        // Keep stationary and one-reading power sessions accessible without
        // letting them obscure the mileage we recovered.
        let other = visits.filter {
            hasRecovery && (($0.distance == nil && !$0.hasMeasurement) || ($0.distance == 0 && $0.points == 0))
        }
        let otherIDs = Set(other.map(\.id))
        let primary = visits.filter { !otherIDs.contains($0.id) }
        let count = "\(visits.count) " + (filter == .charges ? (visits.count == 1 ? "charge" : "charges") : (visits.count == 1 ? "drive" : "drives"))
        return VStack(alignment: .leading, spacing: 10) {
            Text(hasRecovery ? "Drive history" : count).font(.headline).padding(.leading, 4)
            visitRows(primary)
            if !other.isEmpty {
                DisclosureGroup("Other power sessions (\(other.count))") {
                    visitRows(other)
                }
                .font(.subheadline.weight(.medium)).padding(.horizontal, 4)
            }
        }
    }

    private func visitRows(_ visits: [EnergyVisit]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(visits) { visit in
                if visit.id != visits.first?.id { HairlineDivider() }
                NavigationLink {
                    VisitDetail(energy: energy, id: visit.id)
                } label: {
                    visitRow(visit)
                }
                .buttonStyle(.plain)
            }
        }
        .card(padding: 0)
    }

    private func visitRow(_ visit: EnergyVisit) -> some View {
        let amount = visit.points(in: period)
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) : AnyLayout(HStackLayout(spacing: 8))
        return HStack(spacing: 12) {
            Image(systemName: visit.kind == .charge ? "powerplug.fill" : (visit.includedInEV ? "bolt.car.fill" : "car.side.fill"))
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    if visit.gap != nil {
                        Text("Recovered · " + visit.end.formatted(.dateTime.weekday().day().month(.abbreviated)))
                            .font(.subheadline.bold())
                    } else {
                        Text(visit.start.formatted(.dateTime.weekday().hour().minute())).font(.subheadline.bold())
                    }
                    Text(visit.caption)
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                    if visit.gap != nil {
                        Text(visit.batteryLabel).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if visit.hasMeasurement {
                    VStack(alignment: size >= .xxLarge ? .leading : .trailing, spacing: 4) {
                        Text(log.amount(amount)).font(.subheadline.weight(.semibold))
                        if let cost = log.money(amount) {
                            Text(cost).font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                } else {
                    Text(visit.gap == nil ? "One reading" : "Energy unknown").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Theme.muted)
        }
        .monospacedDigit()
        .padding(16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 6) {
            if filter != .charges {
                Text("Likely EV means the fuel gauge stayed steady as the battery fell. Small fuel use or stops between reports can go undetected. Open a drive to correct it.")
            }
            Text("Estimates use net battery change and exclude charging losses and petrol. Recorded visits split across days. Recovered distance counts on the day it was reported.")
        }
        .font(.footnote).foregroundStyle(Theme.muted).padding(.horizontal, 4)
    }
}

private extension EnergyVisit {
    var caption: String {
        var parts: [String] = []
        if kind == .charge {
            if let chargingMode { parts.append(chargingMode == .chargingDC ? "DC" : "AC") }
            parts.append(batteryLabel)
        } else {
            if evOnly { parts.append("EV only") }
            else if mode == .fuel { parts.append("Used fuel") }
            else if let status = fuel?.status, status != .insufficient { parts.append(status.title) }
            if let distance { parts.append(kmText(distance)) }
            else { parts.append(batteryLabel) }
        }
        if partial { parts.append("Partial") }
        return parts.joined(separator: " · ")
    }

    var batteryLabel: String {
        hasMeasurement || gap != nil ? Format.percent(initial) + " → " + Format.percent(final) : Format.percent(final)
    }
}

private struct WeekChart: View {
    let start: Date
    let visits: [EnergyVisit]
    let log: EnergyLog
    let tint: Color
    let select: (Date) -> Void
    @Environment(\.calendar) private var calendar
    @State private var selected: Date?

    private struct Day: Identifiable {
        var id: Date
        var points: Double
        var value: Double
    }

    private var days: [Day] {
        (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start),
                  let day = calendar.dateInterval(of: .day, for: date) else { return nil }
            let points = visits.reduce(0) { $0 + $1.points(in: day) }
            return Day(id: date, points: points, value: log.rate?.kWh(points: points) ?? points)
        }
    }

    var body: some View {
        Chart(days) { day in
            BarMark(x: .value("Day", day.id, unit: .day), y: .value(log.rate == nil ? "%" : "kWh", day.value), width: .ratio(0.58))
                .foregroundStyle(tint)
                .cornerRadius(5)
                .accessibilityLabel(day.id.formatted(.dateTime.weekday(.wide)))
                .accessibilityValue(log.amount(day.points))
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .chartXSelection(value: $selected)
        .onChange(of: selected) { _, day in
            if let day, day <= Date.now { select(day) }
        }
        .frame(height: 148)
    }
}

private extension DriveFuel.Status {
    var title: String {
        switch self {
        case .steady: "Likely EV"
        case .changed: "Fuel changed"
        case .engine: "Engine reported"
        case .possibleRefuel: "Possible refuel"
        case .insufficient: "Uncertain"
        }
    }

    var reason: String {
        switch self {
        case .steady: "The battery fell, fuel stayed steady and no report showed the engine running. The gauge can miss small amounts of fuel."
        case .changed: "The fuel gauge changed during this drive. Even a small change rules out automatic EV detection."
        case .engine: "The car reported the petrol engine running during this interval."
        case .possibleRefuel: "Fuel rose by at least 5 percentage points. A refill can hide fuel used along the way."
        case .insufficient: "Automatic detection needs fresh readings across a completed drive, a battery drop and no charging."
        }
    }
}

private struct VisitDetail: View {
    let energy: EnergyModel
    let id: EnergyVisit.ID
    var body: some View {
        Form {
            if let visit = energy.visits.first(where: { $0.id == id }) {
                Section(visit.kind == .charge ? "Charging visit" : (visit.gap == nil ? "Drive" : "Recovered drive")) {
                    LabeledContent("First reading", value: visit.start.formatted(date: .abbreviated, time: .shortened))
                    if visit.end > visit.start {
                        LabeledContent("Last reading", value: visit.end.formatted(date: .abbreviated, time: .shortened))
                    }
                    LabeledContent("Battery", value: visit.batteryLabel)
                    if let gap = visit.gap {
                        LabeledContent("Odometer", value: kmText(gap.firstKm) + " → " + kmText(gap.lastKm))
                    }
                    if let km = visit.distance { LabeledContent("Distance", value: kmText(km)) }
                    if let mode = visit.chargingMode { LabeledContent("Charger", value: mode == .chargingDC ? "DC" : "AC") }
                    if visit.partial { Text("This visit is in progress or has incomplete readings.").foregroundStyle(Theme.warn) }
                    if visit.gap != nil {
                        Text("The odometer changed between reports. This interval may include several trips. Parked use or charging can affect the estimate.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                if visit.hasMeasurement {
                    Section(visit.gap == nil ? "Full visit estimate" : "Estimate between readings") {
                        LabeledContent(visit.kind == .charge ? "Added" : "Used", value: energy.log.amount(visit.points))
                        if let cost = energy.log.money(visit.points) { LabeledContent("Electricity", value: cost) }
                        if let distance = visit.distance, distance > 0, let rate = energy.log.rate, !visit.partial {
                            LabeledContent("Per 100 km", value: energy.log.amount(visit.points * 100 / distance))
                            if let cost = rate.cost(points: visit.points / distance) {
                                LabeledContent("Cost per km", value: cost.formatted(.currency(code: rate.currency)))
                            }
                        }
                    }
                } else if visit.gap != nil {
                    Text("Battery level stayed the same or increased. Only distance is available.")
                } else {
                    Text("Estimating energy needs at least two battery readings.")
                }
                if let fuel = visit.fuel {
                    Section {
                        if let first = fuel.first, let last = fuel.last, visit.start != visit.end || first != last {
                            LabeledContent("Fuel gauge", value: "\(first)% → \(last)%")
                        }
                        LabeledContent("Detected", value: fuel.status.title)
                        Picker("Drive mode", selection: Binding(get: { visit.mode }, set: { energy.setMode(visit, $0) })) {
                            Text("Automatic").tag(EnergyVisit.Mode.automatic)
                            Text("EV only").tag(EnergyVisit.Mode.electric)
                            Text("Used fuel").tag(EnergyVisit.Mode.fuel)
                        }
                    } header: {
                        Text("Fuel and drive mode")
                    } footer: {
                        Text(fuel.status.reason + " Your choice overrides detection for this drive.")
                    }
                }
                if let error = energy.storageError { Text(error).foregroundStyle(Theme.warn) }
            } else {
                Text("This visit is no longer in the saved log.")
            }
        }
        .monospacedDigit()
        .navigationTitle("Visit details")
        .navigationBarTitleDisplayMode(.inline)
    }
}
