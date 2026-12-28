import DeepalKit
import SwiftUI
import WidgetKit

struct BatteryEntry: TimelineEntry {
    let date: Date
    let state: ServiceState?
    let readAt: Date?

    var percent: Double? { state?.battery?.percent }
    var stale: Bool {
        guard let readAt else { return true }
        return readAt.timeIntervalSince(date) > Format.clockSkew || date.timeIntervalSince(readAt) >= Format.staleAfter
    }
    var isCharging: Bool { !stale && state?.isCharging == true }
    var estimate: Date? {
        guard isCharging, let readAt, let minutes = state?.battery?.minutesToFull else { return nil }
        let end = readAt.addingTimeInterval(TimeInterval(minutes) * 60)
        return end > date ? end : nil
    }
    var electricRangeText: String? { state?.battery?.rangeKm.map { Format.km($0) } }
    var totalRangeText: String? {
        guard let total = state?.totalRangeKm else { return nil }
        if state?.fuel?.rangeKm == nil, state?.battery?.rangeKm == total { return nil }
        return Format.km(total)
    }
    var rangeText: String? { totalRangeText ?? electricRangeText }
}

struct BatteryProvider: TimelineProvider {
    func placeholder(in context: Context) -> BatteryEntry { Self.sample }

    func getSnapshot(in context: Context, completion: @escaping (BatteryEntry) -> Void) {
        completion(context.isPreview ? Self.sample : Self.current())
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<BatteryEntry>) -> Void) {
        Task {
            let cached = await ConfigStore.shared.refreshWidget()
            let now = Date()
            let first = Self.entry(cached, at: now)
            var entries = [first]
            // Show the last-known reading even if iOS defers our next network opportunity.
            if let expiry = first.readAt?.addingTimeInterval(Format.staleAfter), expiry > now {
                entries.append(Self.entry(cached, at: expiry))
            }
            let interval: TimeInterval = first.isCharging || first.state == nil ? 15 * 60 : 30 * 60
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(interval))))
        }
    }

    static func current() -> BatteryEntry {
        entry(ConfigStore.shared.widgetSnapshot(), at: Date())
    }

    private static func entry(_ cached: ConfigStore.CachedState?, at date: Date) -> BatteryEntry {
        guard let cached, cached.state.session == .ok else {
            return BatteryEntry(date: date, state: nil, readAt: nil)
        }
        return BatteryEntry(date: date, state: cached.state, readAt: cached.state.updatedDate)
    }

    static var sample: BatteryEntry {
        var s = ServiceState()
        s.session = .ok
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
    @Environment(\.dynamicTypeSize) private var size
    let entry: BatteryEntry

    private var symbol: String { entry.stale ? "clock" : entry.isCharging ? "bolt.fill" : "bolt" }
    private var percentText: String { entry.percent.map { String(Int($0.rounded())) } ?? "–" }
    private var barColor: Color {
        if entry.isCharging { return Color("Charging") }
        if (entry.percent ?? 100) <= 20, entry.state?.isPlugged != true { return Color("Warn") }
        return Color.accentColor
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .accessoryInline: inline
            default: small
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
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
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text("\(percentText)%").font(.headline).monospacedDigit().layoutPriority(1)
                if entry.stale {
                    Text(entry.state == nil ? "Open app" : "Saved").font(.caption)
                } else if entry.isCharging {
                    Text("Charging").font(.caption2).foregroundStyle(.secondary)
                } else if let locked = entry.state?.locked {
                    Spacer(minLength: 4)
                    Image(systemName: locked ? "lock.fill" : "lock.open.fill").font(.caption2)
                }
            }
            details
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var inline: some View {
        let range = size >= .xxLarge ? nil : entry.rangeText
        return Label("\(percentText)%\(range.map { " · \($0)" } ?? "")", systemImage: symbol)
            .font(.subheadline)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var small: some View {
        let locked = entry.state?.locked
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(barColor)
                Text(entry.state == nil ? "Open My Deepal" : entry.stale ? "Last report" : entry.isCharging ? "Charging" : "Deepal S05")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(entry.isCharging ? barColor : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                if let locked, !entry.stale {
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

            details
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // Keep the time or last report visible when only two lines fit.
    private var details: some View {
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 0) {
                primaryRange
                secondaryDetail
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            if entry.stale || entry.estimate != nil {
                secondaryDetail
            } else {
                primaryRange
            }
        }
        .font(.caption)
        .monospacedDigit()
        .minimumScaleFactor(0.75)
    }

    @ViewBuilder private var primaryRange: some View {
        if let total = entry.totalRangeText {
            Text("\(total) total")
        } else if let electric = entry.electricRangeText {
            Text("\(electric) electric")
        }
    }

    @ViewBuilder private var secondaryDetail: some View {
        if entry.stale, let date = entry.readAt {
            Text(date, style: .relative)
        } else if let end = entry.estimate {
            Text("≈ \(end, style: .time)")
        } else if entry.totalRangeText != nil, let electric = entry.electricRangeText {
            Text("\(electric) electric")
        } else if let date = entry.readAt {
            Text(date, style: .relative)
        }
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
