import DeepalKit
import SwiftUI
import UIKit

struct SettingsView: View {
    @Bindable var model: CarModel
    let openGuide: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var tokenText = ""
    @State private var pin = ""
    @State private var pinMessage: String?
    @State private var pinFailed = false
    @State private var savingPIN = false
    @State private var notificationStatus = ""
    @State private var showSignIn = false
    @State private var confirmSignOut = false
    @State private var deleting = false
    @State private var signOutError: String?
    @State private var showRate = false
    #if DEBUG
    @State private var confirmEnergyCopy = false
    @State private var energyCopyResult: String?
    #endif
    @State private var setupControls = false
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue
    private let store = AppEnvironment.store

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.isConfigured {
                        Button {
                            openGuide()
                            dismiss()
                        } label: {
                            Label("Quick tour", systemImage: "map")
                        }
                    }
                    if model.state?.battery != nil {
                        NavigationLink { ChargingView(model: model) } label: {
                            Label("Charging", systemImage: "bolt.car.fill")
                        }
                    }
                    Picker("Powertrain", selection: Binding(
                        get: { model.energy.log.powertrain ?? .automatic },
                        set: { model.energy.setPowertrain($0) }
                    )) {
                        Text("Automatic").tag(Powertrain.automatic)
                        Text("Electric only").tag(Powertrain.batteryOnly)
                        Text("Range extender").tag(Powertrain.rangeExtender)
                    }
                    .disabled(!model.isConfigured)
                    Button { showRate = true } label: {
                        LabeledContent {
                            Text(model.energy.log.rate?.currency ?? "Set up")
                        } label: {
                            Label("Energy costs", systemImage: "bolt.fill")
                        }
                    }
                    .disabled(!model.isConfigured)
                    #if DEBUG
                    if !ConfigStore.isCommunity, model.isConfigured, !model.isSample, !AppEnvironment.isFixtureMode {
                        Button { confirmEnergyCopy = true } label: {
                            Label("Copy Energy to TestFlight", systemImage: "arrow.triangle.merge")
                        }
                        .confirmationDialog("Do both histories belong to you and the same car?",
                                            isPresented: $confirmEnergyCopy, titleVisibility: .visible) {
                            Button("Copy to TestFlight") { energyCopyResult = model.energy.copyToTestFlight() }
                        } message: {
                            Text("This adds Xcode readings and drive corrections to the saved TestFlight log. Copying again can restore corrections or rates you cleared in TestFlight.")
                        }
                        .alert("Energy transfer", isPresented: Binding(
                            get: { energyCopyResult != nil },
                            set: { if !$0 { energyCopyResult = nil } }
                        )) {
                            Button("OK") { energyCopyResult = nil }
                        } message: {
                            Text(energyCopyResult ?? "")
                        }
                    }
                    #endif
                }
                .listRowBackground(Theme.surface)
                if let s = model.settings {
                    alertsSection(s)
                    thresholdsSection(s)
                    presetsSection(s)
                } else {
                    Section {
                        if model.settingsFailed {
                            Label("Could not load the alert settings", systemImage: "wifi.exclamationmark")
                                .foregroundStyle(Theme.warn)
                            Button("Retry") { Task { await model.loadSettings() } }
                        } else if model.isConfigured {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Loading settings…").foregroundStyle(Theme.muted)
                            }
                        } else {
                            Label("Set the service address and token below first.", systemImage: "info.circle")
                                .foregroundStyle(Theme.muted)
                        }
                    }
                    .listRowBackground(Theme.surface)
                }
                if model.usesSecureControls, let flags = model.state?.secureControls,
                   flags.lock == true || flags.windows == true || flags.trunk == true {
                    Section {
                        Button { setupControls = true } label: {
                            Label("Set up control PIN", systemImage: "lock.shield")
                        }
                    } header: { Text("Vehicle access") } footer: {
                        Text("Verify your Changan PIN on this phone. Face ID or Touch ID confirms each action. Change your PIN in the official app.")
                    }
                    .listRowBackground(Theme.surface)
                } else if !ConfigStore.isCommunity { pinSection }
                accountSection
                if !ConfigStore.isCommunity { serviceSection }
                obdSection
                Section {
                    LabeledContent("Notifications", value: notificationStatus)
                    if let push = model.state?.push {
                        LabeledContent("Service push", value: push ? "Ready" : "Not set up")
                    }
                    Button("Open iOS notification settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                } header: {
                    Text("Push")
                }
                .listRowBackground(Theme.surface)

                Section("Appearance") {
                    ThemePicker()
                    AppIconPicker()
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(Theme.surface)

                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                    LabeledContent("Build", value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–")
                    if ConfigStore.isCommunity {
                        Link(destination: URL(string: "https://testflight.apple.com/join/qzq5k8CU")!) {
                            Label("Check for updates in TestFlight", systemImage: "arrow.up.circle")
                        }
                    }
                } header: {
                    Text("About")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("My Deepal is an independent app. It is not made, endorsed or supported by Deepal or Changan. The car connection and the top view of the car come from homey-deepal by hrkvalvik, built on ha-deepal-alternative by Sunek0, both under the MIT licence. The S05 side view is from ha-deepal-alternative (MIT). Fault code descriptions come from dtc-database by Wal33D, also under the MIT licence.")
                        Link(destination: URL(string: "https://github.com/malikzaka786/my-deepal/tree/ios-redesign/docs/ios-redesign")!) {
                            Text("Signature design and artwork by Malik Zaka ↗")
                                .frame(minHeight: 44, alignment: .leading)
                        }
                    }
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                if !ConfigStore.isCommunity {
                    urlText = store.effectiveURLString
                    tokenText = store.effectiveToken
                }
                notificationStatus = await PushCoordinator.authorizationText()
                if model.settings == nil { await model.loadSettings() }
            }
            .sheet(isPresented: $setupControls) { ControlSheet(model: model, action: .setup).appAppearance() }
            .sheet(isPresented: $showRate) { ElectricitySettings(energy: model.energy, state: model.state) }
            .sheet(isPresented: $showSignIn) { SignInView(model: model).appAppearance() }
        }
    }

    // MARK: Alerts

    private func alertsSection(_ s: ServiceSettings) -> some View {
        Section {
            ForEach(AlertCatalog.ordered(including: s.alerts.keys)) { info in
                Toggle(isOn: Binding(
                    get: { model.settings?.isAlertOn(info.id) ?? true },
                    set: { model.update(SettingsPatch(alerts: [info.id: $0])) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.title)
                        if !info.detail.isEmpty {
                            Text(info.detail).font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
        } header: {
            Text("Alerts")
        } footer: {
            Text("Each alert is a push notification from the service.")
        }
        .listRowBackground(Theme.surface)
    }

    private func thresholdsSection(_ s: ServiceSettings) -> some View {
        Section("Thresholds") {
            Stepper(value: intBinding(\.fullPercent, { SettingsPatch(fullPercent: $0) }), in: 80...100) {
                LabeledContent("Count as full at", value: "\(s.fullPercent)%")
                    .monospacedDigit()
            }
            Stepper(value: intBinding(\.parkedGraceMin, { SettingsPatch(parkedGraceMin: $0) }), in: 1...120) {
                LabeledContent("Left unlocked or open after", value: "\(s.parkedGraceMin) min")
                    .monospacedDigit()
            }
            Stepper(
                value: Binding(
                    get: { Format.psiValue(bar: model.settings?.tireMinBar ?? s.tireMinBar) },
                    set: { model.update(SettingsPatch(tireMinBar: Format.bar(psi: $0))) }
                ),
                in: 22...51
            ) {
                LabeledContent("Tire minimum", value: Format.psi(bar: s.tireMinBar))
                    .monospacedDigit()
            }
            Stepper(value: intBinding(\.lowBatteryPercent, { SettingsPatch(lowBatteryPercent: $0) }), in: 5...50) {
                LabeledContent("Low battery under", value: "\(s.lowBatteryPercent)%")
                    .monospacedDigit()
            }
            if !model.batteryOnly {
                Stepper(value: intBinding(\.lowFuelPercent, { SettingsPatch(lowFuelPercent: $0) }), in: 5...50) {
                    LabeledContent("Low fuel under", value: "\(s.lowFuelPercent)%")
                        .monospacedDigit()
                }
            }
        }
        .listRowBackground(Theme.surface)
    }

    private func presetsSection(_ s: ServiceSettings) -> some View {
        Section {
            Stepper(value: intBinding(\.heatC, { SettingsPatch(heatC: $0) }), in: Command.temperatureRange) {
                LabeledContent("Heat preset", value: "\(s.heatC)°")
                    .monospacedDigit()
            }
            Stepper(value: intBinding(\.coolC, { SettingsPatch(coolC: $0) }), in: Command.temperatureRange) {
                LabeledContent("Cool preset", value: "\(s.coolC)°")
                    .monospacedDigit()
            }
            Stepper(value: intBinding(\.climateMinutes, { SettingsPatch(climateMinutes: $0) }), in: 5...60, step: 5) {
                LabeledContent("Climate runs for", value: "\(s.climateMinutes) min")
                    .monospacedDigit()
            }
        } header: {
            Text("Climate presets")
        } footer: {
            Text("The Heat and Cool buttons and Siri use these.")
        }
        .listRowBackground(Theme.surface)
    }

    private func intBinding(_ keyPath: KeyPath<ServiceSettings, Int>, _ patch: @escaping (Int) -> SettingsPatch) -> Binding<Int> {
        Binding(
            get: { model.settings?[keyPath: keyPath] ?? ServiceSettings.defaults[keyPath: keyPath] },
            set: { model.update(patch($0)) }
        )
    }

    // MARK: PIN

    private var pinSection: some View {
        Section {
            SecureField("6 digits", text: $pin)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .onChange(of: pin) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(6))
                    if digits != new { pin = digits }
                }
                .accessibilityLabel("Car control PIN")
            Button {
                savingPIN = true
                pinMessage = nil
                Task {
                    do {
                        try await model.savePIN(pin)
                        pin = ""
                        pinFailed = false
                        pinMessage = "Saved."
                    } catch {
                        pinFailed = true
                        pinMessage = CarModel.words(error)
                    }
                    savingPIN = false
                }
            } label: {
                if savingPIN { ProgressView() } else { Text("Save PIN") }
            }
            .disabled(pin.count != 6 || savingPIN)
            if let pinMessage {
                Text(pinMessage)
                    .font(.footnote)
                    .foregroundStyle(pinFailed ? Theme.alarm : Theme.muted)
            }
        } header: {
            Text("Control PIN")
        } footer: {
            Text((model.state?.hasPin == true ? "A PIN is saved on your service. " : "No PIN saved yet. ")
                 + "Lock, windows and trunk need it. It is checked with the car and kept on your service, not on this phone.")
        }
        .listRowBackground(Theme.surface)
    }

    // MARK: Account and service

    private var accountSection: some View {
        Section {
            LabeledContent("Car session", value: sessionText)
            if ConfigStore.isCommunity {
                if !model.isSample, model.state?.session == .ok, let report = model.state?.supportReport {
                    DisclosureGroup("Support report") {
                        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–"
                        let summary = report + "\niOS · Build " + build
                        Text(summary).font(.footnote.monospacedDigit()).textSelection(.enabled)
                        ShareLink(item: summary) {
                            Label("Share report", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                if model.state?.session == .expired { Button("Sign in again") { showSignIn = true }.disabled(deleting) }
                Button(deleting ? "Signing out…" : "Sign out and delete data", role: .destructive) { confirmSignOut = true }
                    .disabled(deleting)
                    .confirmationDialog("Delete My Deepal data?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                        Button("Sign out and delete", role: .destructive) {
                            deleting = true
                            Task {
                                defer { deleting = false }
                                do { try await model.signOut() }
                                catch { signOutError = CarModel.words(error) }
                            }
                        }
                    } message: {
                        Text("Removes the hosted session, car reports, settings and alerts, plus energy and diagnostics on this phone. Your Changan account stays active.")
                    }
                if let signOutError { Text(signOutError).foregroundStyle(Theme.alarm) }
            } else {
                Button("Sign in to the car again") { showSignIn = true }
            }
        } header: {
            Text("Account")
        } footer: {
            Text("The car account allows one sign-in at a time. Signing in to the maker's app signs this one out.")
        }
        .listRowBackground(Theme.surface)
    }

    private var sessionText: String {
        switch model.state?.session {
        case .ok?: "Signed in"
        case .expired?: "Signed out"
        case SessionStatus.none?: "Not signed in"
        default: "Unknown"
        }
    }

    /// Changan's app offers a charge limit only where the car's function list has it. The command exists either
    /// way, so it can be tried; the car's own charging screen is the proof, because the limit cannot be read back.
    private var obdSection: some View {
        let diagnostics = AppServices.shared.diagnostics
        return Section {
            LabeledContent("Dongle", value: diagnostics.isSetUp ? "Set up" : "None yet")
            if diagnostics.isSetUp {
                Button("Forget dongle", role: .destructive) { diagnostics.forgetDongle() }
            }
        } header: {
            Text("OBD dongle")
        } footer: {
            Text("Forgetting it clears saved battery readings and fault codes. The Diagnostics tab then asks for a dongle again.")
        }
        .listRowBackground(Theme.surface)
    }

    private var serviceSection: some View {
        Section {
            TextField("Service address", text: $urlText)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("App token", text: $tokenText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Save and reconnect") {
                store.overrideURL = urlText == store.buildURL ? "" : urlText
                store.overrideToken = tokenText == store.buildToken ? "" : tokenText
                Task { await model.reconfigure() }
            }
            if !store.overrideURL.isEmpty || !store.overrideToken.isEmpty {
                Button("Use the values built into the app") {
                    store.clearOverrides()
                    urlText = store.effectiveURLString
                    tokenText = store.effectiveToken
                    Task { await model.reconfigure() }
                }
            }
        } header: {
            Text("Service")
        } footer: {
            Text("Overrides the address and token built into the app.")
        }
        .listRowBackground(Theme.surface)
    }
}

private struct AppIconPicker: View {
    @State private var current = UIApplication.shared.alternateIconName
    @State private var changing = false
    @State private var failed = false

    var body: some View {
        if UIApplication.shared.supportsAlternateIcons {
            Menu {
                iconOption("Original", name: nil)
                iconOption("Touring", name: "Touring")
            } label: {
                LabeledContent("App icon") {
                    HStack {
                        if let preview = UIImage(named: (current ?? "AppIcon") + "60x60") {
                            Image(uiImage: preview).resizable().frame(width: 32, height: 32)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                        Text(current ?? "Original")
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                    }
                }
            }
            .disabled(changing)
            .alert("Couldn’t change the app icon. Try again.", isPresented: $failed) {
                Button("OK") {}
            }
        }
    }

    private func iconOption(_ title: String, name: String?) -> some View {
        Button {
            guard current != name else { return }
            changing = true
            Task {
                defer {
                    changing = false
                    current = UIApplication.shared.alternateIconName
                }
                do { try await UIApplication.shared.setAlternateIconName(name) }
                catch { failed = true }
            }
        } label: {
            if current == name { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }
}
