import AppIntents
import DeepalKit
import Foundation
import WidgetKit

/// Siri and Shortcuts call the service straight from DeepalKit with the address saved in the app group.
/// Nothing here needs the app on screen.
enum IntentRunner {
    static let waitSeconds = 20

    static let notConfigured: IntentDialog = "Open My Deepal and sign in first."

    static func client() -> APIClient? {
        ConfigStore.shared.config.map { APIClient(config: $0) }
    }

    static func dialog(_ text: String) -> IntentDialog { IntentDialog(stringLiteral: text) }

    /// Sends the command and answers in a short sentence built from the service's result.
    static func perform(_ command: Command) async -> IntentDialog {
        if command.protectedAction != nil { return "Open My Deepal to confirm this action with biometrics." }
        guard let client = client() else { return notConfigured }
        do {
            let response = try await client.command(command, waitSeconds: waitSeconds)
            if let state = response.state { remember(state, from: client.config) }
            return dialog(response.summary(for: command))
        } catch {
            return dialog(spoken(error))
        }
    }

    /// Fresh state from the service, or the last one the app saved when the service cannot be reached.
    static func currentState() async -> (state: ServiceState, isCached: Bool, failure: String?)? {
        if let client = client() {
            do {
                let state = try await client.state()
                remember(state, from: client.config)
                return (state, false, nil)
            } catch {
                if let cached = ConfigStore.shared.cachedState() { return (cached.state, true, spoken(error)) }
                return (ServiceState(), false, spoken(error))
            }
        }
        return nil
    }

    static func presets() async -> ConfigStore.Presets {
        let store = ConfigStore.shared
        if let client = client(), let s = try? await client.settings(timeout: 6), client.config == store.config {
            store.savePresets(from: s)
            return ConfigStore.Presets(heatC: s.heatC, coolC: s.coolC, climateMinutes: s.climateMinutes)
        }
        return store.presets()
    }

    static func remember(_ state: ServiceState, from config: ServiceConfig) {
        guard config == ConfigStore.shared.config else { return }
        if let data = try? JSONEncoder().encode(state) {
            ConfigStore.shared.saveState(json: data)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    static func spoken(_ error: any Error) -> String {
        switch error as? APIError {
        case .unauthorized?: "Open My Deepal to sign in again."
        case .network?: "I could not reach the service."
        case let .service(message)?: message ?? "The service could not do that."
        default: "That did not work. Open My Deepal to see why."
        }
    }
}

enum SeatSide: String, AppEnum {
    case driver, passenger, both

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Seat"
    static let caseDisplayRepresentations: [SeatSide: DisplayRepresentation] = [
        .driver: "Driver",
        .passenger: "Passenger",
        .both: "Both",
    ]
}
