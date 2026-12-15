import DeepalKit
import SwiftUI

/// Email, then the code the car maker's service mails to it.
struct SignInView: View {
    @Bindable var model: CarModel
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var code = ""
    @State private var challenge: String?
    @State private var country = "PK"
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
                }
                .listRowBackground(Theme.surface)

                Section {
                    Picker("Gateway", selection: $gateway) {
                        Text("Asia · Singapore").tag("release_ase")
                        Text("Asia · Changan Connect").tag("release_ase_connect")
                        Text("Europe").tag("release_eu")
                        Text("Latin America").tag("release_znm")
                    }
                    Picker("Sales country", selection: $country) {
                        ForEach(Self.countries, id: \.self) { code in
                            Text(Self.countryName(code)).tag(code)
                        }
                    }
                    .pickerStyle(.navigationLink)
                } header: {
                    Text("Account region")
                } footer: {
                    Text(paired ? "This service is paired with the original account region." :
                         "Use the country where your car account was registered. For Pakistan, choose Asia · Singapore. New owner? Create your account and link one vehicle in the official app first.")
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
                    if !codeSent {
                        Button { Task { await sendCode() } } label: {
                            HStack {
                                Text("Send code")
                                Spacer()
                                if working { ProgressView() }
                            }
                        }
                        .disabled(!email.contains("@") || working)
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
                        .disabled(code.trimmingCharacters(in: .whitespaces).count < 4 || working)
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
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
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
        guard email.contains("@"), !working else { return }
        working = true
        errorText = nil
        defer { working = false }
        do {
            guard let original = model.state?.region else {
                throw APIError.service(message: "Update your Worker before signing in with a region.")
            }
            challenge = try await model.requestLoginCode(email: email.trimmingCharacters(in: .whitespaces),
                                                         region: paired ? original : AccountRegion(country: country, environment: gateway))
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
            try await model.verifyLogin(code: code.trimmingCharacters(in: .whitespaces), challenge: challenge)
            dismiss()
        } catch {
            errorText = CarModel.words(error)
        }
    }
}
