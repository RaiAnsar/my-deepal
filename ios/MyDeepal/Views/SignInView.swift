import DeepalKit
import SwiftUI

/// Email, then the code the car maker's service mails to it.
struct SignInView: View {
    @Bindable var model: CarModel
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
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
                        Button("Use a different email") {
                            codeSent = false
                            code = ""
                            errorText = nil
                            focus = .email
                        }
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
            .onAppear { focus = .email }
        }
    }

    private func sendCode() async {
        guard email.contains("@"), !working else { return }
        working = true
        errorText = nil
        defer { working = false }
        do {
            try await model.requestLoginCode(email: email.trimmingCharacters(in: .whitespaces))
            codeSent = true
            focus = .code
        } catch {
            errorText = CarModel.words(error)
        }
    }

    private func verify() async {
        working = true
        errorText = nil
        defer { working = false }
        do {
            try await model.verifyLogin(code: code.trimmingCharacters(in: .whitespaces))
            dismiss()
        } catch {
            errorText = CarModel.words(error)
        }
    }
}
