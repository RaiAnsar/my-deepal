import ActivityKit
import DeepalKit
import SwiftUI
import WidgetKit

struct ChargingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ChargingAttributes.self) { context in
            LockScreenChargingView(name: context.attributes.vehicleName, state: context.state)
                .padding(16)
                .activityBackgroundTint(nil)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(s.percent)%", systemImage: ChargingStyle.symbol(s.phase))
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(ChargingStyle.color(s.phase))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ChargingTime(state: s)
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
                        ActivityBar(fraction: Double(s.percent) / 100, color: ChargingStyle.color(s.phase), height: 6)
                        HStack {
                            Text(ChargingStyle.title(s.phase))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ChargingStyle.color(s.phase))
                            Spacer()
                            if let a = s.currentA, s.isCharging {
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
                    }
                }
            } compactLeading: {
                Image(systemName: ChargingStyle.symbol(s.phase))
                    .foregroundStyle(ChargingStyle.color(s.phase))
            } compactTrailing: {
                Text("\(s.percent)%")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            } minimal: {
                ProgressView(value: Double(min(max(s.percent, 0), 100)), total: 100) {
                    Image(systemName: ChargingStyle.symbol(s.phase))
                }
                .progressViewStyle(.circular)
                .tint(ChargingStyle.color(s.phase))
            }
        }
    }
}

enum ChargingStyle {
    static func symbol(_ phase: String) -> String {
        switch phase {
        case "complete": "checkmark.circle.fill"
        case "interrupted": "bolt.slash.fill"
        default: "bolt.fill"
        }
    }

    static func color(_ phase: String) -> Color {
        switch phase {
        case "interrupted": Color("Warn")
        default: Color("Charging")
        }
    }

    static func title(_ phase: String) -> String {
        switch phase {
        case "complete": "Fully charged"
        case "limit": "Charge limit reached"
        case "scheduled": "Waiting for schedule"
        case "interrupted": "Charging stopped"
        default: "Charging"
        }
    }
}

/// "3 h 41 min", or the final word once it stopped.
struct ChargingTime: View {
    let state: ChargingAttributes.ContentState

    var body: some View {
        switch state.phase {
        case "complete": Text("Full")
        case "limit": Text("At limit")
        case "scheduled": Text("Waiting")
        case "interrupted": Text("Stopped")
        default:
            if let m = state.minutesToFull {
                Text(Format.duration(minutes: m))
            } else {
                Text("Charging")
            }
        }
    }
}

struct LockScreenChargingView: View {
    let name: String
    let state: ChargingAttributes.ContentState

    var body: some View {
        let tint = ChargingStyle.color(state.phase)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Label(name, systemImage: "car.side.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Image(systemName: ChargingStyle.symbol(state.phase))
                        .font(.caption2.weight(.bold))
                    Text(ChargingStyle.title(state.phase))
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(tint.opacity(0.15), in: .capsule)
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(state.percent)")
                    .font(.system(.largeTitle, weight: .bold))
                    .monospacedDigit()
                    .tracking(-0.8)
                Text("%")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if state.isCharging, let m = state.minutesToFull {
                        Text("\(Format.duration(minutes: m)) to full")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                        if let end = state.endDate {
                            Text("Around \(end, style: .time)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    } else if state.phase == "complete" {
                        Text("Ready to drive")
                            .font(.subheadline.weight(.semibold))
                    } else if state.phase == "interrupted" {
                        Text("Check charger")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tint)
                    }
                }
            }

            ActivityBar(fraction: Double(state.percent) / 100, color: tint, height: 7)

            HStack {
                if let a = state.currentA, state.isCharging {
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
