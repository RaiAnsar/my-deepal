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
            (theme.separateControls && selection == .diagnostics)
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            Tab(theme.separateControls ? "Home" : "Car", systemImage: theme == .signature ? "house" : "car.side.fill", value: Section.car) {
                MainView(model: model, showSettings: $showSettings) { selection = .energy }
            }
            if theme.separateControls {
                Tab("Controls", systemImage: "slider.horizontal.3", value: Section.controls) {
                    MainView(model: model, showSettings: $showSettings, controlsOnly: true) { selection = .energy }
                }
            }
            Tab("Energy", systemImage: "bolt.fill", value: Section.energy) {
                EnergyView(model: model)
            }
            Tab(theme.separateControls ? "Health" : "Diagnostics", systemImage: theme == .signature ? "heart.text.square" : "waveform.path.ecg", value: Section.diagnostics) {
                DiagnosticsView(model: diagnostics, rate: model.energy.log.rate, batteryOnly: model.batteryOnly, car: model)
            }
        }
        .modifier(DashboardSession(model: model, showSettings: $showSettings, carVisible: showsCarReport) { selection = $0 })
        .onChange(of: theme) { _, value in
            if !value.separateControls && selection == Section.controls { selection = .car }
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

/// Navigation only. A tour choice never submits a command or requests a permission.
struct QuickGuide: View {
    let model: CarModel
    let jump: (RootView.Section) -> Void
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @Environment(\.dismiss) private var dismiss
    private var separateControls: Bool { theme.separateControls }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Explore My Deepal").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                        Text("Choose a starting point. You can revisit this tour in Settings.")
                            .foregroundStyle(Theme.muted)
                    }
                    VehicleArtwork(openings: nil)
                        .frame(maxWidth: .infinity, maxHeight: 158)
                        .accessibilityHidden(true)
                    VStack(spacing: 0) {
                        Button { jump(separateControls ? .controls : .car) } label: {
                            row("car.side.fill", separateControls ? "Controls" : "Car",
                                "Doors, windows, climate and seat controls")
                        }
                        if model.state?.battery != nil {
                            Divider()
                            NavigationLink {
                                ChargingView(model: model)
                            } label: {
                                row("bolt.car.fill", "Charging", "\(separateControls ? "Home" : "Car") → Charging for targets and schedules")
                            }
                        }
                        Divider()
                        Button { jump(.energy) } label: {
                            row("chart.bar.fill", "Energy", "Drives, charging history and costs")
                        }
                        if !model.isSample {
                            Divider()
                            Button { jump(.diagnostics) } label: {
                                row("waveform.path.ecg", separateControls ? "Health" : "Diagnostics",
                                    "Battery and fault checks with an OBD adapter")
                            }
                        }
                    }.buttonStyle(.plain).card()
                    Label("Tap the gear to set energy prices, alerts and appearance.", systemImage: "gearshape")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }.padding(20)
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Quick tour").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func row(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(theme.accent).frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
        }.padding(.vertical, 13).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
