import SwiftUI

/// Adaptive cool-mineral (light) and obsidian-graphite (dark) surface tokens.
enum Theme {
    static let ground = Color("Ground")
    static let surface = Color("Surface")
    static let well = Color("Well")
    static let muted = Color("Muted")
    static let charging = Color("Charging")
    static let heat = Color("Heat")
    static let cool = Color("Cool")
    static let warn = Color("Warn")
    static let alarm = Color("Alarm")

    static let cardRadius: CGFloat = 22
    static let tileRadius: CGFloat = 16
    static let controlRadius: CGFloat = 13
}

/// Follows iPhone Light/Dark mode by default; Light or Dark can be pinned in Settings.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "appearance"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Match iPhone"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum DashboardTheme: String, CaseIterable, Identifiable {
    case compact, milky, signature

    // Keep earlier Studio selections without rewriting the user's preferences.
    init?(rawValue: String) {
        switch rawValue {
        case "compact": self = .compact
        case "milky": self = .milky
        case "studio", "signature": self = .signature
        default: return nil
        }
    }

    static let key = "dashboardTheme"
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var separateControls: Bool { self == .signature }
    var icon: String {
        switch self {
        case .compact: "rectangle.grid.2x2"
        case .milky: "cloud.fill"
        case .signature: "signature"
        }
    }

    var spacing: CGFloat { self == .compact ? 14 : 18 }
    var accent: Color {
        switch self {
        case .compact: .accentColor
        case .milky: Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(red: 0.77, green: 0.72, blue: 1, alpha: 1)
            : UIColor(red: 0.31, green: 0.24, blue: 0.72, alpha: 1) })
        case .signature: Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(red: 0.24, green: 0.88, blue: 0.83, alpha: 1)
            : UIColor(red: 0, green: 0.44, blue: 0.46, alpha: 1) })
        }
    }
}

struct DashboardBackground: View {
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch theme {
        case .compact: Theme.ground
        case .signature:
            LinearGradient(colors: scheme == .dark
                ? [Color(red: 0.064, green: 0.078, blue: 0.104), Color(red: 0.035, green: 0.042, blue: 0.058)]
                : [Color(red: 0.908, green: 0.925, blue: 0.971), Color(red: 0.97, green: 0.975, blue: 1)],
                startPoint: .top, endPoint: .center)
        case .milky:
            LinearGradient(colors: scheme == .dark
                ? [Color(red: 0.16, green: 0.14, blue: 0.24), Color(red: 0.07, green: 0.09, blue: 0.14)]
                : [Color(red: 0.91, green: 0.90, blue: 1), Color(red: 1, green: 0.97, blue: 0.94), Color(red: 0.86, green: 0.95, blue: 1)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

struct ThemePicker: View {
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact

    var body: some View {
        Picker("Theme", selection: $theme) {
            ForEach(DashboardTheme.allCases) { option in
                Label(option.title, systemImage: option.icon).tag(option)
            }
        }
    }
}

/// Segments have a fixed text size. At larger sizes, show the selection in a full-width menu.
struct DashboardPicker<Value: Hashable>: View {
    let label: String
    var showsLabel = true
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact

    var body: some View {
        if size >= .xxLarge {
            Menu {
                picker.pickerStyle(.inline)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    if showsLabel {
                        Text(label).font(.caption).foregroundStyle(Theme.muted)
                    }
                    HStack {
                        Text(title(selection)).font(.body.weight(.semibold))
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down").font(.footnote)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(label)
            .accessibilityValue(title(selection))
        } else if theme.separateControls && (options.count > 2 || (theme == .signature && showsLabel == false)) {
            SignatureTabs(accent: theme.accent, options: options, selection: $selection, title: title)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private var picker: some View {
        Picker(label, selection: $selection) {
            ForEach(options, id: \.self) { option in
                Text(title(option)).tag(option)
            }
        }
    }
}

private struct SignatureTabs<Value: Hashable>: View {
    let accent: Color
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.subheadline.weight(selected ? .bold : .medium))
                        .foregroundStyle(selected ? accent : Theme.muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, 2)
                        .overlay(alignment: .bottom) {
                            if selected { Capsule().fill(accent).frame(height: 3) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(alignment: .bottom) { Divider() }
    }
}

private struct AppAppearance: ViewModifier {
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @AppStorage(Appearance.key) private var raw = Appearance.system.rawValue

    func body(content: Content) -> some View {
        content.tint(theme.accent)
            .fontDesign(theme == .milky ? .rounded : .default)
            .preferredColorScheme((Appearance(rawValue: raw) ?? .system).scheme)
    }
}

private struct CardModifier: ViewModifier {
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let padding: CGFloat
    let borderTint: Color?
    let radius: CGFloat

    func body(content: Content) -> some View {
        let milky = theme == .milky
        let shape = RoundedRectangle(cornerRadius: milky ? radius + 9 : min(radius, 16), style: .continuous)
        let strokeColor: Color = if contrast == .increased {
            borderTint ?? Color.primary.opacity(0.45)
        } else if let borderTint {
            borderTint.opacity(colorScheme == .dark ? 0.42 : 0.32)
        } else if theme == .signature {
            Color.clear
        } else if milky {
            Color.white.opacity(colorScheme == .dark ? 0.14 : 0.85)
        } else {
            colorScheme == .dark ? Color.white.opacity(0.085) : Color.primary.opacity(0.065)
        }

        content
            .padding(padding == 0 ? 0 : milky ? padding + 3 : max(10, padding - 2))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface.opacity(milky && !reduceTransparency ? 0.86 : 1), in: shape)
            .overlay {
                shape.strokeBorder(strokeColor, lineWidth: colorScheme == .dark ? 0.8 : 0.6)
            }
            .shadow(color: milky ? theme.accent.opacity(0.10) : .clear, radius: milky ? 18 : 0, y: 8)
    }
}

extension View {
    func card(padding: CGFloat = 16, borderTint: Color? = nil, radius: CGFloat = Theme.cardRadius) -> some View {
        modifier(CardModifier(padding: padding, borderTint: borderTint, radius: radius))
    }

    /// Sheets are their own presentations, so each root applies the chosen appearance itself.
    func appAppearance() -> some View { modifier(AppAppearance()) }
}

struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.68 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(.snappy(duration: 0.14), value: configuration.isPressed)
    }
}

struct HairlineDivider: View {
    var body: some View {
        Divider()
    }
}

/// A filled capsule bar, 0...1.
struct LevelBar: View {
    let fraction: Double?
    let color: Color
    var height: CGFloat = 7
    var flowing = false

    var body: some View {
        let value = min(max(fraction ?? 0, 0), 1)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                if value > 0 {
                    Capsule()
                        .fill(color)
                        .overlay {
                            if flowing { ChargeFlow() }
                        }
                        .clipShape(Capsule())
                        .frame(width: geo.size.width * value)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Sweep within the measured charge only. The outer track stays still.
private struct ChargeFlow: View {
    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { clock in
                let width = geo.size.width
                let beam = min(width, max(42, width * 0.55))
                let cycle = clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
                LinearGradient(colors: [.clear, .mint.opacity(0.45), .white.opacity(0.84), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: beam)
                    .offset(x: (width + beam) * CGFloat(cycle) - beam)
            }
        }
    }
}
