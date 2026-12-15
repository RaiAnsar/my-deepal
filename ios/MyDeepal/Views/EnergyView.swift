import Charts
import DeepalKit
import SwiftUI

private enum EnergyFilter: String, CaseIterable {
    case drives = "Drives", electric = "EV only", charges = "Charging"

    func includes(_ visit: EnergyVisit) -> Bool {
        switch self {
        case .drives: visit.kind == .drive
        case .electric: visit.evOnly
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
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 18) {
            layout {
                figure(filter == .charges ? "Battery added" : "Battery used", log.amount(points))
                if let cost = log.money(points) { figure("Est. cost", cost) }
            }
            if weekly {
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
            Label(filter == .charges ? "No charges recorded" : (filter == .electric ? "No EV-only drives marked" : "No drives recorded"),
                  systemImage: filter == .charges ? "powerplug" : "car.side")
        } description: {
            Text(filter == .electric ? "Open a drive and mark it EV only if the petrol engine stayed off." :
                    "Choose another date or check back after the service records your next \(filter == .charges ? "charge" : "drive").")
        } actions: {
            if filter == .electric { Button("View drives") { filter = .drives } }
        }
    }

    private func visitList(_ visits: [EnergyVisit]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(visits.count) " + (filter == .charges ? (visits.count == 1 ? "charge" : "charges") : (visits.count == 1 ? "drive" : "drives")))
                .font(.headline).padding(.leading, 4)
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
    }

    private func visitRow(_ visit: EnergyVisit) -> some View {
        let amount = visit.points(in: period)
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) : AnyLayout(HStackLayout(spacing: 8))
        return HStack(spacing: 12) {
            Image(systemName: visit.kind == .charge ? "powerplug.fill" : (visit.evOnly ? "bolt.car.fill" : "car.side.fill"))
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(visit.start.formatted(.dateTime.weekday().hour().minute())).font(.subheadline.bold())
                    Text(visit.caption)
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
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
                    Text("One reading").font(.footnote).foregroundStyle(Theme.muted)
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
            if filter == .drives {
                Text("Drives are power-on sessions. Open a drive to mark it EV only. The car doesn’t report petrol use in history.")
            }
            Text("Estimates use net battery change. They exclude charging losses and petrol. Overnight visits split across days. Partial visits include only observed readings.")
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
            if let distance { parts.append(kmText(distance)) }
            else { parts.append(batteryLabel) }
        }
        if partial { parts.append("Partial") }
        return parts.joined(separator: " · ")
    }

    var batteryLabel: String {
        hasMeasurement ? Format.percent(initial) + " → " + Format.percent(final) : Format.percent(final)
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

private struct VisitDetail: View {
    let energy: EnergyModel
    let id: Int
    var body: some View {
        Form {
            if let visit = energy.visits.first(where: { $0.id == id }) {
                Section(visit.kind == .charge ? "Charging visit" : "Drive") {
                    LabeledContent("First reading", value: visit.start.formatted(date: .abbreviated, time: .shortened))
                    if visit.end > visit.start {
                        LabeledContent("Last reading", value: visit.end.formatted(date: .abbreviated, time: .shortened))
                    }
                    LabeledContent("Battery", value: visit.batteryLabel)
                    if let km = visit.distance { LabeledContent("Distance", value: kmText(km)) }
                    if let mode = visit.chargingMode { LabeledContent("Charger", value: mode == .chargingDC ? "DC" : "AC") }
                    if visit.partial { Text("This visit is in progress or has incomplete readings.").foregroundStyle(Theme.warn) }
                }
                if visit.hasMeasurement {
                    Section("Full visit estimate") {
                        LabeledContent(visit.kind == .charge ? "Added" : "Used", value: energy.log.amount(visit.points))
                        if let cost = energy.log.money(visit.points) { LabeledContent("Electricity", value: cost) }
                        if let distance = visit.distance, distance > 0, let rate = energy.log.rate, !visit.partial {
                            LabeledContent("Per 100 km", value: energy.log.amount(visit.points * 100 / distance))
                            if let cost = rate.cost(points: visit.points / distance) {
                                LabeledContent("Cost per km", value: cost.formatted(.currency(code: rate.currency)))
                            }
                        }
                    }
                } else {
                    Text("Estimating energy needs at least two battery readings.")
                }
                if visit.kind == .drive {
                    Section {
                        Toggle("EV only", isOn: Binding(get: { visit.evOnly }, set: { energy.markEV(visit, enabled: $0) }))
                    } footer: {
                        Text("Mark this drive if the petrol engine stayed off. Only marked drives appear under EV only.")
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
