import DeepalKit
import LocalAuthentication
import SwiftUI

extension ProtectedAction {
    var controlWarning: String {
        switch self {
        case .setup: "Verify your existing PIN without sending a command."
        case .unlock: "Anyone nearby will be able to open the doors."
        case .lock: "Make sure everyone has left the car."
        case .closeWindows, .openWindows: "All windows will move. Make sure they’re clear."
        case .closeTrunk, .openTrunk: "Make sure the area around the trunk is clear."
        }
    }
}

struct ControlSheet: View {
    let model: CarModel
    let action: ProtectedAction
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var pin = ""
    @State private var issue: String?
    @State private var working = false
    @State private var prepared: (ServiceConfig, ControlKey.Handle, APIClient.ControlChallenge)?
    @State private var active = true
    @State private var submitted = false
    @State private var verified = false
    @State private var renewing = false
    @State private var finishedChecking = false

    @State private var lastObservation: ProtectedAction.Observation?
    private var observing: Bool { submitted && !working && action != .setup && issue == nil }

    private var currentObservation: ProtectedAction.Observation? {
        guard let prepared, prepared.0 == AppEnvironment.store.config else { return nil }
        return action.observation(in: model.state, requestId: prepared.2.requestId)
    }

    // Keep the last timestamped result if a later poll has no access data.
    private var observation: ProtectedAction.Observation? {
        guard prepared?.0 == AppEnvironment.store.config, model.state?.session == .ok else { return nil }
        return currentObservation ?? lastObservation
    }

    @ViewBuilder private var feedback: some View {
        if let reading = observation {
            Label(reading.message, systemImage: reading.matches ? "checkmark.circle.fill" : "info.circle")
                .foregroundStyle(reading.matches ? Color.accentColor : Theme.muted)
            Text(reading.at, style: .time).font(.footnote).foregroundStyle(Theme.muted)
        }
        if observation?.matches != true {
            if finishedChecking {
                Label("Couldn’t verify the requested position. Check the car before trying again.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(Theme.alarm)
            } else {
                ProgressView("Checking for a new report from the car…")
            }
            if (action == .openWindows || action == .closeWindows) && model.state?.windowPositionUncertain == true {
                Text("Both readings must agree for each window.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }
    @FocusState private var focused: Bool

    private var needsPin: Bool { prepared?.2.needsPin == true || AppEnvironment.isFixtureMode }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label(model.vehicleName, systemImage: "car.fill").foregroundStyle(.tint)
                    Text(action.title).font(.title.bold())
                    if renewing && !submitted && issue == nil {
                        Label("Your saved authorization is no longer valid. Enter your control PIN and approve again to continue.",
                              systemImage: "lock.shield").foregroundStyle(.secondary)
                    }
                    if !submitted { Text(action.controlWarning).foregroundStyle(Theme.muted) }
                    if verified {
                        Label("PIN verified. Vehicle controls are ready.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.tint)
                    } else if let issue {
                        Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(Theme.alarm)
                    } else if submitted && working {
                        ProgressView(action == .setup ? "Verifying PIN…" : "Sending request…")
                    } else if observing {
                        feedback
                    } else if prepared != nil || AppEnvironment.isFixtureMode {
                        if needsPin && !working {
                            Text("Changan control PIN").font(.headline)
                            SecureField("6 digits", text: $pin)
                                .keyboardType(.numberPad).focused($focused)
                                .onAppear { focused = true }
                                .onChange(of: pin) { _, new in
                                    pin = String(new.filter { $0.isASCII && $0.isNumber }.prefix(6))
                                }
                                .padding().background(Theme.well, in: .rect(cornerRadius: 14))
                                .accessibilityLabel("Changan control PIN")
                            Text("Use the six digits you set in the official app. Your iPhone encrypts them for Changan. My Deepal saves an encrypted authorization for up to 7 days. Each action still requires Face ID or Touch ID.")
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Button {
                            guard !working, !AppEnvironment.isFixtureMode else { return }
                            working = true
                            focused = false
                            Task { await approve() }
                        } label: {
                            if working { ProgressView().frame(maxWidth: .infinity) }
                            else { Label(action == .setup ? "Verify PIN" : action.title, systemImage: "lock.shield.fill")
                                .frame(maxWidth: .infinity) }
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(working || AppEnvironment.isFixtureMode || (needsPin && pin.count != 6))
                    } else { ProgressView("Checking authorization…") }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.ground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(issue == nil && !verified && !submitted ? "Cancel" : "Done") { active = false; dismiss() }
                        .disabled(working)
                }
            }
        }
        .interactiveDismissDisabled(working)
        .onChange(of: currentObservation) { _, newValue in
            if submitted, let newValue { lastObservation = newValue }
        }
        .task(id: observing) {
            // Only read cached state. Never repeat the signed operation, even
            // if its HTTP response was lost. Dismissal cancels this task.
            guard observing, let (config, _, ticket) = prepared else { return }
            defer { finishedChecking = true }
            guard ticket.requestId != nil else { return }
            let deadline = ContinuousClock.now.advanced(by: .seconds(65))
            for delay in [0, 4, 4, 6, 8, 10, 12, 15] {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled, active, config == AppEnvironment.store.config, ContinuousClock.now < deadline else { return }
                await model.load(stateOnly: true)
                if let reading = currentObservation { lastObservation = reading }
                if observation?.matches == true { return }
            }
        }
        .onDisappear { pin = ""; active = false }
        .onChange(of: phase) { _, value in
            if value == .background && !submitted { pin = ""; active = false; dismiss() }
        }
        .task {
            if AppEnvironment.isFixtureMode { return }
            guard let config = AppEnvironment.store.config, config.baseURL == ServiceConfig.communityURL else {
                issue = "Sign in again to use vehicle controls."
                return
            }
            do {
                let key = try ControlKey.prepare(config: config, reset: action == .setup)
                let ticket = try await APIClient(config: config).challenge(for: action, publicKey: key.publicKey)
                guard active, config == AppEnvironment.store.config else { return }
                prepared = (config,key,ticket)
                focused = ticket.needsPin
            } catch { issue = explanation(error) }
        }
    }

    private func approve() async {
        defer { working = false; pin = "" }
        guard let (config,key,ticket) = prepared, active, config == AppEnvironment.store.config else {
            issue = "Sign-in changed. Reopen the control."
            return
        }
        do {
            let code = ticket.needsPin ? try ProtectedAction.encrypt(pin) : ""
            pin = ""
            let data = action.input(challenge: ticket.challenge, publicKey: key.publicKey, safeCode: code)
            let proof = try await key.signature(data, action: action)
            guard active, !Task.isCancelled, config == AppEnvironment.store.config else { return }
            // Cache only the wrapped device key. Verification and enrollment still
            // require the Worker to accept both the PIN and the signed intent.
            if ticket.needsPin && action != .setup { try ControlKey.commit(key, config: config) }
            submitted = true
            let response = try await APIClient(config: config).confirmControl(ticket, signature: proof, safeCode: code)
            guard config == AppEnvironment.store.config else { return }
            if action == .setup {
                guard response.ok && response.isDone else {
                    issue = "Setup unconfirmed. Open Settings to verify again."
                    return
                }
                try ControlKey.commit(key, config: config)
                verified = true
            }
            // For vehicle actions the observation task handles every result,
            // including a vendor failure followed by a delayed car report.
        } catch let renewal as APIClient.ControlRenewal {
            // The original proof was consumed. A new tap and biometric signature
            // must authorize the same action with the new challenge and PIN.
            guard active, phase != .background, !Task.isCancelled, config == AppEnvironment.store.config,
                  action != .setup, !ticket.needsPin else { dismiss(); return }
            submitted = false
            renewing = true
            lastObservation = nil
            finishedChecking = false
            prepared = (config, key, renewal.ticket)
        } catch {
            if submitted && action != .setup {
                // Distinguish explicit refusals before dispatch from a lost reply.
                guard let apiError = error as? APIError else { return }
                switch apiError {
                case .unauthorized: break
                case let .rejected(code, _) where code != "failed": break
                default: return
                }
            }
            issue = explanation(error)
        }
    }

    private func explanation(_ error: Error) -> String {
        if let e = error as? APIError {
            switch e {
            case let .rejected(code, _):
                switch code {
                case "pin_required":
                    return needsPin
                        ? "Changan couldn’t verify your control PIN. Check it in the official app before trying again."
                        : "Vehicle authorization needs to be verified. Reopen the control to continue."
                case "control_signing": return "My Deepal couldn’t sign this request. Sign in again to restore vehicle controls."
                case "control_refused": return "Changan declined vehicle access. Check the official app before trying again."
                case "rate_limited": return "Too many attempts. Wait at least 15 minutes and check the official app."
                case "expired": return "Confirmation expired. Open the control again."
                case "not_signed_in": return "Please sign in again."
                case "busy": return "Another vehicle request is still in progress."
                case "unsupported": return "This control is unavailable for your car."
                case "invalid_request", "unavailable": return "Authorization failed. Reopen the control."
                default: break
                }
            case .unauthorized: return "Your sign-in changed. Sign in again."
            case let .service(message) where !submitted: return message ?? "Check your connection."
            default: break
            }
        }
        if submitted && action == .setup { return "Setup unconfirmed. Open Settings to verify again. No vehicle command sent." }
        if submitted { return "Request unconfirmed. Check your vehicle before trying again." }
        return "Couldn’t confirm. Nothing was sent. If your biometrics changed, set up the control PIN again in Settings."
    }
}
