import DeepalKit
import SwiftUI

/// Direct, uniform command bar sitting cleanly on the page ground using native automotive SF Symbols.
struct ActionsRow: View {
    @Bindable var model: CarModel
    let state: ServiceState
    let confirm: (Confirmation) -> Void
    var jump: ((String) -> Void)?
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 88

    private var hasControls: Bool {
        state.supports(.lock) || state.supports(.windows) || state.supports(.trunk) || state.supports(.flashHorn)
    }

    private var more: Bool { jump != nil && state.supports(.flashHorn) && (state.hasSeatPanel || state.hasClimatePanel) }

    var body: some View {
        if hasControls || jump != nil && (state.hasSeatPanel || state.hasClimatePanel) {
            VStack(spacing: 0) {
                if theme == .signature && dynamicTypeSize < .xxLarge {
                    ViewThatFits(in: .horizontal) {
                        signatureMap
                        row { tiles }
                    }
                } else { row { tiles } }
                if more {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption.bold()).foregroundStyle(.secondary)
                            .frame(width: 54, height: 22)
                            .background(.primary.opacity(0.08), in: Capsule())
                            .frame(width: 96, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(expanded ? "Hide lights and horn" : "Show lights and horn")
                    if expanded { row { signals }.frame(maxWidth: dynamicTypeSize >= .xxLarge ? .infinity : 176) }
                }
            }
            .padding(.bottom, more && !expanded ? -10 : 0)
        }
    }

    @ViewBuilder private func row<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) { content() }
        } else {
            ViewThatFits(in: .horizontal) {
                if dynamicTypeSize < .xxLarge { HStack(spacing: 6) { content() } }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 8)], spacing: 8) { content() }
            }
        }
    }

    private var signatureMap: some View {
        VStack(spacing: 16) {
            ZStack {
                Image("CarTop").resizable().scaledToFit().rotationEffect(.degrees(90))
                    .frame(width: 308, height: 308).accessibilityHidden(true)
                HStack {
                    VStack(spacing: 38) {
                        if state.supports(.flashHorn) { flashTile }
                        accessTile(.windows, key: "windows", title: "Windows", symbol: "car.window.left", flagged: state.anyWindowOpen)
                        Spacer()
                    }
                    Spacer()
                    VStack(spacing: 38) {
                        if state.supports(.flashHorn) { hornTile }
                        Spacer()
                        accessTile(.trunk, key: "trunk", title: "Trunk", symbol: "suv.side.rear.open.fill", flagged: state.openings?.trunk == true)
                    }
                }.frame(height: 292)
            }
            let choices = state.accessChoices(for: .lock)
            if !choices.isEmpty {
                AccessMenu(choices: choices, key: "lock", confirm: confirm) {
                    Label(model.isBusy("lock") ? "Sending…" : "Door controls", systemImage: "lock")
                        .font(.headline).foregroundStyle(.background)
                        .frame(maxWidth: .infinity, minHeight: 52).background(theme.accent, in: .rect(cornerRadius: 15))
                }.disabled(model.isBusy("lock"))
            }
        }
    }

    @ViewBuilder private var tiles: some View {
        accessTile(.lock, key: "lock", title: "Doors", symbol: "lock.fill", flagged: state.locked == false)
        accessTile(.windows, key: "windows", title: "Windows", symbol: "car.window.left", flagged: state.anyWindowOpen)
        accessTile(.trunk, key: "trunk", title: "Trunk", symbol: "suv.side.rear.open.fill", flagged: state.openings?.trunk == true)

        if let jump {
            if state.hasClimatePanel {
                ActionTile(title: "Climate", symbol: "fan", action: { jump("climate") })
            }
            if state.hasSeatPanel {
                ActionTile(title: "Seats", symbol: "carseat.right", action: { jump("comfort") })
            }
        }
        if !more { signals }
    }

    @ViewBuilder private var signals: some View {
        if state.supports(.flashHorn) { flashTile; hornTile }
    }

    private var flashTile: some View {
            ActionTile(
                title: "Flash",
                symbol: "headlight.high.beam.fill",
                spoken: "Flash lights",
                busy: model.isBusy("flash")
            ) {
                Task { await model.run(.flash) }
            }
    }

    private var hornTile: some View {
            ActionTile(
                title: "Horn",
                symbol: "horn.blast.fill",
                spoken: "Sound the horn",
                busy: model.isBusy("horn")
            ) {
                Task { await model.run(.horn) }
            }
    }

    @ViewBuilder private func accessTile(_ feature: Feature, key: String, title: String, symbol: String, flagged: Bool) -> some View {
        let choices = state.accessChoices(for: feature)
        if !choices.isEmpty {
            let busy = model.isBusy(key)
            AccessMenu(choices: choices, key: key, confirm: confirm) {
                ActionTileFace(title: title, symbol: feature == .lock && flagged ? "lock.open" : symbol,
                               busy: busy, flagged: flagged, secured: jump != nil && feature == .lock && state.locked == true)
            }
            .disabled(busy)
            .accessibilityLabel(title)
            .accessibilityValue(busy ? "Sending" : flagged ? (feature == .lock ? "Unlocked" : "Open") : "")
            .accessibilityHint("Choose an action, then confirm it.")
        }
    }
}

struct AccessMenu<Label: View>: View {
    let choices: [ProtectedAction]
    let key: String
    let confirm: (Confirmation) -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Menu {
            ForEach(choices) { action in
                if let command = action.command {
                    Button(action.title) {
                        confirm(Confirmation(title: action.title + "?", message: action.controlWarning,
                                             actionTitle: action.title, command: command, key: key))
                    }
                }
            }
        } label: { label() }
        .menuIndicator(.hidden)
        .buttonStyle(PressableStyle())
        .disabled(choices.isEmpty)
    }
}

struct ActionTile: View {
    let title: String
    let symbol: String
    var spoken: String?
    var busy = false
    var flagged = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ActionTileFace(title: title, symbol: symbol, busy: busy, flagged: flagged)
        }
        .buttonStyle(PressableStyle())
        .disabled(busy)
        .accessibilityLabel(spoken ?? title)
        .accessibilityValue(busy ? "Sending" : (flagged ? "Active" : ""))
    }
}

private struct ActionTileFace: View {
    let title: String
    let symbol: String
    let busy: Bool
    let flagged: Bool
    var secured = false
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let tint = flagged ? Theme.warn : secured ? Color.black.opacity(0.84) : Color.primary
        let mint = Color(red: 0.24, green: 0.88, blue: 0.67)
        let diameter: CGFloat = theme == .compact ? 52 : 48
        let layout = size.isAccessibilitySize
            ? AnyLayout(HStackLayout(spacing: 12))
            : AnyLayout(VStackLayout(spacing: 5))
        layout {
            Group {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: symbol)
                        .font(.title3.weight(.medium))
                }
            }
            .foregroundStyle(tint)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: diameter, height: diameter)
            .background(secured ? mint : theme == .compact ? Color.primary.opacity(0.085) : Theme.surface, in: Circle())
            .shadow(color: secured ? mint.opacity(0.24) : .clear, radius: 10, y: 2)
            .overlay {
                Circle().strokeBorder(flagged ? Theme.warn.opacity(0.5) : Color.primary.opacity(0.08))
                if flagged { Circle().fill(Theme.warn.opacity(0.09)) }
            }
            .overlay(alignment: .topTrailing) {
                if flagged {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.body.bold())
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .background(Theme.surface, in: Circle())
                        .foregroundStyle(Theme.warn)
                        .accessibilityHidden(true)
                }
            }
            Text(title)
                .font(size.isAccessibilitySize ? .body.weight(.medium) : .caption.weight(.medium))
                .foregroundStyle(flagged ? Theme.warn : Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(size.isAccessibilitySize ? .leading : .center)
        }
        .frame(maxWidth: .infinity, minHeight: 66, alignment: size.isAccessibilitySize ? .leading : .center)
        .contentShape(Rectangle())
    }
}
