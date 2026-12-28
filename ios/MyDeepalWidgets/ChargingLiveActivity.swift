import ActivityKit
import DeepalKit
import SwiftUI
import WidgetKit

struct ChargingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ChargingAttributes.self) { context in
            LockScreenChargingView(name: context.attributes.vehicleName, state: context.state, stale: context.isStale)
                .activityBackgroundTint(nil)
        } dynamicIsland: { context in
            let s = context.state
            let phase = context.isStale ? "stale" : s.phase
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(s.percent)%", systemImage: ChargingStyle.symbol(phase))
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .monospacedDigit()
                        .foregroundStyle(ChargingStyle.color(phase))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ChargingTime(state: s, stale: context.isStale)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.vehicleName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 7) {
                        ActivityBar(fraction: Double(s.percent) / 100, color: ChargingStyle.color(phase), height: 6)
                        HStack {
                            Text(ChargingStyle.title(phase))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ChargingStyle.color(phase))
                            Spacer()
                            if let a = s.currentA, s.isCharging, !context.isStale {
                                Text(Format.amps(a))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            if let r = s.rangeKm {
                                Text("\(r) km electric")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    }
                }
            } compactLeading: {
                Image(systemName: ChargingStyle.symbol(phase))
                    .foregroundStyle(ChargingStyle.color(phase))
            } compactTrailing: {
                Text("\(s.percent)%")
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            } minimal: {
                ProgressView(value: Double(min(max(s.percent, 0), 100)), total: 100) {
                    Image(systemName: ChargingStyle.symbol(phase))
                }
                .progressViewStyle(.circular)
                .tint(ChargingStyle.color(phase))
            }
        }
    }
}

enum ChargingStyle {
    static func symbol(_ phase: String) -> String {
        switch phase {
        case "stale": "clock"
        case "complete": "checkmark.circle.fill"
        case "interrupted": "bolt.slash.fill"
        default: "bolt.fill"
        }
    }

    static func color(_ phase: String) -> Color {
        switch phase {
        case "stale": Color.secondary
        case "interrupted": Color("Warn")
        default: Color("Charging")
        }
    }

    static func title(_ phase: String) -> String {
        switch phase {
        case "stale": "Last report"
        case "complete": "Fully charged"
        case "limit": "At charge limit"
        case "scheduled": "Scheduled"
        case "interrupted": "Charge stopped"
        default: "Charging"
        }
    }
}

/// The estimate stays anchored to the report between pushes.
struct ChargingTime: View {
    let state: ChargingAttributes.ContentState
    let stale: Bool

    var body: some View {
        switch stale ? "stale" : state.phase {
        case "stale": Text(Date(timeIntervalSince1970: TimeInterval(state.updatedAt)), style: .relative)
        case "complete": Text("Full")
        case "limit": Text("At limit")
        case "scheduled": Text("Waiting")
        case "interrupted": Text("Stopped")
        default:
            if let end = state.endDate {
                Text("≈ \(end, style: .time)")
            } else {
                Text("Charging")
            }
        }
    }
}

struct LockScreenChargingView: View {
    let name: String
    let state: ChargingAttributes.ContentState
    let stale: Bool

    var body: some View {
        let phase = stale ? "stale" : state.phase
        let tint = ChargingStyle.color(phase)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Label(name, systemImage: "car.side.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Image(systemName: ChargingStyle.symbol(phase))
                        .font(.caption2.weight(.bold))
                    Text(ChargingStyle.title(phase))
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(tint)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(tint.opacity(0.15), in: .capsule)
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(state.percent)")
                    .font(.system(.largeTitle, weight: .bold))
                    .monospacedDigit()
                    .tracking(-0.8)
                    .layoutPriority(1)
                Text("%")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    if stale {
                        Text(Date(timeIntervalSince1970: TimeInterval(state.updatedAt)), style: .relative)
                            .font(.subheadline)
                    } else if state.isCharging, let end = state.endDate {
                        // Only the estimate advances between vehicle reports.
                        Text(.currentDate, format: .reference(to: end, allowedFields: [.hour, .minute]))
                            .minimumScaleFactor(0.68)
                        Text("Est. full \(end, style: .time)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if state.phase == "complete" {
                        Text("Ready to drive")
                            .font(.subheadline.weight(.semibold))
                    } else if state.phase == "interrupted" {
                        Text("Check charger")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tint)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            }

            ActivityBar(fraction: Double(state.percent) / 100, color: tint, height: 7)

            HStack {
                if let a = state.currentA, state.isCharging, !stale {
                    Text(Format.amps(a)).monospacedDigit()
                }
                Spacer()
                if let r = state.rangeKm {
                    Text("\(r) km electric").monospacedDigit()
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
        }
        // iOS can crop Live Activities taller than 160 points.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .lineLimit(1)
        .minimumScaleFactor(0.74)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

private struct ActivityBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 7

    var body: some View {
        let value = min(max(fraction, 0), 1)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                if value > 0 {
                    Capsule().fill(color).frame(width: max(height, geo.size.width * value))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
