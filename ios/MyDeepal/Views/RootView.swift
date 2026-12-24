import DeepalKit
import SwiftUI

/// Vehicle controls, energy history and the nearby OBD dongle.
struct RootView: View {
    enum Section: Hashable { case car, controls, energy, diagnostics }

    @Bindable var model: CarModel
    private var diagnostics: DiagnosticsModel { model.diagnostics }
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @State private var showSettings = false
    @State private var selection = RootView.firstSection

    var body: some View {
        if ConfigStore.isCommunity && !model.isConfigured {
            SignInView(model: model, onboarding: true).appAppearance()
                .onAppear { selection = .car }
        } else {
            tabs
        }
    }

    private var showsCarReport: Bool {
        selection == .car || selection == .controls ||
            (theme == .studio && selection == .diagnostics)
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            Tab(theme == .studio ? "Home" : "Car", systemImage: "car.side.fill", value: Section.car) {
                MainView(model: model, showSettings: $showSettings) { selection = .energy }
            }
            if theme == .studio {
                Tab("Controls", systemImage: "slider.horizontal.3", value: Section.controls) {
                    MainView(model: model, showSettings: $showSettings, controlsOnly: true) { selection = .energy }
                }
            }
            Tab("Energy", systemImage: "bolt.fill", value: Section.energy) {
                EnergyView(model: model)
            }
            Tab(theme == .studio ? "Health" : "Diagnostics", systemImage: "waveform.path.ecg", value: Section.diagnostics) {
                DiagnosticsView(model: diagnostics, rate: model.energy.log.rate, car: model)
            }
        }
        .modifier(DashboardSession(model: model, showSettings: $showSettings, carVisible: showsCarReport))
        .onChange(of: theme) { _, value in
            if value != .studio && selection == Section.controls { selection = .car }
        }
        .task(id: scenePhase == .active && model.isConfigured && selection != .diagnostics) {
            guard scenePhase == .active, model.isConfigured, selection != .diagnostics else { return }
            while !Task.isCancelled {
                await model.energy.refresh()
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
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
        // Screenshots: -fixtureTab diagnostics opens on the diagnostics tab.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-fixtureTab"), i + 1 < args.count {
            if args[i + 1] == "diagnostics" { return .diagnostics }
            if args[i + 1] == "controls" { return .controls }
            if args[i + 1] == "energy" { return .energy }
        }
        #endif
        return .car
    }
}
