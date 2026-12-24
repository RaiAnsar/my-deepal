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
            if dynamicTypeSize >= .xxLarge {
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
        if model.usesSecureControls, state.supports(.lock), state.locked == nil {
            UnknownAccessTile(model: model, title: "Doors", symbol: "lock.fill", choices: [.lock, .unlock])
        } else if state.supports(.lock), state.locked != nil {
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
            if model.usesSecureControls && state.windowsOpen == nil {
                UnknownAccessTile(model: model, title: "Windows", symbol: "car.window.left",
                                  choices: [.closeWindows, .openWindows])
            } else if state.anyWindowOpen {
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
            if model.usesSecureControls && state.openings?.trunk == nil {
                UnknownAccessTile(model: model, title: "Trunk", symbol: "suv.side.rear.open.fill",
                                  choices: [.closeTrunk, .openTrunk])
            } else if state.openings?.trunk == true {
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

private struct UnknownAccessTile: View {
    let model: CarModel
    let title: String
    let symbol: String
    let choices: [ProtectedAction]
    @State private var showingChoices = false

    var body: some View {
        ActionTile(title: title, symbol: symbol, spoken: title + ", status unknown") { showingChoices = true }
            .confirmationDialog("Status unknown. Choose an action.", isPresented: $showingChoices, titleVisibility: .visible) {
                ForEach(choices) { action in
                    Button(action.title) { model.controlAction = action }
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

    var body: some View {
        let tint = flagged ? Theme.warn : Color.primary
        Button(action: action) {
            VStack(spacing: 5) {
                Group {
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: symbol)
                            .font(.title3.weight(.medium))
                    }
                }
                .foregroundStyle(tint)
                .frame(width: 52, height: 52)
                .background(Theme.surface, in: Circle())
                .overlay {
                    Circle().strokeBorder(flagged ? Theme.warn.opacity(0.5) : Color.primary.opacity(0.08))
                    if flagged { Circle().fill(Theme.warn.opacity(0.09)) }
                }
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(flagged ? Theme.warn : Theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 66)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .disabled(busy)
        .accessibilityLabel(spoken ?? title)
        .accessibilityValue(busy ? "Sending" : (flagged ? "Active" : ""))
    }
}
