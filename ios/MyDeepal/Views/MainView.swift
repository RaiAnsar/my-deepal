import DeepalKit
import SwiftUI

struct Confirmation: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var actionTitle: String
    var command: Command
    var key: String
}

struct MainView: View {
    @Bindable var model: CarModel
    let openEnergy: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSettings = false
    @State private var showCharging = false
    @State private var showSignIn = false
    @State private var confirmation: Confirmation?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) { content }
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                        .padding(.bottom, 28)
                }
                .background(Theme.ground.ignoresSafeArea())
                .refreshable { await model.load() }
                .onChange(of: model.focusAlerts) { _, focus in
                    guard focus else { return }
                    withAnimation { proxy.scrollTo("alerts", anchor: .top) }
                    model.focusAlerts = false
                }
                #if DEBUG
                // Screenshots: -fixtureScroll <section id> scrolls to a section after the first load.
                .task {
                    let args = ProcessInfo.processInfo.arguments
                    if let s = args.firstIndex(of: "-fixtureSheet"), s + 1 < args.count {
                        try? await Task.sleep(for: .seconds(1))
                        if AppEnvironment.isFixtureMode, args[s + 1] == "control" { model.controlAction = .unlock }
                        else if args[s + 1] == "charging" { showCharging = true } else if args[s + 1] == "settings" { showSettings = true } else { showSignIn = true }
                    }
                    guard let i = args.firstIndex(of: "-fixtureScroll"), i + 1 < args.count else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    proxy.scrollTo(args[i + 1], anchor: .top)
                }
                #endif
            }
            .navigationDestination(isPresented: $showCharging) { ChargingView(model: model) }
            .navigationTitle(model.vehicleName)
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                if model.state?.hasReading == true {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await model.run(.refresh) }
                        } label: {
                            if model.isBusy("refresh") {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .disabled(model.isBusy("refresh"))
                        .accessibilityLabel("Wake the car and refresh")
                        .accessibilityHint("Reads the car now. Allowed once every 5 minutes.")
                    }
                }
                if !model.isSample {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let toast = model.toast {
                ToastView(toast: toast)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .id(toast.id)
            }
        }
        .animation(.smooth(duration: 0.28), value: model.toast)
        .sensoryFeedback(trigger: model.toast) { _, new in
            guard let new else { return nil }
            return new.isError ? .error : .success
        }
        .sheet(item: $model.controlAction) { action in ControlSheet(model: model, action: action).appAppearance() }
        .sheet(isPresented: $showSettings) { SettingsView(model: model).appAppearance() }
        .sheet(isPresented: $showSignIn) { SignInView(model: model).appAppearance() }
        .confirmationDialog(
            confirmation?.title ?? "",
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            titleVisibility: .visible,
            presenting: confirmation
        ) { c in
            Button(c.actionTitle) { Task { await model.run(c.command, key: c.key) } }
        } message: { c in
            Text(c.message)
        }
        .alert("Control PIN needed", isPresented: model.isSample ? .constant(false) : $model.pinPrompt) {
            Button("Open Settings") { showSettings = true }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Lock, windows and trunk need your 6-digit car PIN. Save it once in Settings.")
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await model.pollWhileVisible() }
        }
        .appAppearance()
    }

    private func confirm(_ choice: Confirmation) {
        if model.usesSecureControls, let action = choice.command.protectedAction {
            if model.controlAction == nil { model.controlAction = action }
        } else { confirmation = choice }
    }

    // MARK: Content by state

    @ViewBuilder private var content: some View {
        if !model.isConfigured {
            setupNeeded
        } else if let state = model.state {
            if let error = model.loadError { errorBanner(error, hasData: true) }
            if state.needsSignIn {
                signInBanner(state)
            } else if let last = state.lastError, state.session == .ok, !state.hasReading {
                notice("The service could not read the car yet", detail: last, symbol: "exclamationmark.triangle.fill")
            }
            if state.hasReading {
                StatusLine(state: state, openEnergy: openEnergy)
                VehicleHero(model: model, state: state, settings: model.settings, openEnergy: openEnergy, confirm: confirm).id("tires")
                WarningsCard(state: state)
                ActionsRow(model: model, state: state, confirm: confirm).id("actions")
                if state.supports(.climate) || state.climateTimer?.status == "scheduled" {
                    ClimateCard(model: model, state: state).id("climate")
                }
                SeatsCard(model: model, state: state).id("comfort")
                AlertsCard(model: model).id("alerts")
            } else {
                neverRead(state)
            }
        } else if let error = model.loadError {
            errorBanner(error, hasData: false)
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text("Reading the car…")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 200)
            .accessibilityElement(children: .combine)
        }
    }

    private var setupNeeded: some View {
        ContentUnavailableView {
            Label("Not set up yet", systemImage: "antenna.radiowaves.left.and.right")
        } description: {
            Text("Add the service address and app token to start reading the car.")
        } actions: {
            Button("Open Settings") { showSettings = true }.buttonStyle(.borderedProminent)
        }
    }

    private func neverRead(_ state: ServiceState) -> some View {
        ContentUnavailableView {
            Label("No reading yet", systemImage: "car.side")
        } description: {
            Text(state.needsSignIn
                 ? "Sign in to the car and the first reading follows."
                 : "The service has not read the car yet. You can wake it to read now.")
        } actions: {
            if !state.needsSignIn {
                Button {
                    Task { await model.run(.refresh) }
                } label: {
                    if model.isBusy("refresh") { ProgressView() } else { Text("Wake and read") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isBusy("refresh"))
            }
        }
    }

    private func errorBanner(_ text: String, hasData: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(hasData ? "Could not refresh" : "Could not reach the service", systemImage: "wifi.exclamationmark")
                .font(.headline)
                .foregroundStyle(Theme.warn)
            Text(text).font(.subheadline)
            if hasData { Text("Showing the last reading.").font(.footnote).foregroundStyle(Theme.muted) }
            HStack(spacing: 10) {
                Button("Retry") { Task { await model.load() } }.buttonStyle(.borderedProminent)
                if model.loadErrorIsAuth {
                    Button("Settings") { showSettings = true }.buttonStyle(.bordered)
                }
            }
        }
        .card(padding: 15, borderTint: Theme.warn)
        .accessibilityElement(children: .contain)
    }

    private func signInBanner(_ state: ServiceState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                state.session == .expired ? "Signed out of the car" : "Not signed in to the car",
                systemImage: "person.crop.circle.badge.exclamationmark"
            )
            .font(.headline)
            .foregroundStyle(Theme.warn)
            Text(state.session == .expired
                 ? "The car session ended, usually because the maker's app signed in. Signing in here again will sign that app out."
                 : "Sign in with the car account's email to start reading the car.")
            .font(.subheadline)
            Button("Sign in") { showSignIn = true }.buttonStyle(.borderedProminent)
        }
        .card(padding: 15, borderTint: Theme.warn)
    }

    private func notice(_ title: String, detail: String, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(Theme.muted)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(Theme.warn)
        }
        .card(padding: 15, borderTint: Theme.warn)
    }
}
