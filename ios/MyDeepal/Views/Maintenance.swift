import SwiftUI
import DeepalKit

/// Local only. Never use an old report to mark a service completed.
struct Maintenance: View {
    let car: CarModel
    let key: String
    @AppStorage private var stored: Data
    @State private var editor = false
    @State private var completing = false
    @State private var due = ""
    @State private var interval = ""
    @State private var lead = ""
    @State private var mileage = ""

    let reminderOnly: Bool

    init(car: CarModel, key: String, reminderOnly: Bool = false) {
        self.reminderOnly = reminderOnly
        self.car = car
        self.key = key
        _stored = AppStorage(wrappedValue: Data(), key)
    }

    private var plan: ServicePlan? { try? JSONDecoder().decode(ServicePlan.self, from: stored) }
    private var title: String { car.batteryOnly ? "Vehicle service" : "Oil change" }
    private var draft: ServicePlan? {
        if completing {
            guard let km = Int(mileage) else { return nil }
            return plan?.serviced(at: km)
        }
        guard let next = Int(due), let every = Int(interval), let before = Int(lead) else { return nil }
        return ServicePlan(due: next, interval: every, lead: before, completed: plan?.completed)
    }

    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact

    var body: some View {
        if reminderOnly {
            if let plan, let remaining = plan.remaining(at: car.state?.odometerKm), remaining <= Double(plan.lead) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(title + (remaining > 0 ? " due soon" : " due"), systemImage: "wrench.and.screwdriver")
                        .font(.headline).foregroundStyle(Theme.warn)
                    Text("Based on the last reported odometer. See " + (theme.separateControls ? "Health" : "Diagnostics") + " for details.")
                        .font(.subheadline)
                }.frame(maxWidth: .infinity, alignment: .leading).card()
            }
        } else { schedule }
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Maintenance").font(.title2.bold())
                Spacer()
                Button(plan == nil ? "Set up" : "Edit") {
                    due = plan.map { String($0.due) } ?? ""
                    interval = plan.map { String($0.interval) } ?? ""
                    lead = plan.map { String($0.lead) } ?? "200"
                    completing = false
                    editor = true
                }.frame(minHeight: 44)
            }
            if let plan {
                let remaining = plan.remaining(at: car.state?.odometerKm)
                HStack {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Next " + title.lowercased()).font(.headline)
                        Text(remaining.map { $0 == 0 ? "Due now" : abs($0).formatted(.number.precision(.fractionLength(0...1))) + ($0 < 0 ? " km overdue" : " km left") } ?? "Mileage unavailable")
                            .font(.title.bold()).monospacedDigit()
                        Text("Due at " + plan.due.formatted() + " km")
                    }
                    Spacer()
                    if car.batteryOnly { Image(systemName: "wrench.and.screwdriver").font(.largeTitle) }
                    else { OilDrop().frame(width: 62, height: 99) }
                }.padding(18).foregroundStyle(.white)
                    .background(LinearGradient(colors: [Color(red: 0, green: 0.42, blue: 0.42), Color(red: 0, green: 0.17, blue: 0.2)], startPoint: .leading, endPoint: .trailing), in: .rect(cornerRadius: 20))
                if let remaining, remaining <= Double(plan.lead) {
                    Label(remaining > 0 ? "Service due soon" : "Service due", systemImage: "wrench").foregroundStyle(Theme.warn)
                }
                VStack(spacing: 12) {
                    LabeledContent("Service interval", value: plan.interval.formatted() + " km")
                    LabeledContent("Following service", value: (plan.due + plan.interval).formatted() + " km")
                    if let last = plan.completed { LabeledContent("Last service", value: last.formatted() + " km") }
                    Button("Record completed service") {
                        mileage = ""
                        completing = true
                        editor = true
                    }.frame(minHeight: 44)
                }.card()
            } else {
                Text("Use the distances in your service booklet to set up " + (car.batteryOnly ? "service" : "oil change") + " reminders.").foregroundStyle(Theme.muted)
            }
            TimelineView(.periodic(from: .now, by: 60)) { clock in
                if let state = car.state, let km = state.odometerKm {
                    Text("Last odometer · " + Format.km(km) + " · " + Format.updatedAgo(state.updatedAt, now: clock.date))
                        .font(.footnote).foregroundStyle(state.horizonSaved(at: clock.date) ? Theme.warn : Theme.muted)
                }
            }
        }.sheet(isPresented: $editor) {
            NavigationStack {
                Form {
                    Section {
                        if completing { number("Service odometer", $mileage) }
                        else {
                            number("Next due at", $due)
                            number("Then every", $interval)
                            number("Remind before", $lead)
                        }
                    } footer: {
                        Text(completing ? "Enter the odometer at service. The next interval starts there." : "Use whole kilometres from your service booklet. The reminder must be shorter than the interval. Shown in this app on this phone.")
                    }
                    if let draft { LabeledContent("Next due", value: draft.due.formatted() + " km") }
                }
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editor = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            guard key == car.energy.maintenanceKey(electric: car.batteryOnly),
                                  let draft, let data = try? JSONEncoder().encode(draft) else { return }
                            stored = data
                            editor = false
                        }.disabled(draft == nil)
                    }
                }
            }
        }
    }

    private func number(_ label: String, _ field: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField("km", text: field).keyboardType(.numberPad).multilineTextAlignment(.trailing)
        }
    }
}
private struct OilDrop: View {
    private let light = Color(red: 0.72, green: 1, blue: 0.86)
    private let green = Color(red: 0.25, green: 0.78, blue: 0.58)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                // Light pooled on the floor.
                Ellipse().fill(RadialGradient(colors: [green.opacity(0.75), .clear], center: .center, startRadius: 0, endRadius: w * 0.75))
                    .frame(width: w * 1.5, height: h * 0.2).blur(radius: 5).position(x: w / 2, y: h * 1.03)
                DropShape().fill(LinearGradient(colors: [light.opacity(0.12), green.opacity(0.16), green.opacity(0.42)], startPoint: .top, endPoint: .bottom))
                // Glow inside the lower right.
                DropShape().fill(RadialGradient(colors: [light.opacity(0.6), green.opacity(0.45), .clear],
                                                center: UnitPoint(x: 0.64, y: 0.93), startRadius: 0, endRadius: w * 0.62))
                // Thick glass rim, blurred inward, then a crisp edge.
                DropShape().stroke(LinearGradient(colors: [light.opacity(0.5), green, light], startPoint: .top, endPoint: .bottom), lineWidth: 9)
                    .blur(radius: 3).clipShape(DropShape())
                DropShape().stroke(LinearGradient(colors: [.white.opacity(0.9), light.opacity(0.55), light], startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
                // Window reflection on the left.
                Capsule().fill(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                    .frame(width: w * 0.12, height: h * 0.34).rotationEffect(.degrees(19)).blur(radius: 1.6)
                    .position(x: w * 0.27, y: h * 0.53)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct DropShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, r = w / 2
        let middle = h - r
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x, y: rect.minY + y) }
        var path = Path()
        path.move(to: p(r, 0))
        path.addCurve(to: p(w, middle), control1: p(r + w * 0.07, h * 0.2), control2: p(w, middle - h * 0.2))
        path.addArc(center: p(r, middle), radius: r, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        path.addCurve(to: p(r, 0), control1: p(0, middle - h * 0.2), control2: p(r - w * 0.07, h * 0.2))
        path.closeSubpath()
        return path
    }
}
