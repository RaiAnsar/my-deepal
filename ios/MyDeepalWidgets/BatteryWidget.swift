import DeepalKit
import SwiftUI
import WidgetKit

struct BatteryEntry: TimelineEntry {
    let date: Date
    let state: ServiceState?
    let readAt: Date?

    var percent: Double? { state?.battery?.percent }
    var isCharging: Bool { state?.isCharging ?? false }
    var electricRangeText: String? { state?.battery?.rangeKm.map { Format.km($0) } }
    var totalRangeText: String? { state?.totalRangeKm.map { Format.km($0) } }
    var rangeText: String? { totalRangeText ?? electricRangeText }
}

struct BatteryProvider: TimelineProvider {
    func placeholder(in context: Context) -> BatteryEntry { Self.sample }

    func getSnapshot(in context: Context, completion: @escaping (BatteryEntry) -> Void) {
        completion(context.isPreview ? Self.sample : Self.current())
    }

    /// From the last state the app cached in the app group. The app reloads the timeline after every read.
    func getTimeline(in context: Context, completion: @escaping (Timeline<BatteryEntry>) -> Void) {
        let entry = Self.current()
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
    }

    static func current() -> BatteryEntry {
        let cached = ConfigStore.shared.cachedState()
        return BatteryEntry(date: Date(), state: cached?.state, readAt: cached?.state.updatedDate ?? cached?.savedAt)
    }

    static var sample: BatteryEntry {
        var s = ServiceState()
        var b = ServiceState.Battery()
        b.percent = 68
        b.rangeKm = 114
        b.chargeState = .chargingAC
        b.charging = true
        b.plugged = true
        b.currentA = 12.3
        b.minutesToFull = 221
        s.battery = b
        s.totalRangeKm = 712
        s.locked = true
        return BatteryEntry(date: Date(), state: s, readAt: Date())
    }
}

struct BatteryWidget: Widget {
    let kind = "BatteryWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BatteryProvider()) { entry in
            BatteryWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetSurfaceBackground()
                }
        }
        .configurationDisplayName("Battery")
        .description("Charge, range and lock status.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct WidgetSurfaceBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if colorScheme == .dark {
            LinearGradient(
                colors: [Color(red: 0.08, green: 0.10, blue: 0.14), Color(red: 0.04, green: 0.06, blue: 0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            LinearGradient(
                colors: [Color.white, Color(red: 0.94, green: 0.96, blue: 0.98)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

struct BatteryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BatteryEntry

    private var symbol: String { entry.isCharging ? "bolt.fill" : "bolt" }
    private var percentText: String { entry.percent.map { String(Int($0.rounded())) } ?? "–" }
    private var barColor: Color {
        if entry.isCharging { return Color("Charging") }
        if (entry.percent ?? 100) <= 20, entry.state?.isPlugged != true { return Color("Warn") }
        return Color.accentColor
    }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        default: small
        }
    }

    private var circular: some View {
        Gauge(value: min(max(entry.percent ?? 0, 0), 100), in: 0...100) {
            Image(systemName: symbol)
        } currentValueLabel: {
            Text(percentText).monospacedDigit()
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .accessibilityLabel("Battery \(percentText) percent\(entry.isCharging ? ", charging" : "")")
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text("\(percentText)%").font(.headline).monospacedDigit()
                if entry.isCharging {
                    Text("Charging").font(.caption).foregroundStyle(.secondary)
                } else if let locked = entry.state?.locked {
                    Spacer(minLength: 4)
                    Image(systemName: locked ? "lock.fill" : "lock.open.fill").font(.caption2)
                }
            }
            if let range = entry.rangeText {
                Text("\(range) total").font(.caption).monospacedDigit()
            }
            if entry.isCharging, let m = entry.state?.battery?.minutesToFull {
                Text("\(Format.duration(minutes: m)) to full").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            } else if let electric = entry.electricRangeText {
                Text("\(electric) electric").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var inline: some View {
        Label("\(percentText)%\(entry.rangeText.map { " · \($0)" } ?? "")", systemImage: symbol)
    }

    private var small: some View {
        let locked = entry.state?.locked
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(barColor)
                Text(entry.isCharging ? "Charging" : "Deepal S05")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(entry.isCharging ? barColor : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let locked {
                    Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(locked ? Color.secondary : Color("Warn"))
                }
            }

            Spacer(minLength: 0)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(percentText)
                    .font(.system(.largeTitle, weight: .bold))
                    .monospacedDigit()
                    .tracking(-0.8)
                    .minimumScaleFactor(0.75)
                Text("%")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            WidgetBar(fraction: entry.percent.map { $0 / 100 }, color: barColor, height: 6)

            VStack(alignment: .leading, spacing: 2) {
                if let range = entry.rangeText {
                    Text("\(range) total")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                }
                if entry.isCharging, let m = entry.state?.battery?.minutesToFull {
                    Text("\(Format.duration(minutes: m)) to full")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else if let electric = entry.electricRangeText {
                    Text("\(electric) electric")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else if let readAt = entry.readAt {
                    Text(readAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct WidgetBar: View {
    let fraction: Double?
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        let value = min(max(fraction ?? 0, 0), 1)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                if value > 0 {
                    Capsule().fill(color).frame(width: max(height, geo.size.width * value))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
