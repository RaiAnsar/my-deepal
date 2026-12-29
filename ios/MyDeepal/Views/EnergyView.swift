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

extension EnergyLog {
    func amount(_ points: Double) -> String {
        if let rate { return rate.kWh(points: points).formatted(.number.precision(.fractionLength(0...2))) + " kWh" }
        return points.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }

    func money(_ cost: Decimal?) -> String? {
        guard let cost, let rate else { return nil }
        return cost.formatted(.currency(code: rate.currency))
    }

    func fuelAmount(_ points: Double) -> String {
        if let litres = rate?.litres(points: points) {
            return litres.formatted(.number.precision(.fractionLength(0...2))) + " L"
        }
        return points.formatted(.number.precision(.fractionLength(0...1))) + "% of tank"
    }

    func petrolMoney(_ points: Double) -> String? {
        guard let rate, let cost = rate.petrolCost(points: points) else { return nil }
        return cost.formatted(.currency(code: rate.currency))
    }
}

private func kmText(_ km: Double) -> String { km.formatted(.number.precision(.fractionLength(0...1))) + " km" }

struct EnergyView: View {
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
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
    @State private var narrowContent = false

    private var energy: EnergyModel { model.energy }
    private var log: EnergyLog { energy.log }
    private var batteryOnly: Bool { model.batteryOnly }
    private var activities: [EnergyFilter] { EnergyFilter.allCases.filter { !batteryOnly || $0 != .electric } }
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
    private var tint: Color { filter == .charges ? Theme.charging : theme.accent }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if !model.isConfigured {
                        ContentUnavailableView("Set up your car", systemImage: "car.side", description: Text("Add your service in Car settings to load energy history."))
                    } else {
                        if let battery = model.state?.battery {
                            batteryCard(battery)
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
                            if visible.contains(where: { $0.hasMeasurement || $0.fuelPoints != nil }) { summary(visible) }
                            if filter == .drives, let mileage = log.mileage(in: period), !visible.isEmpty || mileage.first != mileage.latest {
                                mileageRow(mileage)
                            }
                            if !batteryOnly && filter == .drives {
                                refuels
                            }
                            if visible.isEmpty {
                                if energy.error == nil && energy.storageError == nil { empty }
                            } else {
                                visitList(visible)
                                explanation
                            }
                            purchaseAverages
                            if log.rate?.price == nil || (!batteryOnly && filter == .drives && (log.rate?.tankCapacity == nil || log.rate?.fuelPrice == nil)) { rateLink }
                        }
                    }
                }
                .onGeometryChange(for: Bool.self) { geometry in
                    // Period picker, two 44-point arrows and a full weekly date range.
                    geometry.size.width < 350
                } action: { narrowContent = $0 }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(DashboardBackground().ignoresSafeArea())
            .navigationTitle("Energy")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showRate = true } label: {
                        Label("Energy costs", systemImage: "slider.horizontal.3")
                    }.disabled(!model.isConfigured)
                }
            }
            .refreshable {
                await model.load(foreground: true)
                await energy.refresh(force: true)
            }
            .task(id: phase) {
                // Re-read the service cache while this tab is visible, including a cold start here.
                if phase == .active { await model.pollWhileVisible() }
            }
            .onChange(of: batteryOnly, initial: true) { _, electric in
                if electric && filter == .electric { filter = .drives }
            }
            .onChange(of: phase) { _, value in
                if value == .active && followingToday { date = .now }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                if followingToday { date = .now }
            }
            .sheet(isPresented: $showRate) { ElectricitySettings(energy: energy, state: model.state) }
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

    private func batteryCard(_ battery: ServiceState.Battery) -> some View {
        let stacked = narrowContent || size >= .xxLarge || theme.separateControls
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 15))
        return NavigationLink { ChargingView(model: model) } label: {
            TimelineView(.periodic(from: .now, by: 30)) { clock in
                let saved = model.loadError != nil || Format.isStale(model.state?.updatedAt, now: clock.date)
                let charging = model.state?.isCharging == true
                let accent = saved ? Theme.muted : (charging ? Theme.charging : Color.accentColor)
                HStack(spacing: 8) {
                    layout {
                        if let percent = battery.percent, (0...100).contains(percent) {
                            if theme.separateControls || size.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Battery").font(.subheadline).foregroundStyle(Theme.muted)
                                    Text(Format.percent(percent))
                                        .font(.largeTitle.bold())
                                    ProgressView(value: percent, total: 100).tint(accent)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Battery " + Format.percent(percent))
                            } else {
                                ZStack {
                                    Circle().stroke(Theme.well, lineWidth: 5)
                                    Circle().trim(from: 0, to: percent / 100)
                                        .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                    Text(Format.percent(percent)).font(.headline).lineLimit(1)
                                        .minimumScaleFactor(0.6).padding(6)
                                }
                                .frame(width: stacked ? 86 : 64, height: stacked ? 86 : 64)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Battery " + Format.percent(percent))
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Format.chargeStateWords(battery)).font(.headline)
                            if !saved && charging, let minutes = battery.minutesToFull, minutes > 0 {
                                Text(Format.duration(minutes: minutes) + " to full").font(.subheadline).foregroundStyle(accent)
                            } else if let km = battery.rangeKm {
                                Text(Format.km(km) + " electric range").font(.subheadline).foregroundStyle(Theme.muted)
                            }
                            if let limit = battery.limitPercent {
                                let when = battery.limitReportedAt == model.state?.updatedAt && battery.limitReportedAt != nil
                                    ? "" : " · " + (battery.limitReportedAt.map { Format.updatedAgo($0, now: clock.date) } ?? "Time unknown")
                                Text("Limit \(limit)%" + when).font(.footnote).foregroundStyle(Theme.muted)
                            }
                            Text((saved ? "Saved · " : "") + Format.updatedAgo(model.state?.updatedAt, now: clock.date))
                                .font(.caption).foregroundStyle(saved ? Theme.warn : Theme.muted)
                        }
                    }
                    if theme.separateControls && !narrowContent && size < .xxLarge {
                        VehicleArtwork(openings: model.state?.openings)
                            .frame(width: 104)
                    } else {
                        Spacer(minLength: 0)
                    }
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Theme.muted)
                }
                .monospacedDigit().card(padding: 16)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens charging settings")
    }

    private var controls: some View {
        VStack(spacing: 10) {
            DashboardPicker(label: "Activity", options: activities, selection: $filter) { $0.rawValue }
            let stacked = narrowContent || size >= .xLarge
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                DashboardPicker(label: "Period", options: [false, true], selection: $weekly) { $0 ? "Week" : "Day" }
                    .frame(maxWidth: stacked ? .infinity : 134)
                HStack(spacing: 0) {
                    periodStep(-1)
                    Button { showCalendar = true } label: {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityHint("Opens the calendar")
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
        let drawn = visits.reduce(0) { $0 + $1.batteryDraw(in: period) }
        let gained = visits.reduce(0) { $0 + $1.batteryGain(in: period) }
        let fuel = visits.compactMap { $0.fuelPoints(in: period) }
        let fuelTotal = fuel.reduce(0, +)
        let recovered = visits.filter { $0.gap != nil }
        let unavailable = !visits.contains(where: \.hasMeasurement)
        let incomplete = visits.contains { !$0.hasMeasurement || $0.partial }
        let fuelIncomplete = fuel.count != visits.count
        let electricCost = unavailable ? nil : (filter == .charges
            ? log.chargingCost(visits, in: period) : log.rate?.cost(points: points))
        let fuelCost = fuel.isEmpty ? nil : (fuelTotal == 0 ? Decimal.zero : log.rate?.petrolCost(points: fuelTotal))
        let completeCost = !incomplete && !fuelIncomplete && electricCost != nil && fuelCost != nil
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 18) {
            layout {
                figure(filter == .charges ? "Battery added" : "Net battery use", unavailable ? "Unknown" : log.amount(points))
                figure(batteryOnly || filter == .charges ? "Est. cost" : "Est. electricity", unavailable ? "—" : (log.money(electricCost) ?? "—"))
            }
            if !batteryOnly && filter == .drives {
                layout {
                    figure("Est. petrol used", fuel.isEmpty ? "Unknown" : log.fuelAmount(fuelTotal))
                    figure("Est. petrol cost", fuelCost.flatMap { cost in log.rate.map { cost.formatted(.currency(code: $0.currency)) } } ?? "—")
                }
                if let rate = log.rate, electricCost != nil || fuelCost != nil {
                    HairlineDivider()
                    figure(completeCost ? "Est. total cost" : "Known cost estimate",
                           ((electricCost ?? 0) + (fuelCost ?? 0)).formatted(.currency(code: rate.currency)))
                }
                if fuelIncomplete || incomplete {
                    Text("Some drives have incomplete readings. Costs cover the available observations.")
                        .font(.footnote).foregroundStyle(Theme.warn)
                } else if log.rate?.price == nil || (fuelTotal > 0 && fuelCost == nil) {
                    Text("Add your energy prices to calculate the full cost.")
                        .font(.footnote).foregroundStyle(Theme.warn)
                }
            }
            if filter == .charges {
                if !unavailable && electricCost == nil {
                    Text("Some charges need a price or a battery reading. Open a charge to review it.")
                        .font(.footnote).foregroundStyle(Theme.warn)
                }
                if visits.contains(where: { $0.charger(capacity: log.rate?.capacity) == .likelyDC }) {
                    Text("Likely DC means the battery gained more than 10 kW on average without a reported charger type.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            if filter != .charges && gained > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    LabeledContent("Observed battery drop", value: log.amount(drawn))
                    LabeledContent("Observed battery gain", value: log.amount(gained))
                    Text(batteryOnly ? "Battery gains can include regenerative braking." : "Battery gains may include energy from the petrol engine and braking.")
                        .foregroundStyle(Theme.muted)
                }
                .font(.footnote)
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
                if recovered.contains(where: { !$0.hasMeasurement }) {
                    Text("Some recovered distance has no measurable battery drop.")
                        .font(.footnote).foregroundStyle(Theme.warn)
                }
            }
            if weekly && !unavailable {
                if filter != .charges { Text("Net battery use by day").font(.footnote).foregroundStyle(Theme.muted) }
                WeekChart(start: period.start, visits: visits, log: log, tint: tint) { day in
                    date = day
                    weekly = false
                }
            }
            if let rate = log.rate, let amount = rate.price {
                HairlineDivider()
                Button { showRate = true } label: {
                    let rateLayout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
                    rateLayout {
                        VStack(alignment: .leading, spacing: 4) {
                            Text((filter == .charges ? "AC " : "") + rate.currency + " " + amount.formatted(.number.precision(.fractionLength(0...8))) + " / kWh")
                            if filter == .charges, let dc = rate.dcPrice {
                                Text("DC " + rate.currency + " " + dc.formatted(.number.precision(.fractionLength(0...8))) + " / kWh")
                            }
                            if !batteryOnly, filter == .drives, let petrol = rate.fuelPrice {
                                Text(rate.currency + " " + petrol.formatted(.number.precision(.fractionLength(0...8))) + " / L")
                            }
                        }
                        if size < .xxLarge { Spacer() }
                        Label("Edit rates", systemImage: "pencil")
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
                .lineLimit(size.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(size.isAccessibilitySize ? 1 : 0.62)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func mileageRow(_ m: EnergyLog.Mileage) -> some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Label("Odometer", systemImage: "road.lanes").font(.subheadline.weight(.semibold))
                Text(m.first == m.latest ? kmText(m.latest) : kmText(m.first) + " → " + kmText(m.latest))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let distance = m.distance, distance > 0 {
                VStack(alignment: size >= .xxLarge ? .leading : .trailing, spacing: 4) {
                    Text(kmText(distance)).font(.headline)
                    Text("Since " + m.firstAt.formatted(weekly ? .dateTime.weekday().hour().minute() : .dateTime.hour().minute()))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            } else {
                Text(m.first == m.latest ? (m.distance == nil ? "First reading" : "Unchanged") : "Check readings").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .monospacedDigit()
        .card()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var purchaseAverages: some View {
        let average = log.averagePrices(energy.visits)
        if let rate = log.rate, average.charge != nil || (!batteryOnly && average.fuel != nil) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Average purchase prices").font(.headline)
                if let price = average.charge {
                    LabeledContent("Charging", value: price.formatted(.currency(code: rate.currency)) + " / kWh")
                }
                if !batteryOnly, let price = average.fuel {
                    LabeledContent("Petrol", value: price.formatted(.currency(code: rate.currency)) + " / L")
                }
                Text("All saved purchases with a price, weighted by estimated kWh or litres. Drive estimates use standard rates.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }.card(padding: 14)
        }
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
                        VStack(alignment: size >= .xxLarge ? .leading : .trailing, spacing: 3) {
                            Text("\(stop.before)% → \(stop.after)%").font(.subheadline.weight(.semibold))
                            if log.rate?.tankCapacity != nil {
                                Text("Est. " + log.fuelAmount(Double(stop.after - stop.before)) + " added")
                                    .font(.caption).foregroundStyle(Theme.muted)
                            }
                        }.monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                    if let cost = log.money(log.refuelCost(stop)) {
                        LabeledContent("Estimated cost", value: cost)
                    }
                    PurchaseEditor(energy: energy, purchase: .refuel(stop.id), price: log.fuelRate(for: stop), unit: "L")
                }
            }.card(padding: 14)
        }
    }

    private var rateLink: some View {
        Button { showRate = true } label: {
            Label(!batteryOnly && filter == .drives ? "Set battery and petrol rates" : "Set battery size and electricity rate", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.accentColor.opacity(0.10), in: Capsule())
        }
    }

    private var empty: some View {
        let first = log.readings.first.map { Date(timeIntervalSince1970: TimeInterval($0.t)) }
        let startsHere = first.map { period.start <= $0 && $0 < period.end } == true
        let charges = energy.visits.contains { $0.kind == .charge && $0.overlaps(period) }
        let hasDistance = (log.mileage(in: period)?.distance ?? 0) > 0
        return VStack(alignment: .leading, spacing: 8) {
            if filter == .electric {
                Label("No EV drives identified", systemImage: "bolt.car").font(.headline)
                Text("Open a recorded drive to mark it as EV only.").foregroundStyle(Theme.muted)
                Button("View drives") { filter = .drives }.frame(minHeight: 44)
            } else {
                let drive = filter == .drives
                Label(drive ? (hasDistance ? "Distance without a drive" : "No drives in this period") : "No charges in this period",
                      systemImage: drive ? "car.side" : "powerplug").font(.headline)
                Group {
                    if hasDistance && drive {
                        Text("The odometer changed between reports. There isn’t enough trip data to estimate energy use.")
                    } else if let first, startsHere {
                        Text("Your saved history starts \(first.formatted(.dateTime.month(.abbreviated).day().hour().minute())). Earlier activity isn’t included.")
                    } else if first == nil {
                        Text("Waiting for the first vehicle report. Pull down to refresh.")
                    } else {
                        Text(drive ? "Choose another date to see recorded drives." : "Choose another date to see recorded charges.")
                    }
                }.foregroundStyle(Theme.muted)
                if drive && !hasDistance, let mileage = log.mileage(in: period), mileage.first == mileage.latest {
                    Label("Odometer " + kmText(mileage.latest), systemImage: "road.lanes")
                        .font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
                }
                if drive && charges {
                    Button { filter = .charges } label: {
                        Label("View charging history", systemImage: "bolt.fill").frame(minHeight: 44)
                    }
                }
            }
        }
        .font(.subheadline)
        .card()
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
                    VisitDetail(energy: energy, id: visit.id, batteryOnly: batteryOnly)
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
        let fuel = visit.fuelPoints(in: period)
        return HStack(spacing: 12) {
            Image(systemName: visit.kind == .charge ? "powerplug.fill" : (visit.includedInEV ? "bolt.car.fill" : "car.side.fill"))
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if visit.gap != nil {
                    Text("Recovered · " + visit.end.formatted(.dateTime.weekday().day().month(.abbreviated)))
                        .font(.subheadline.bold())
                } else {
                    Text(visit.start.formatted(.dateTime.weekday().hour().minute())).font(.subheadline.bold())
                }
                Text(visit.caption(batteryOnly: batteryOnly, capacity: log.rate?.capacity))
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                if visit.gap != nil {
                    Text(visit.batteryLabel).font(.footnote).foregroundStyle(Theme.muted)
                }
                // Name each figure. A bare percentage can't say whether it is battery or fuel.
                if visit.hasMeasurement || (!batteryOnly && filter == .drives && fuel != nil) {
                    VStack(alignment: .leading, spacing: 4) {
                        usage("bolt.fill", visit.kind == .charge ? "Battery added" : "Battery used",
                              visit.hasMeasurement ? log.amount(amount) : nil,
                              cost: visit.hasMeasurement ? log.money(log.electricCost(for: visit, points: amount)) : nil)
                        if !batteryOnly && filter == .drives {
                            usage("fuelpump.fill", "Fuel used", fuel.map(log.fuelAmount), cost: fuel.flatMap(log.petrolMoney))
                        }
                    }
                    .padding(.top, 4)
                } else {
                    Text(visit.gap == nil ? "One reading" : "Energy unknown").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Theme.muted)
        }
        .monospacedDigit()
        .padding(16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func usage(_ symbol: String, _ title: String, _ value: String?, cost: String?) -> some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(value == nil ? Theme.muted : tint)
            }
            .labelStyle(UsageLabelStyle())
            .foregroundStyle(Theme.muted)
            if size < .xxLarge { Spacer(minLength: 8) }
            if let value {
                Text("\(Text(value).fontWeight(.semibold))\(Text(cost.map { " · " + $0 } ?? "").foregroundStyle(Theme.muted))")
            } else {
                Text("Unknown").foregroundStyle(Theme.muted)
            }
        }
        .font(.footnote)
    }

    private var explanation: some View {
        DisclosureGroup("How estimates work") {
            VStack(alignment: .leading, spacing: 6) {
                if !batteryOnly && filter != .charges {
                    Text("Likely EV means the fuel gauge stayed steady as the battery fell. Small fuel use or stops between reports can go undetected. Open a drive to correct it.")
                }
                if batteryOnly {
                    Text("Estimates use the net battery change and the usable capacity you set. Charging losses are excluded. Gaps between reports can hide trips and charging stops.")
                } else {
                    Text("Electricity costs use each drive’s net battery drop after observed gains. Battery energy carried between drives may affect the estimate. Petrol costs use the net fuel gauge drop plus possible refills. These are estimates based on tank capacity and battery capacity. The car doesn’t report exact litres, motor energy or charging losses. Recorded visits split across days. Recovered distance counts on the day it was reported.")
                }
            }
            .font(.footnote).foregroundStyle(Theme.muted).padding(.top, 8)
        }
        .font(.subheadline).frame(minHeight: 44).padding(.horizontal, 4)
    }
}

private extension EnergyVisit {
    func caption(batteryOnly: Bool, capacity: Double?) -> String {
        var parts: [String] = []
        if kind == .charge {
            parts.append(charger(capacity: capacity).rawValue)
            parts.append(batteryLabel)
        } else {
            if batteryOnly { parts.append("Electric") }
            else if evOnly { parts.append("EV only") }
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

private struct PurchaseEditor: View {
    let energy: EnergyModel
    let purchase: EnergyLog.Purchase
    let price: Decimal?
    let unit: String
    @State private var editing = false
    @State private var input = ""

    private var valid: Decimal? {
        guard let value = ElectricityRate.parse(input), value >= 0, value <= 1_000_000_000 else { return nil }
        return value
    }

    var body: some View {
        if let rate = energy.log.rate {
            let saved = energy.log.hasSavedPrice(for: purchase)
            Button {
                input = price?.formatted(.number.grouping(.never).precision(.fractionLength(0...16))) ?? ""
                editing = true
            } label: {
                LabeledContent(saved ? "Edit saved price" : "Edit unit price",
                               value: price.map { $0.formatted(.currency(code: rate.currency)) + " / " + unit } ?? "Set price")
                    .frame(minHeight: 44)
            }
            .sheet(isPresented: $editing) {
                NavigationStack {
                    Form {
                        Section {
                            TextField(rate.currency + " per " + unit, text: $input).keyboardType(.decimalPad)
                            if valid == nil && !input.isEmpty {
                                Text("Enter a price of zero or more.").foregroundStyle(Theme.warn)
                            }
                            if saved {
                                Button("Use current default") {
                                    energy.setPrice(nil, for: purchase)
                                    editing = false
                                }
                            }
                        } footer: { Text("Only this purchase changes. Enter 0 for a free top-up.") }
                    }
                    .navigationTitle(rate.currency + " per " + unit)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                guard let valid else { return }
                                energy.setPrice(valid, for: purchase)
                                editing = false
                            }.disabled(valid == nil)
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        } else {
            Text("Set your currency and capacity in Energy to edit this price.").font(.footnote)
        }
    }
}

private struct VisitDetail: View {
    let energy: EnergyModel
    let id: EnergyVisit.ID
    let batteryOnly: Bool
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
                    if visit.kind == .charge {
                        let charger = visit.charger(capacity: energy.log.rate?.capacity)
                        LabeledContent("Charger", value: charger.rawValue)
                        if charger == .unknown && energy.log.customPrice(for: .charge(visit.start)) == nil {
                            Text("Using the standard price when available.").font(.footnote).foregroundStyle(Theme.muted)
                        }
                        PurchaseEditor(energy: energy, purchase: .charge(visit.start),
                                       price: energy.log.unitPrice(for: visit), unit: "kWh")
                    }
                    if visit.partial { Text("This visit is in progress or has incomplete readings.").foregroundStyle(Theme.warn) }
                    if visit.gap != nil {
                        Text("The odometer changed between reports. This interval may include several trips. Parked use or charging can affect the estimate.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                if visit.hasMeasurement {
                    Section(visit.gap == nil ? "Full visit estimate" : "Estimate between readings") {
                        LabeledContent(visit.kind == .charge ? "Added" : "Net battery use", value: energy.log.amount(visit.points))
                        if visit.kind == .drive && visit.gap == nil {
                            let full = DateInterval(start: visit.start, end: visit.end.addingTimeInterval(1))
                            LabeledContent("Observed battery drop", value: energy.log.amount(visit.batteryDraw(in: full)))
                            LabeledContent("Observed battery gain", value: energy.log.amount(visit.batteryGain(in: full)))
                        }
                        if let cost = energy.log.money(energy.log.electricCost(for: visit, points: visit.points)) { LabeledContent("Electricity", value: cost) }
                        if let distance = visit.distance, distance > 0, !visit.partial {
                            LabeledContent("Per 100 km", value: energy.log.amount(visit.points * 100 / distance))
                        }
                    }
                } else if visit.gap != nil {
                    Text("Battery level stayed the same or increased. Battery use is unknown.")
                } else {
                    Text("Estimating energy needs at least two battery readings.")
                }
                if !batteryOnly, let fuel = visit.fuel {
                    Section {
                        if let first = fuel.first, let last = fuel.last, visit.start != visit.end || first != last {
                            LabeledContent("Fuel gauge", value: "\(first)% → \(last)%")
                        }
                        if let points = visit.fuelPoints {
                            LabeledContent("Est. petrol used", value: energy.log.fuelAmount(points))
                            if let rate = energy.log.rate {
                                let petrolCost = points == 0 ? Decimal.zero : rate.petrolCost(points: points)
                                if let petrolCost {
                                    LabeledContent("Est. petrol cost", value: petrolCost.formatted(.currency(code: rate.currency)))
                                    if visit.hasMeasurement, let electricity = rate.cost(points: visit.points) {
                                        let total = electricity + petrolCost
                                        LabeledContent(visit.partial ? "Observed cost estimate" : "Est. total cost", value: total.formatted(.currency(code: rate.currency)))
                                        if let km = visit.distance, km > 0, !visit.partial {
                                            LabeledContent("Est. cost per km", value: (total / Decimal(km)).formatted(.currency(code: rate.currency)))
                                        }
                                    }
                                }
                            }
                            if let km = visit.distance, km > 0, !visit.partial, let litres = energy.log.rate?.litres(points: points) {
                                LabeledContent("Est. petrol per 100 km", value: (litres * 100 / km).formatted(.number.precision(.fractionLength(0...1))) + " L")
                            }
                        } else {
                            LabeledContent("Est. petrol used", value: "Unknown")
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
                        Text(fuel.status.reason + " Fuel amounts and costs are gauge estimates. Your choice overrides the detected drive mode.")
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

private struct UsageLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.caption).frame(width: 16).accessibilityHidden(true)
            configuration.title
        }
    }
}
