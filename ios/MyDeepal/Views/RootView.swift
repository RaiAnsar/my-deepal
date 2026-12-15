import DeepalKit
import SwiftUI

/// The two sections of the app, on the bottom bar: the car over the cloud, and diagnostics over the OBD dongle.
struct RootView: View {
    enum Section: Hashable { case car, diagnostics }

    @Bindable var model: CarModel
    @Bindable var diagnostics: DiagnosticsModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection = RootView.firstSection

    var body: some View {
        TabView(selection: $selection) {
            Tab("Car", systemImage: "car.side.fill", value: Section.car) {
                MainView(model: model)
            }
            Tab("Diagnostics", systemImage: "engine.combustion.fill", value: Section.diagnostics) {
                DiagnosticsView(model: diagnostics)
            }
        }
        .onChange(of: selection, initial: true) { _, _ in syncDiagnostics() }
        .onChange(of: scenePhase) { _, _ in syncDiagnostics() }
        .onChange(of: model.focusAlerts) { _, focus in
            if focus { selection = .car } // a tapped alert lands on the alerts list
        }
        .appAppearance()
    }

    /// The dongle is only read while its tab is on screen (a drive in progress carries on by itself).
    private func syncDiagnostics() {
        diagnostics.setVisible(selection == .diagnostics && scenePhase == .active)
    }

    private static var firstSection: Section {
        #if DEBUG
        // Screenshots: -fixtureTab diagnostics opens on the second tab.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-fixtureTab"), i + 1 < args.count, args[i + 1] == "diagnostics" { return .diagnostics }
        #endif
        return .car
    }
}
