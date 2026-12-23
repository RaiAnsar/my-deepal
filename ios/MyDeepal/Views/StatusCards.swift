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
    @Bindable var model: CarModel
    @State private var showAll = false

    var body: some View {
        let events = ServiceEvent.recentUnique(model.events)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Recent alerts")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                if events.count > 3 {
                    Button(showAll ? "Show fewer" : "All \(events.count)") {
                        withAnimation(.snappy(duration: 0.25)) { showAll.toggle() }
                    }
                    .font(.footnote.weight(.semibold))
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
                            .frame(width: 16, alignment: .center)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(event.title)
                                        .font(.subheadline.weight(.semibold))
                                    Spacer(minLength: 8)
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
