import DeepalKit
import SwiftUI

/// Warning lights that are currently on. Hidden completely when all is clear.
struct WarningsCard: View {
    let state: ServiceState

    var body: some View {
        let active = state.activeWarnings
        if !active.isEmpty || state.keyBatteryLow == true {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                    Text("Warning lights")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Theme.warn)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(active.enumerated()), id: \.element.id) { index, kind in
                        if index > 0 { HairlineDivider() }
                        Label(kind.title, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.warn)
                    }
                    if state.keyBatteryLow == true {
                        if !active.isEmpty { HairlineDivider() }
                        Label("Key fob battery low", systemImage: "key.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.warn)
                    }
                }
            }
            .card(padding: 15, borderTint: Theme.warn)
        }
    }
}

struct AlertsCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size
    @Bindable var model: CarModel
    @State private var showAll = false

    var body: some View {
        let events = ServiceEvent.recentUnique(model.events)
        let layout = size >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        VStack(alignment: .leading, spacing: 12) {
            layout {
                Text("Recent alerts")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                if size < .xxLarge { Spacer(minLength: 0) }
                if events.count > 3 {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { showAll.toggle() }
                    } label: {
                        Text(showAll ? "Show fewer" : "All \(events.count)")
                            .font(.footnote.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(showAll ? "Show fewer alerts" : "Show all \(events.count) alerts")
                    .accessibilityValue(showAll ? "Expanded" : "Collapsed")
                }
            }

            if events.isEmpty {
                Label(
                    model.eventsFailed ? "Could not load alerts" : "No alerts yet",
                    systemImage: model.eventsFailed ? "wifi.exclamationmark" : "bell"
                )
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            } else {
                let visible = showAll ? events : Array(events.prefix(3))
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(visible.enumerated()), id: \.element) { index, event in
                        if index > 0 { HairlineDivider() }
                        HStack(alignment: .top, spacing: 10) {
                            Group {
                                if event.isUrgent {
                                    Image(systemName: "exclamationmark.circle.fill")
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.alarm)
                                        .accessibilityLabel("Urgent")
                                } else {
                                    Circle()
                                        .fill(Color.accentColor.opacity(0.65))
                                        .frame(width: 7, height: 7)
                                        .padding(.top, 6)
                                        .accessibilityHidden(true)
                                }
                            }
                            .frame(minWidth: 16, alignment: .center)

                            VStack(alignment: .leading, spacing: 2) {
                                layout {
                                    Text(event.title)
                                        .font(.subheadline.weight(.semibold))
                                    if size < .xxLarge { Spacer(minLength: 0) }
                                    Text(Format.ago(from: event.date).capitalizedFirst)
                                        .font(.caption)
                                        .foregroundStyle(Theme.muted)
                                        .monospacedDigit()
                                }
                                if let body = event.body, !body.isEmpty {
                                    Text(body)
                                        .font(.footnote)
                                        .foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .card(padding: 15)
    }
}
