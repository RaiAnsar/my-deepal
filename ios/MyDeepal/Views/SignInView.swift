import DeepalKit
import SwiftUI

/// Request and verify a code using one registered contact.
struct SignInView: View {
    @Bindable var model: CarModel
    var onboarding = false
    @State private var preview = false
    @State private var hasEarlierRecords = false
    @State private var confirmRemoval = false
    @State private var usePhone = false
    @State private var phone = ""
    private var destination: String {
        (usePhone ? phone : email).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var ready: Bool {
        let valid = usePhone ? destination.filter(\.isNumber).count >= 6 : destination.contains("@")
        return !country.isEmpty && valid && !working
    }
    private var primaryAction: String {
        if codeSent { return "Sign in" }
        return ConfigStore.isCommunity ? "Allow & send code" : (usePhone ? "Send SMS code" : "Send email code")
    }
    private static let accessNotice = "My Deepal reads car reports, delivers alerts and sends controls you request."
    private static let storageNotice = "Acefina runs My Deepal and stores your Changan session, reports, settings and notification tokens for up to 30 days after sign-in. Sign out to delete them. When enabled, sign-in and usage statistics use coded identifiers and stay for up to 90 days after collection, including after sign-out."
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var code = ""
    @State private var challenge: String?
    @State private var country = ConfigStore.isCommunity ? "" : "PK"
    private static let latin: Set<String> = ["BR","CL","CO","CR","EC","MX","PE"]
    private var digits: String { code.filter { !$0.isWhitespace && $0 != "-" } }
    @State private var gateway = "release_ase"
    private var codeSent: Bool { challenge != nil }
    private var paired: Bool { model.state?.session == .ok || model.state?.session == .expired }
    private static let countries = Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 }
        .sorted { countryName($0) < countryName($1) }
    private static func countryName(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }
    @State private var initialized = false
    @State private var working = false
    @State private var errorText: String?
    @FocusState private var focus: Field?

    private enum Field { case contact, code }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    @State private var showCountries = false
    private static let gateways = [
        ("release_ase", "Asia · Singapore"), ("release_ase_connect", "Asia · Changan Connect"),
        ("release_eu", "Europe"), ("release_znm", "Latin America")
    ]
    private var serverName: String { Self.gateways.first { $0.0 == gateway }?.1 ?? gateway }
    private var codeReady: Bool {
        (4...8).contains(digits.count) && digits.utf8.allSatisfy { (48...57).contains($0) } && !working
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    intro
                    if codeSent {
                        verification
                    } else {
                        details
                    }
                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.alarm).font(.subheadline)
                    }
                    actions
                    if !codeSent {
                        if onboarding {
                            Button { preview = true } label: {
                                Label("Explore a sample car", systemImage: "play.circle")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }.font(.subheadline.weight(.semibold)).disabled(working)
                        }
                        Text("New owner? Register and link one car in the official app first.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        if onboarding && hasEarlierRecords { earlierRecords }
                    }
                    if ConfigStore.isCommunity {
                        Link(destination: URL(string: "https://testflight.apple.com/join/qzq5k8CU")!) {
                            Label("Check for updates in TestFlight", systemImage: "arrow.up.circle")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .font(.footnote.weight(.medium))
                    }
                }
                .frame(maxWidth: 500, alignment: .leading)
                .padding(.horizontal, 22).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.ground.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !onboarding { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                ToolbarItem(placement: .keyboard) {
                    Button("Done") { focus = nil }
                }
            }
            .onAppear { if onboarding { hasEarlierRecords = EarlierSignIns.hasRecords } }
            #if DEBUG
            .task {
                guard AppEnvironment.isFixtureMode, ProcessInfo.processInfo.arguments.contains("-fixtureCode") else { return }
                email = "driver@example.com"
                challenge = "fixture"
                code = "012345"
            }
            #endif
            .fullScreenCover(isPresented: $preview) { SampleCar() }
            .sheet(isPresented: $showCountries) {
                CountryPicker(country: country) { item in
                    if country != item {
                        country = item
                        if Self.latin.contains(item) { gateway = "release_znm" }
                        else if Locale.Region(item).continent?.identifier == "150" { gateway = "release_eu" }
                        else { gateway = "release_ase" }
                    }
                }
            }
            .onChange(of: model.state?.region, initial: true) { _, _ in syncRegion() }
            .onChange(of: paired) { _, _ in syncRegion() }
            .onChange(of: errorText) { _, message in
                if let message { AccessibilityNotification.Announcement(message).post() }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("My Deepal", systemImage: "bolt.fill")
                        .font(.subheadline.bold()).foregroundStyle(Color.accentColor)
                    Text(codeSent ? (usePhone ? "Check your texts" : "Check your email") : "Sign in")
                        .font(.largeTitle.bold()).foregroundStyle(Color.primary).accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                if !codeSent && size < .xxLarge {
                    VehicleArtwork(openings: nil).frame(maxWidth: 142)
                        .layoutPriority(-1)
                }
            }
            if codeSent {
                Text("Enter the latest code sent to **\(destination)**.")
            } else {
                Text("Use the email or phone number linked to your car in the official app.")
            }
        }.font(.subheadline).foregroundStyle(Theme.muted)
    }

    @ViewBuilder private var details: some View {
        Picker("Sign in with", selection: $usePhone) {
            Text("Email").tag(false)
            Text("Phone").tag(true)
        }
        .pickerStyle(.segmented)
        .disabled(working)
        .onChange(of: usePhone) { _, _ in
            errorText = nil
            code = ""
            focus = .contact
        }
        VStack(alignment: .leading, spacing: 8) {
            Text(usePhone ? "Phone number" : "Email address").font(.subheadline.weight(.semibold))
            TextField(usePhone ? (country == "PK" ? "+92 300 1234567" : "Registered number") : "name@example.com",
                      text: usePhone ? $phone : $email)
                .accessibilityLabel(usePhone ? "Phone number" : "Email address")
                .keyboardType(usePhone ? .phonePad : .emailAddress)
                .textContentType(usePhone ? .telephoneNumber : .emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($focus, equals: .contact).disabled(working)
                .submitLabel(.done).onSubmit { focus = nil }
                .entryField(focused: focus == .contact)
                .id(usePhone)
            if usePhone {
                Text("Enter a local number or include the country code with +. Changan will send a text message.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        VStack(spacing: 0) {
            if paired {
                selection("Country", Self.countryName(country), symbol: "globe")
                Divider()
                selection("Server", serverName, symbol: "network")
            } else {
                Button { focus = nil; showCountries = true } label: {
                    selection("Country", country.isEmpty ? "Choose country" : Self.countryName(country),
                              symbol: "globe", action: "chevron.right")
                }.buttonStyle(.plain)
                if !country.isEmpty {
                    Divider()
                    Menu {
                        Picker("Server", selection: $gateway) {
                            ForEach(Self.gateways, id: \.0) { entry in Text(entry.1).tag(entry.0) }
                        }
                    } label: {
                        selection("Server", serverName, symbol: "network", action: "chevron.up.chevron.down")
                    }
                    .menuStyle(.button).buttonStyle(.plain)
                }
            }
        }
        .disabled(working)
        if ConfigStore.isCommunity {
            VStack(alignment: .leading, spacing: 8) {
                Label("Allow My Deepal to connect to your car?", systemImage: "hand.raised")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(Self.accessNotice)
                    .font(.footnote).foregroundStyle(Theme.muted)
                Text(Self.storageNotice)
                    .font(.footnote).foregroundStyle(Theme.muted)
                Link("Privacy and support", destination: URL(string: "https://acefina.com/apps/my-deepal#privacy")!)
                    .font(.footnote.weight(.semibold)).frame(minHeight: 44).padding(.vertical, -8)
            }
        }
    }

    private func selection(_ title: String, _ value: String, symbol: String, action: String? = nil) -> some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) : AnyLayout(HStackLayout(spacing: 8))
        return HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(Theme.muted).accessibilityHidden(true)
            layout {
                Text(title).foregroundStyle(Color.primary).frame(maxWidth: .infinity, alignment: .leading)
                Text(value).fontWeight(.medium).foregroundStyle(action == nil ? Theme.muted : Color.accentColor)
            }
            if let action { Image(systemName: action).font(.caption.bold()).foregroundStyle(Color.accentColor) }
        }
        .font(.subheadline).padding(.vertical, 6).frame(minHeight: 50)
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private struct CountryPicker: View {
        let country: String
        let select: (String) -> Void
        @Environment(\.dismiss) private var dismiss
        @State private var search = ""

        private var results: [String] {
            let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
            return SignInView.countries.filter {
                query.isEmpty || SignInView.countryName($0).localizedCaseInsensitiveContains(query)
                    || Locale(identifier: "en").localizedString(forRegionCode: $0)?.localizedCaseInsensitiveContains(query) == true
                    || $0.caseInsensitiveCompare(query) == .orderedSame
            }
        }

        var body: some View {
            NavigationStack {
                List(results, id: \.self) { item in
                    Button {
                        select(item)
                        dismiss()
                    } label: {
                        HStack {
                            Text(SignInView.countryName(item)).foregroundStyle(Color.primary)
                            Spacer()
                            if country == item { Image(systemName: "checkmark") }
                        }
                    }
                }
                .navigationTitle("Account country").navigationBarTitleDisplayMode(.inline)
                .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search countries")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            }.appAppearance()
        }
    }

    private var verification: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(usePhone ? "SMS code" : "Email code").font(.subheadline.weight(.semibold))
            TextField("4–8 digits", text: $code)
                .accessibilityLabel(usePhone ? "SMS code" : "Email code")
                .keyboardType(.numberPad).textContentType(.oneTimeCode)
                .focused($focus, equals: .code).disabled(working)
                .font(.title2.monospacedDigit().weight(.medium))
                .entryField(focused: focus == .code)
                .onAppear { focus = .code }
            Text(Self.countryName(country) + " · " + serverName).font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    private var actions: some View {
        let enabled = codeSent ? codeReady : ready
        return VStack(spacing: 8) {
            Button {
                focus = nil
                Task { if codeSent { await verify() } else { await sendCode() } }
            } label: {
                HStack(spacing: 10) {
                    Text(primaryAction)
                    if working { ProgressView().tint(scheme == .dark ? .black : .white) }
                    else { Image(systemName: "arrow.right") }
                }
                .font(.headline)
                .foregroundStyle(enabled || working ? (scheme == .dark ? Color.black : Color.white) : Color.primary)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Color.accentColor.opacity(enabled || working ? 1 : 0.20), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(SignInButtonStyle())
            .disabled(!enabled)
            .accessibilityHint(!codeSent && ConfigStore.isCommunity
                ? Self.accessNotice + " " + Self.storageNotice
                : "")
            Text("Signing in here signs you out of the official app.")
                .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
            if codeSent {
                Button("Send a new code") { Task { await sendCode() } }
                    .disabled(!ready).frame(minHeight: 44)
                Button("Change sign-in details") {
                    challenge = nil
                    code = ""
                    errorText = nil
                    focus = .contact
                }.disabled(working).frame(minHeight: 44)
            }
        }
    }

    private var earlierRecords: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Sign in with the same account and car to restore your saved history.")
                .foregroundStyle(Theme.muted)
            Button("Delete earlier data on this iPhone", role: .destructive) { confirmRemoval = true }
                .frame(minHeight: 44).disabled(working)
                .confirmationDialog("Delete records for all earlier sign-ins on this iPhone?",
                                    isPresented: $confirmRemoval, titleVisibility: .visible) {
                    Button("Delete local records", role: .destructive) {
                        do {
                            try EarlierSignIns.remove()
                            hasEarlierRecords = EarlierSignIns.hasRecords
                        } catch {
                            errorText = "Couldn’t remove all local records. Try again after unlocking this phone."
                        }
                    }
                } message: {
                    Text("Removes energy logs, fault codes, fuel logs and dongle pairings saved on this phone. Your hosted and Changan accounts stay active.")
                }
        }.font(.footnote)
    }

    private func syncRegion() {
        guard let region = model.state?.region, paired || !initialized else { return }
        country = region.country
        gateway = region.environment
        initialized = true
    }

    private func sendCode() async {
        guard ready, !AppEnvironment.isFixtureMode else { return }
        focus = nil
        if !paired && Self.latin.contains(country) && gateway != "release_znm" {
            errorText = "Choose Latin America for this registered country."
            return
        }
        working = true
        errorText = nil
        defer { working = false }
        do {
            let chosen = AccountRegion(country: country, environment: gateway)
            guard let original = model.state?.region ?? (ConfigStore.isCommunity ? chosen : nil) else {
                throw APIError.service(message: "Update your Worker before signing in with a region.")
            }
            challenge = try await model.requestLoginCode(contact: usePhone ? .phone(destination) : .email(destination),
                                                         region: paired ? original : chosen)
            code = ""
            focus = .code
        } catch {
            errorText = CarModel.words(error)
        }
    }

    private func verify() async {
        guard codeReady, !AppEnvironment.isFixtureMode, let challenge else { return }
        focus = nil
        working = true
        errorText = nil
        defer { working = false }
        do {
            try await model.verifyLogin(code: digits, challenge: challenge)
            if !onboarding { dismiss() }
        } catch {
            errorText = CarModel.words(error)
        }
    }
}

private struct SignInButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
}

private extension View {
    func entryField(focused: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        return textFieldStyle(.plain)
            .padding(.horizontal, 15).frame(minHeight: 52)
            .background(Theme.surface, in: shape)
            .overlay(shape.strokeBorder(focused ? Color.accentColor : Theme.muted.opacity(0.42), lineWidth: focused ? 2 : 1))
    }
}

private struct SampleCar: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DashboardTheme.key) private var theme = DashboardTheme.compact
    @State private var showSettings = false
    @State private var model = CarModel()
    @State private var section = 0

    var body: some View {
        TabView(selection: $section) {
            Tab(theme.separateControls ? "Home" : "Car", systemImage: "car.side.fill", value: 0) {
                MainView(model: model, showSettings: $showSettings) { section = 1 }
            }
            if theme.separateControls {
                Tab("Controls", systemImage: "slider.horizontal.3", value: 2) {
                    MainView(model: model, showSettings: $showSettings, controlsOnly: true) { section = 1 }
                }
            }
            Tab("Energy", systemImage: "bolt.fill", value: 1) { EnergyView(model: model) }
        }
        .modifier(DashboardSession(model: model, showSettings: $showSettings, carVisible: section == 0 || section == 2) { destination in
            section = destination == .energy ? 1 : destination == .controls ? 2 : 0
        })
        .onChange(of: theme) { _, value in
            if !value.separateControls && section == 2 { section = 0 }
        }
        .safeAreaInset(edge: .top) {
            HStack {
                Text("Sample car · Offline").font(.subheadline.weight(.medium))
                Spacer()
                Button("Exit preview") { dismiss() }
            }.padding(.horizontal).frame(minHeight: 44).background(.bar)
        }
        .onAppear { model.explore() }
        .task { await model.energy.refresh() }
        .appAppearance()
    }
}
