import DeepalKit
import SwiftUI

/// Direct, uniform command bar sitting cleanly on the page ground using native automotive SF Symbols.
struct ActionsRow: View {
    @Bindable var model: CarModel
    let state: ServiceState
    let confirm: (Confirmation) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var hasControls: Bool {
        state.supports(.lock) || state.supports(.windows) || state.supports(.trunk) || state.supports(.flashHorn)
    }

    var body: some View {
        if hasControls {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                    tiles
                }
            } else {
                HStack(spacing: 8) {
                    tiles
                }
            }
        }
    }

    @ViewBuilder private var tiles: some View {
        if state.supports(.lock), state.locked != nil {
            if state.locked == false {
                ActionTile(
                    title: "Lock",
                    symbol: "lock.fill",
                    spoken: "Lock the car",
                    busy: model.isBusy("lock"),
                    flagged: true
                ) {
                    Task { await model.run(.lock(locked: true), key: "lock") }
                }
            } else {
                ActionTile(
                    title: "Unlock",
                    symbol: "lock.open.fill",
                    spoken: "Unlock the car",
                    busy: model.isBusy("lock")
                ) {
                    confirm(Confirmation(
                        title: "Unlock the car?",
                        message: "The doors will unlock.",
                        actionTitle: "Unlock",
                        command: .lock(locked: false),
                        key: "lock"
                    ))
                }
            }
        }

        if state.supports(.windows) {
            if state.anyWindowOpen {
                ActionTile(
                    title: "Windows",
                    symbol: "car.window.left",
                    spoken: "Close windows",
                    busy: model.isBusy("windows"),
                    flagged: true
                ) {
                    Task { await model.run(.windows(open: false), key: "windows") }
                }
            } else {
                ActionTile(
                    title: "Windows",
                    symbol: "car.window.left",
                    spoken: "Open windows",
                    busy: model.isBusy("windows")
                ) {
                    confirm(Confirmation(
                        title: "Open the windows?",
                        message: "All four windows will open.",
                        actionTitle: "Open windows",
                        command: .windows(open: true),
                        key: "windows"
                    ))
                }
            }
        }

        if state.supports(.trunk) {
            if state.openings?.trunk == true {
                ActionTile(
                    title: "Trunk",
                    symbol: "suv.side.rear.open.fill",
                    spoken: "Close trunk",
                    busy: model.isBusy("trunk"),
                    flagged: true
                ) {
                    Task { await model.run(.trunk(open: false), key: "trunk") }
                }
            } else {
                ActionTile(
                    title: "Trunk",
                    symbol: "suv.side.rear.open.fill",
                    spoken: "Open trunk",
                    busy: model.isBusy("trunk")
                ) {
                    confirm(Confirmation(
                        title: "Open the trunk?",
                        message: "The trunk will open.",
                        actionTitle: "Open trunk",
                        command: .trunk(open: true),
                        key: "trunk"
                    ))
                }
            }
        }

        if state.supports(.flashHorn) {
            ActionTile(
                title: "Flash",
                symbol: "headlight.high.beam.fill",
                spoken: "Flash lights",
                busy: model.isBusy("flash")
            ) {
                Task { await model.run(.flash) }
            }
            ActionTile(
                title: "Horn",
                symbol: "horn.blast.fill",
                spoken: "Sound the horn",
                busy: model.isBusy("horn")
            ) {
                Task { await model.run(.horn) }
            }
        }
    }
}

struct ActionTile: View {
    let title: String
    let symbol: String
    var spoken: String?
    var busy = false
    var flagged = false
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
        let stroke: Color = flagged
            ? Theme.warn.opacity(colorScheme == .dark ? 0.48 : 0.34)
            : (colorScheme == .dark ? Color.white.opacity(0.085) : Color.primary.opacity(0.065))

        Button(action: action) {
            VStack(spacing: 6) {
                Group {
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: symbol)
                            .font(.system(.title3, weight: .semibold))
                            .imageScale(.medium)
                    }
                }
                .frame(height: 24)
                .foregroundStyle(flagged ? Theme.warn : Color.primary)

                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(flagged ? Theme.warn : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 66)
            .background(Theme.surface, in: shape)
            .overlay {
                if flagged {
                    shape.fill(Theme.warn.opacity(colorScheme == .dark ? 0.16 : 0.08))
                }
            }
            .overlay {
                shape.strokeBorder(stroke, lineWidth: colorScheme == .dark ? 0.8 : 0.6)
            }
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.25 : 0.04),
                radius: colorScheme == .dark ? 6 : 8,
                y: 2
            )
        }
        .buttonStyle(PressableStyle())
        .disabled(busy)
        .accessibilityLabel(spoken ?? title)
        .accessibilityValue(busy ? "Sending" : (flagged ? "Active" : ""))
    }
}
