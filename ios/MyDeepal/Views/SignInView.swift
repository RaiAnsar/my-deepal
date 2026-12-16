import DeepalKit
import SwiftUI

/// Email, then the code the car maker's service mails to it.
struct SignInView: View {
    @Bindable var model: CarModel
    var onboarding = false
    @State private var preview = false
    @State private var consent = false
    @State private var hasEarlierRecords = false
    @State private var confirmRemoval = false
    private var ready: Bool { !country.isEmpty && email.contains("@") && !working && (!ConfigStore.isCommunity || consent) }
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

    private enum Field { case email, code }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.accentColor.opacity(0.14))
                            Image(systemName: "car.side.fill")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        .frame(width: 44, height: 44)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Connect your Deepal")
                                .font(.headline)
                            Text("Enter the email linked to your Changan account to receive a one-time code.")
                                .font(.footnote)
                                .foregroundStyle(Theme.muted)
                        }
                    }
                    .padding(.vertical, 4)
                    if onboarding {
                        Button { preview = true } label: {
                            Label("Explore a sample car", systemImage: "play.circle")
                        }.disabled(working)
                    }
                }
                .listRowBackground(Theme.surface)

                Section {
                    Picker("Sales country", selection: $country) {
                        if country.isEmpty { Text("Choose country").tag("") }
                        ForEach(Self.countries, id: \.self) { code in
                            Text(Self.countryName(code)).tag(code)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .onChange(of: country) { _, value in
                        guard !paired && !codeSent else { return }
                        if Self.latin.contains(value) { gateway = "release_znm" }
                        else if ["PK","AU"].contains(value) { gateway = "release_ase" }
                        else if gateway == "release_znm" { gateway = "release_eu" }
                    }
                    Picker("Gateway", selection: $gateway) {
                        Text("Asia · Singapore").tag("release_ase")
                        Text("Asia · Changan Connect").tag("release_ase_connect")
                        Text("Europe").tag("release_eu")
                        Text("Latin America").tag("release_znm")
                    }
                } header: {
                    Text("Account region")
                } footer: {
                    Text(paired ? "This service is paired with the original account region." :
                         "Use the country where your car account was registered. Colombia uses Latin America. Pakistan uses Asia · Singapore. New owner? Create your account and link one vehicle in the official app first.")
                }
                .disabled(codeSent || working || paired)
                .listRowBackground(Theme.surface)

                Section {
                    TextField("Email", text: $email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .email)
                        .disabled(codeSent || working)
                        .submitLabel(.send)
                        .onSubmit { Task { await sendCode() } }
                    if ConfigStore.isCommunity && !codeSent {
                        Toggle("Allow Acefina to connect to my car", isOn: $consent)
                            .font(.subheadline).disabled(working)
                        Text("Acefina uses your Changan session to read the car, send requested controls and deliver alerts. Session, car reports, settings and push tokens are kept for up to 30 days after sign-in. Sign out in Settings to delete them.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        Link("Privacy and support", destination: URL(string: "https://acefina.com/apps/my-deepal#privacy")!)
                    }
                    if !codeSent {
                        Button { Task { await sendCode() } } label: {
                            HStack {
                                Text("Send code")
                                Spacer()
                                if working { ProgressView() }
                            }
                        }
                        .disabled(!ready)
                    }
                } header: {
                    Text("Car account")
                } footer: {
                    Text("Signing in here signs the maker's app out, because the account allows one sign-in at a time.")
                }
                .listRowBackground(Theme.surface)

                if codeSent {
                    Section {
                        TextField("Code", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .focused($focus, equals: .code)
                        Button { Task { await verify() } } label: {
                            HStack {
                                Text("Sign in")
                                Spacer()
                                if working { ProgressView() }
                            }
                        }
                        .disabled(!(4...8).contains(digits.count) || working)
                        Button("Send a new code") { Task { await sendCode() } }.disabled(!ready)
                        Button("Change sign-in details") {
                            challenge = nil
                            code = ""
                            errorText = nil
                            focus = .email
                        }.disabled(working)
                    } header: {
                        Text("Code from your email")
                    }
                    .listRowBackground(Theme.surface)
                }

                if onboarding && hasEarlierRecords && !codeSent {
                    Section {
                        Button("Delete earlier data on this iPhone", role: .destructive) { confirmRemoval = true }
                            .disabled(working)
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
                    } footer: {
                        Text("You can sign in again with the same account and car to restore your local history.")
                    }
                }

                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.alarm)
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !onboarding { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            }
            .onAppear { if onboarding { hasEarlierRecords = EarlierSignIns.hasRecords } }
            .fullScreenCover(isPresented: $preview) { SampleCar() }
            .onChange(of: model.state?.region, initial: true) { _, _ in syncRegion() }
            .onChange(of: paired) { _, _ in syncRegion() }
        }
    }

    private func syncRegion() {
        guard let region = model.state?.region, paired || !initialized else { return }
        country = region.country
        gateway = region.environment
        initialized = true
    }

    private func sendCode() async {
        guard ready else { return }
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
            challenge = try await model.requestLoginCode(email: email.trimmingCharacters(in: .whitespaces),
                                                         region: paired ? original : chosen)
            code = ""
            focus = .code
        } catch {
            errorText = CarModel.words(error)
        }
    }

    private func verify() async {
        guard !working, let challenge else { return }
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

private struct SampleCar: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model = CarModel()
    @State private var section = 0

    var body: some View {
        TabView(selection: $section) {
            Tab("Car", systemImage: "car.side.fill", value: 0) {
                MainView(model: model) { section = 1 }
            }
            Tab("Energy", systemImage: "bolt.fill", value: 1) { EnergyView(model: model) }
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
