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

private struct AppAppearance: ViewModifier {
    @AppStorage(Appearance.key) private var raw = Appearance.system.rawValue

    func body(content: Content) -> some View {
        content.preferredColorScheme((Appearance(rawValue: raw) ?? .system).scheme)
    }
}

private struct CardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let padding: CGFloat
    let borderTint: Color?
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let strokeColor: Color = if let borderTint {
            borderTint.opacity(colorScheme == .dark ? 0.42 : 0.32)
        } else {
            colorScheme == .dark ? Color.white.opacity(0.085) : Color.primary.opacity(0.065)
        }

        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: shape)
            .overlay {
                shape.strokeBorder(strokeColor, lineWidth: colorScheme == .dark ? 0.8 : 0.6)
            }
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.32 : 0.045),
                radius: colorScheme == .dark ? 8 : 10,
                y: colorScheme == .dark ? 2 : 3
            )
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.08))
            .frame(height: 0.5)
    }
}

/// A filled capsule bar, 0...1.
struct LevelBar: View {
    let fraction: Double?
    let color: Color
    var height: CGFloat = 7

    var body: some View {
        let value = min(max(fraction ?? 0, 0), 1)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                if value > 0 {
                    Capsule()
                        .fill(color)
                        .frame(width: max(height, geo.size.width * value))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
